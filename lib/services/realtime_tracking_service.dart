import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

/// Transmite la ubicación del viaje en tiempo real a Firebase Realtime Database
/// (nodo `live_trips/<tripId>`) para que el visor web `track.html` la muestre.
class RealtimeTrackingService {
  RealtimeTrackingService._();
  static final RealtimeTrackingService instance = RealtimeTrackingService._();

  static const String databaseUrl =
      'https://mijanodrive-peru-default-rtdb.firebaseio.com';
  static const String hostingUrl = 'https://mijanodrive-peru.web.app';

  StreamSubscription<Position>? _positionSubscription;
  Timer? _heartbeatTimer;
  String? _activeTripId;
  Position? _lastPosition;

  bool get isTracking => _activeTripId != null;
  String? get activeTripId => _activeTripId;

  /// URL pública del visor web en tiempo real
  String getTrackingUrl(String tripId) => '$hostingUrl/track.html?id=$tripId';

  Future<String> _buildUrl(String path) async {
    String url = '$databaseUrl/$path.json';
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final token = await user.getIdToken();
        if (token != null && token.isNotEmpty) url += '?auth=$token';
      }
    } catch (_) {}
    return url;
  }

  /// Inicia (o reanuda) la transmisión de ubicación en tiempo real
  Future<bool> startTracking({
    required String tripId,
    required double initialLatitude,
    required double initialLongitude,
    required String originAddress,
    required String destinationAddress,
    required double fare,
    String? passengerName,
    String? passengerPhone,
    String? driverName,
    String? driverPhone,
    String? driverPlate,
    String? driverVehicleModel,
  }) async {
    if (tripId.isEmpty) return false;

    _stopLocalUpdates();
    _activeTripId = tripId;

    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = {
      'tripId': tripId,
      'status': 'in_progress',
      'statusText': 'Viaje en curso',
      'isSharing': true,
      'latitude': initialLatitude,
      'longitude': initialLongitude,
      'originAddress': originAddress,
      'destinationAddress': destinationAddress,
      'fare': fare,
      'passengerName': passengerName ?? 'Pasajero',
      'passengerPhone': passengerPhone ?? '',
      'driverName': driverName ?? 'Conductor',
      'driverPhone': driverPhone ?? '',
      'driverPlate': driverPlate ?? '',
      'driverVehicleModel': driverVehicleModel ?? '',
      'startedAt': now,
      'updatedAt': now,
    };

    try {
      final res = await http.put(
        Uri.parse(await _buildUrl('live_trips/$tripId')),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        debugPrint('[RealtimeTracking] RTDB ${res.statusCode}: ${res.body}');
        return false;
      }
    } catch (e) {
      debugPrint('[RealtimeTracking] Error inicializando RTDB: $e');
      return false;
    }

    _startLocationUpdates(tripId);
    return true;
  }

  void _startLocationUpdates(String tripId) {
    // Stream de GPS. En Android se usa un servicio en primer plano para que
    // siga transmitiendo mientras el usuario está en WhatsApp.
    final LocationSettings settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 5,
            intervalDuration: const Duration(seconds: 4),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Mijano Drive',
              notificationText: 'Compartiendo tu ubicación en tiempo real',
              enableWakeLock: true,
            ),
          )
        : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5);

    try {
      _positionSubscription = Geolocator.getPositionStream(locationSettings: settings).listen(
        (pos) {
          _lastPosition = pos;
          if (_activeTripId == tripId) _updateLocation(tripId, pos.latitude, pos.longitude);
        },
        onError: (err) => debugPrint('[RealtimeTracking] Error GPS: $err'),
      );
    } catch (e) {
      debugPrint('[RealtimeTracking] No se pudo iniciar stream GPS: $e');
    }

    // Latido cada 10 s: mantiene "updatedAt" fresco aunque el vehículo esté detenido
    // y sirve de respaldo si el stream no entrega posiciones.
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (_activeTripId != tripId) return;
      Position? pos = _lastPosition;
      try {
        pos = await Geolocator.getCurrentPosition(timeLimit: const Duration(seconds: 8));
        _lastPosition = pos;
      } catch (_) {}
      if (pos != null) _updateLocation(tripId, pos.latitude, pos.longitude);
    });
  }

  Future<void> _updateLocation(String tripId, double lat, double lng) async {
    try {
      await http.patch(
        Uri.parse(await _buildUrl('live_trips/$tripId')),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'latitude': lat,
          'longitude': lng,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (e) {
      debugPrint('[RealtimeTracking] Error enviando ubicación: $e');
    }
  }

  void _stopLocalUpdates() {
    _positionSubscription?.cancel();
    _positionSubscription = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// Finaliza la transmisión y marca el viaje como terminado en el visor.
  /// Solo escribe si el viaje realmente se estaba compartiendo (no crea nodos vacíos).
  Future<void> stopTracking(String tripId, {String statusText = 'Viaje terminado'}) async {
    if (_activeTripId == tripId || tripId.isEmpty) {
      _stopLocalUpdates();
      _activeTripId = null;
    }
    if (tripId.isEmpty) return;

    try {
      final existing = await getTripData(tripId);
      if (existing == null || existing['isSharing'] == false) return;

      await http.patch(
        Uri.parse(await _buildUrl('live_trips/$tripId')),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'status': statusText == 'Viaje cancelado' ? 'cancelled' : 'completed',
          'statusText': statusText,
          'isSharing': false,
          'completedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      debugPrint('[RealtimeTracking] $statusText → $tripId');
    } catch (e) {
      debugPrint('[RealtimeTracking] Error finalizando viaje: $e');
    }
  }

  Future<Map<String, dynamic>?> getTripData(String tripId) async {
    if (tripId.isEmpty) return null;
    try {
      final res = await http.get(Uri.parse(await _buildUrl('live_trips/$tripId')));
      if (res.statusCode == 200 && res.body != 'null') {
        return jsonDecode(res.body) as Map<String, dynamic>?;
      }
    } catch (e) {
      debugPrint('[RealtimeTracking] Error obteniendo datos: $e');
    }
    return null;
  }
}
