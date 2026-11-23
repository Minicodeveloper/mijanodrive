import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/trip_model.dart';
import '../../models/user_model.dart';
import '../../services/auth_service.dart';
import '../../services/directions_service.dart';
import '../../services/firestore_service.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../theme.dart';
import '../../config/app_config.dart';
import '../../utils/marker_icons.dart';
import 'driver_trip_chat_screen.dart';
import 'driver_rating_screen.dart';
import '../../services/emergency_service.dart';
import '../../services/realtime_tracking_service.dart';
import '../../services/rating_service.dart';

class DriverActiveMapScreen extends StatefulWidget {
  final Trip trip;

  const DriverActiveMapScreen({super.key, required this.trip});

  @override
  State<DriverActiveMapScreen> createState() => _DriverActiveMapScreenState();
}

class _DriverActiveMapScreenState extends State<DriverActiveMapScreen> {
  Position? _driverPosition;
  User? _passenger;
  BitmapDescriptor? _mototaxiIcon;
  StreamSubscription<Position>? _locationSubscription;
  final Set<Polyline> _polylines = {};
  bool _sendingSos = false;
  bool _sosSent = false;
  bool _updatingStatus = false;
  bool _hasNavigatedToRating = false;
  TripStatus? _optimisticStatus;
  TripStatus? _lastRouteStatus;
  LatLng? _lastRouteOrigin;
  int _routeRequestId = 0;

  String get _driverId => AuthService.instance.currentUser?.uid ?? '';

  String get _driverName =>
      AuthService.instance.currentUser?.name ?? 'Conductor';

  DateTime? _lastPublishedTime;
  StreamSubscription? _chatMessagesSub;
  bool _isChatOpen = false;
  bool _isInitialChatSnapshot = true;
  final Set<String> _notifiedMessageIds = {};

  @override
  void initState() {
    super.initState();
    _loadPassenger();
    _loadCustomMarker();
    _startLocationTracking();
    _listenToChatMessages();
  }

  Future<void> _loadCustomMarker() async {
    final icon = await MarkerIcons.mototaxiWithWidth(36);
    if (!mounted || icon == null) return;
    setState(() => _mototaxiIcon = icon);
  }

  @override
  void dispose() {
    _chatMessagesSub?.cancel();
    _locationSubscription?.cancel();
    super.dispose();
  }

  void _listenToChatMessages() {
    if (widget.trip.id.isEmpty) return;
    _chatMessagesSub?.cancel();
    _chatMessagesSub = FirebaseFirestore.instance
        .collection('trips')
        .doc(widget.trip.id)
        .collection('messages')
        .orderBy('createdAt', descending: false)
        .snapshots()
        .listen((snapshot) {
      if (_isInitialChatSnapshot) {
        _isInitialChatSnapshot = false;
        for (final doc in snapshot.docs) {
          _notifiedMessageIds.add(doc.id);
        }
        return;
      }

      final myUid = _driverId.isNotEmpty ? _driverId : (fb.FirebaseAuth.instance.currentUser?.uid ?? '');

      for (final change in snapshot.docChanges) {
        if (change.type == DocumentChangeType.added) {
          final docId = change.doc.id;
          final data = change.doc.data();
          if (data == null) continue;
          final senderId = data['senderId']?.toString() ?? '';

          if (_notifiedMessageIds.contains(docId)) continue;
          _notifiedMessageIds.add(docId);

          if (senderId.isNotEmpty && senderId != myUid && !_isChatOpen) {
            final senderName = data['senderName']?.toString() ?? (_passenger?.name ?? 'Pasajero');
            final text = data['text']?.toString() ?? 'Tienes un nuevo mensaje';

            NotificationService.showChatMessageNotification(
              tripId: widget.trip.id,
              senderName: senderName,
              messageText: text,
              conversationTitle: senderName,
            );
          }
        }
      }
    });
  }

  Future<void> _loadPassenger() async {
    final passenger = await FirestoreService.instance.getUser(
      widget.trip.passengerId,
    );
    if (mounted) setState(() => _passenger = passenger);
  }

  Future<void> _startLocationTracking() async {
    try {
      final position = await LocationService.instance.current();
      if (!mounted) return;
      setState(() => _driverPosition = position);

      _publishLocation(position);

      _locationSubscription = LocationService.instance.stream().listen((
        position,
      ) {
        if (!mounted) return;
        setState(() => _driverPosition = position);
        _publishLocation(position);
      });
    } catch (_) {}
  }

  void _publishLocation(Position pos) {
    final now = DateTime.now();
    if (_lastPublishedTime != null) {
      final diff = now.difference(_lastPublishedTime!);
      if (diff < AppConfig.locationPublishInterval) {
        return; // Throttled
      }
    }

    _lastPublishedTime = now;
    // Dispara y olvida (throttle aplicado)
    FirestoreService.instance
        .updateDriverLocation(_driverId, pos.latitude, pos.longitude)
        .catchError((_) {});
  }

  Future<void> _callPassenger() async {
    final phone = widget.trip.passengerPhone?.trim() ?? '';
    if (phone.isEmpty) {
      _showMessage('El pasajero no tiene un teléfono registrado.');
      return;
    }

    final launched = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!launched && mounted) {
      _showMessage('No se pudo abrir la aplicación de llamadas.');
    }
  }

  Future<void> _openGoogleMapsNavigation(LatLng destination) async {
    final navigationUri = Uri.parse(
      'google.navigation:q=${destination.latitude},${destination.longitude}&mode=d',
    );
    final webMapsUri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${destination.latitude},${destination.longitude}',
      'travelmode': 'driving',
    });

    try {
      // ignore: deprecated_member_use
      final canOpenNavigation = await canLaunchUrl(navigationUri);
      final uri = canOpenNavigation ? navigationUri : webMapsUri;
      // ignore: deprecated_member_use
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        _showMessage('No se pudo abrir Google Maps');
      }
    } catch (e) {
      if (mounted) _showMessage('Error al abrir el mapa: $e');
    }
  }

  Future<void> _sendSos() async {
    if (_sendingSos) return;
    setState(() => _sendingSos = true);
    try {
      final position =
          _driverPosition ?? await LocationService.instance.current();
      final user = AuthService.instance.currentUser;
      if (!mounted) return;

      await EmergencyService.instance.handleSosTrigger(
        context: context,
        reporterRole: 'driver',
        tripId: widget.trip.id,
        latitude: position.latitude,
        longitude: position.longitude,
        originAddress: widget.trip.originAddress ?? 'Ubicación actual',
        destinationAddress: widget.trip.destinationAddress ?? 'Destino',
        fare: widget.trip.fareAmount,
        driverId: _driverId,
        driverName: _driverName,
        driverPhone: user?.phone,
        driverPlate: user?.vehiclePlate ?? widget.trip.driverPlate,
        driverVehicleModel: user?.vehicleModel ?? widget.trip.driverVehicleModel,
        passengerName: _passenger?.name ?? widget.trip.passengerName,
        passengerPhone: _passenger?.phone ?? widget.trip.passengerPhone,
        city: user?.city,
        onSosDispatched: () {
          if (mounted) setState(() => _sosSent = true);
        },
      );
    } catch (_) {
      _showMessage('No se pudo enviar la alerta S.O.S.');
    } finally {
      if (mounted) setState(() => _sendingSos = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _cancelTrip() async {
    final reasons = [
      'El pasajero no aparece',
      'El pasajero tardó demasiado',
      'Problemas con el vehículo',
      'Me equivoqué al aceptar',
      'Otro',
    ];

    String? selectedReason = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Cancelar viaje'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('¿Por qué deseas cancelar el viaje?'),
              const SizedBox(height: 16),
              ...reasons.map((r) => ListTile(
                title: Text(r),
                onTap: () => Navigator.pop(context, r),
              )),
              ListTile(
                title: const Text('Cancelar sin motivo'),
                onTap: () => Navigator.pop(context, ''),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, null),
              child: const Text('Atrás'),
            ),
          ],
        );
      },
    );

    if (selectedReason == null) return;

    try {
      await FirestoreService.instance.cancelTrip(widget.trip.id, cancelledBy: 'driver', reason: selectedReason.isEmpty ? null : selectedReason);
      RealtimeTrackingService.instance.stopTracking(widget.trip.id, statusText: 'Viaje cancelado');
      await FirestoreService.instance.setDriverAvailability(_driverId, true);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _showMessage('Error al cancelar: $e');
    }
  }

  Set<Marker> _markers(Trip trip) {
    final markers = <Marker>{
      Marker(
        markerId: const MarkerId('origin'),
        position: LatLng(trip.origin.latitude, trip.origin.longitude),
        infoWindow: InfoWindow(
          title: 'Recoger pasajero',
          snippet: trip.originAddress ?? 'Origen',
        ),
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
      ),
      Marker(
        markerId: const MarkerId('destination'),
        position: LatLng(trip.destination.latitude, trip.destination.longitude),
        infoWindow: InfoWindow(
          title: 'Destino',
          snippet: trip.destinationAddress ?? 'Destino',
        ),
      ),
    };
    final position = _driverPosition;
    if (position != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('driver'),
          position: LatLng(position.latitude, position.longitude),
          infoWindow: const InfoWindow(title: 'Tu ubicación'),
          icon:
              _mototaxiIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          anchor: const Offset(0.5, 0.5),
        ),
      );
    }
    return markers;
  }

  String _statusLabel(TripStatus status) {
    switch (status) {
      case TripStatus.pending:
        return 'Esperando confirmación';
      case TripStatus.accepted:
        return 'En camino al pasajero';
      case TripStatus.arrived:
        return 'Llegaste al punto de recojo';
      case TripStatus.active:
        return 'Viaje en curso';
      case TripStatus.completed:
        return 'Viaje finalizado';
      case TripStatus.cancelled:
        return 'Viaje cancelado';
    }
  }

  String? _nextStatusButtonLabel(TripStatus status) {
    switch (status) {
      case TripStatus.accepted:
        return 'Indicar que llegué';
      case TripStatus.arrived:
        return 'Iniciar viaje';
      case TripStatus.active:
        return 'Finalizar viaje';
      case TripStatus.completed:
        return 'Viaje finalizado';
      case TripStatus.pending:
      case TripStatus.cancelled:
        return null;
    }
  }

  Future<void> _advanceTrip(Trip trip, TripStatus status) async {
    final nextStatus = switch (status) {
      TripStatus.accepted => TripStatus.arrived,
      TripStatus.arrived => TripStatus.active,
      TripStatus.active => TripStatus.completed,
      _ => null,
    };
    if (nextStatus == null || _updatingStatus) return;

    setState(() {
      _updatingStatus = true;
      _optimisticStatus = nextStatus;
    });
    try {
      await FirestoreService.instance.updateTrip(trip.id, {
        'status': nextStatus.name,
        if (nextStatus == TripStatus.completed) 'completedAt': DateTime.now(),
      });
      if (nextStatus == TripStatus.completed && mounted && !_hasNavigatedToRating) {
        _hasNavigatedToRating = true;
        RealtimeTrackingService.instance.stopTracking(trip.id, statusText: 'Viaje terminado');
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => DriverRatingPassengerScreen(
              tripId: trip.id,
              passengerName: _passenger?.name ?? trip.passengerName ?? 'Pasajero',
              passengerId: trip.passengerId,
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _optimisticStatus = null);
        _showMessage('No se pudo actualizar el estado del viaje.');
      }
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  void _scheduleRouteUpdate(Trip trip, TripStatus status) {
    if (status != TripStatus.accepted && status != TripStatus.active) {
      _routeRequestId++;
      if (_polylines.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(_polylines.clear);
        });
      }
      _lastRouteStatus = status;
      return;
    }

    final pickup = LatLng(trip.origin.latitude, trip.origin.longitude);
    final destination = LatLng(
      trip.destination.latitude,
      trip.destination.longitude,
    );
    final driverPosition = _driverPosition;
    if (status == TripStatus.accepted && driverPosition == null) return;
    final routeOrigin = status == TripStatus.active
        ? pickup
        : driverPosition == null
        ? pickup
        : LatLng(driverPosition.latitude, driverPosition.longitude);

    final statusChanged = _lastRouteStatus != status;
    final driverMoved =
        status == TripStatus.accepted &&
        _lastRouteOrigin != null &&
        Geolocator.distanceBetween(
              _lastRouteOrigin!.latitude,
              _lastRouteOrigin!.longitude,
              routeOrigin.latitude,
              routeOrigin.longitude,
            ) >=
            250;
    if (!statusChanged && !driverMoved) return;

    _lastRouteStatus = status;
    _lastRouteOrigin = routeOrigin;
    final requestId = ++_routeRequestId;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final route = await DirectionsService.routeCoordinates(
        routeOrigin,
        status == TripStatus.active ? destination : pickup,
      );
      if (!mounted || requestId != _routeRequestId) return;
      setState(() {
        _polylines
          ..clear()
          ..add(
            Polyline(
              polylineId: const PolylineId('driver_trip_route'),
              color: status == TripStatus.active ? Colors.green : Colors.blue,
              width: 5,
              points: route,
            ),
          );
      });
    });
  }

  void _showLuggageFeeDialog(Trip trip) {
    double initialExtra = trip.luggageExtraAmount ?? 2.0;
    final ctrl = TextEditingController(text: initialExtra.toStringAsFixed(1));
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final currentExtra = double.tryParse(ctrl.text.replaceAll(',', '.')) ?? 0.0;
          final proposedTotal = trip.fareAmount + currentExtra;

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: MijanoTheme.sol.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.luggage, color: MijanoTheme.ink),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Costo adicional por bulto',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Acuerda el precio con el pasajero antes de enviarlo. El pasajero deberá aceptarlo en su teléfono para continuar con la carrera; si no lo acepta, la carrera se cancelará.',
                    style: TextStyle(fontSize: 13, color: Colors.black87),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Tarifa inicial:'),
                            Text('S/ ${trip.fareAmount.toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Adicional por bulto:'),
                            Text('+ S/ ${currentExtra.toStringAsFixed(2)}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, color: Colors.orange)),
                          ],
                        ),
                        const Divider(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Nuevo total a pagar:',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('S/ ${proposedTotal.toStringAsFixed(2)}',
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: MijanoTheme.ink)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: ctrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Monto adicional acordado (S/)',
                      prefixText: 'S/ ',
                      hintText: 'Ej. 2.00, 3.50, 5.00',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MijanoTheme.sol,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                        final extra = double.tryParse(ctrl.text.replaceAll(',', '.'));
                        if (extra == null || extra <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Ingresa un monto adicional válido')),
                          );
                          return;
                        }

                        final messenger = ScaffoldMessenger.of(context);
                        final navigator = Navigator.of(ctx);
                        setDialogState(() => isSaving = true);
                        try {
                          await FirestoreService.instance.updateTrip(trip.id, {
                            'luggageExtraAmount': extra,
                            'luggageExtraStatus': 'pending',
                            'carriesCargo': true,
                          });
                          if (!mounted) return;
                          navigator.pop();
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Solicitud enviada: S/ ${extra.toStringAsFixed(2)} por bulto. Esperando respuesta del pasajero.'),
                              backgroundColor: Colors.blue.shade700,
                            ),
                          );
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          messenger.showSnackBar(
                            SnackBar(content: Text('Error al enviar solicitud: $e')),
                          );
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Enviar al pasajero', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Trip?>(
      stream: FirestoreService.instance.tripStream(widget.trip.id),
      initialData: widget.trip,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('No se pudo actualizar el viaje.')),
          );
        }
        final trip = snapshot.data ?? widget.trip;
        
        if (trip.status == TripStatus.cancelled) {
          RealtimeTrackingService.instance.stopTracking(trip.id, statusText: 'Viaje cancelado');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              showDialog(
                context: context,
                barrierDismissible: false,
                builder: (ctx) => AlertDialog(
                  title: const Text('Viaje Cancelado'),
                  content: Text(trip.cancellationReason ?? 'El pasajero ha cancelado el viaje.'),
                  actions: [
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).pop(); // Vuelve al dashboard
                      },
                      child: const Text('Aceptar'),
                    ),
                  ],
                ),
              );
            }
          });
        }

        if (trip.status == TripStatus.completed && !_hasNavigatedToRating) {
          _hasNavigatedToRating = true;
          RealtimeTrackingService.instance.stopTracking(trip.id, statusText: 'Viaje terminado');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => DriverRatingPassengerScreen(
                    tripId: trip.id,
                    passengerName: _passenger?.name ?? trip.passengerName ?? 'Pasajero',
                    passengerId: trip.passengerId,
                  ),
                ),
              );
            }
          });
        }

        final status = _optimisticStatus ?? trip.status;
        _scheduleRouteUpdate(trip, status);
        final origin = LatLng(trip.origin.latitude, trip.origin.longitude);
        final navigationDestination = status == TripStatus.active
            ? LatLng(trip.destination.latitude, trip.destination.longitude)
            : LatLng(trip.origin.latitude, trip.origin.longitude);
        final canNavigate =
            status == TripStatus.accepted ||
            status == TripStatus.arrived ||
            status == TripStatus.active;

        return Scaffold(
          body: Stack(
            children: [
              GoogleMap(
                initialCameraPosition: CameraPosition(target: origin, zoom: 14),
                onMapCreated: (controller) {
                  final destination = LatLng(
                    trip.destination.latitude,
                    trip.destination.longitude,
                  );
                  if (origin.latitude != destination.latitude ||
                      origin.longitude != destination.longitude) {
                    controller.moveCamera(
                      CameraUpdate.newLatLngBounds(
                        LatLngBounds(
                          southwest: LatLng(
                            origin.latitude < destination.latitude
                                ? origin.latitude
                                : destination.latitude,
                            origin.longitude < destination.longitude
                                ? origin.longitude
                                : destination.longitude,
                          ),
                          northeast: LatLng(
                            origin.latitude > destination.latitude
                                ? origin.latitude
                                : destination.latitude,
                            origin.longitude > destination.longitude
                                ? origin.longitude
                                : destination.longitude,
                          ),
                        ),
                        72,
                      ),
                    );
                  }
                },
                markers: _markers(trip),
                polylines: _polylines,
                myLocationEnabled: _driverPosition != null,
                myLocationButtonEnabled: true,
                zoomControlsEnabled: false,
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      elevation: 3,
                      child: IconButton(
                        tooltip: 'Volver',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: SafeArea(
                  top: false,
                  child: Material(
                    color: Colors.white,
                    elevation: 8,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _passenger?.name ?? 'Pasajero',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          UserRatingStars(userId: trip.passengerId),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  status == TripStatus.active
                                      ? trip.destinationAddress ?? 'Destino'
                                      : trip.originAddress ?? 'Punto de recojo',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.black54),
                                ),
                              ),
                              // Botón para compartir ubicación en tiempo real en WhatsApp con contacto de emergencia
                              IconButton(
                                onPressed: () async {
                                  final pos = _driverPosition ?? await LocationService.instance.current();
                                  if (!context.mounted) return;
                                  await EmergencyService.instance.shareTripOnWhatsApp(
                                    context: context,
                                    reporterRole: 'driver',
                                    tripId: trip.id,
                                    latitude: pos.latitude,
                                    longitude: pos.longitude,
                                    destinationAddress: trip.destinationAddress ?? 'Destino',
                                    originAddress: trip.originAddress,
                                    fare: trip.fareAmount,
                                    passengerName: _passenger?.name ?? trip.passengerName,
                                  );
                                },
                                icon: Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF25D366),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.share_location, color: Colors.white, size: 18),
                                ),
                                tooltip: 'Compartir ubicación en tiempo real por WhatsApp',
                              ),
                              if (canNavigate)
                                IconButton(
                                  onPressed: () => _openGoogleMapsNavigation(
                                    navigationDestination,
                                  ),
                                  icon: const Icon(
                                    Icons.navigation,
                                    color: Colors.blue,
                                  ),
                                  tooltip: 'Navegar en Google Maps',
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _statusLabel(status),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: MijanoTheme.ink,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () async {
                                    _isChatOpen = true;
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => DriverTripChatScreen(
                                          tripId: trip.id,
                                          senderId: _driverId,
                                          senderName: _driverName,
                                          conversationTitle:
                                              _passenger?.name ?? 'Pasajero',
                                        ),
                                      ),
                                    );
                                    _isChatOpen = false;
                                  },
                                  child: const Icon(Icons.chat_bubble_outline),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _callPassenger,
                                  child: const Icon(Icons.call_outlined),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: _sendingSos ? null : _sendSos,
                                  icon: Icon(
                                    _sosSent ? Icons.check : Icons.emergency,
                                  ),
                                  label: Text(_sosSent ? 'Enviado' : 'S.O.S.'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: MijanoTheme.signal,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          // Indicadores de estado de negociación por bulto
                          if (trip.luggageExtraStatus == 'pending') ...[
                            Container(
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF8E1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFFFD54F)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.hourglass_top, color: Color(0xFF8A5300), size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Esperando que el pasajero acepte recargo de S/ ${trip.luggageExtraAmount?.toStringAsFixed(2)} por bulto',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF8A5300)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (trip.luggageExtraStatus == 'accepted') ...[
                            Container(
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.green.shade300),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.check_circle, color: Colors.green.shade700, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Recargo de bulto aceptado (+S/ ${trip.luggageExtraAmount?.toStringAsFixed(2)}). Total: S/ ${trip.fareAmount.toStringAsFixed(2)}',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade900),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed:
                                  _updatingStatus ||
                                      status == TripStatus.completed ||
                                      status == TripStatus.pending ||
                                      status == TripStatus.cancelled
                                  ? null
                                  : () => _advanceTrip(trip, status),
                              icon: Icon(
                                status == TripStatus.accepted
                                    ? Icons.location_on
                                    : status == TripStatus.arrived
                                    ? Icons.play_arrow
                                    : status == TripStatus.active
                                    ? Icons.flag
                                    : Icons.check_circle,
                              ),
                              label: Text(
                                _nextStatusButtonLabel(status) ??
                                    _statusLabel(status),
                              ),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                              ),
                            ),
                          ),
                          if (status == TripStatus.accepted || status == TripStatus.arrived) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.luggage, color: Color(0xFF8A5300)),
                                label: Text(
                                  trip.luggageExtraStatus == 'pending'
                                      ? 'Modificar recargo por bulto'
                                      : (trip.carriesCargo
                                          ? 'Ajustar recargo por bulto'
                                          : 'Cobrar adicional por bulto'),
                                  style: const TextStyle(
                                    color: Color(0xFF8A5300),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: Color(0xFFF9D408), width: 1.5),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                                onPressed: () => _showLuggageFeeDialog(trip),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.red,
                                  side: const BorderSide(color: Colors.red),
                                ),
                                onPressed: _cancelTrip,
                                child: const Text('Cancelar viaje'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Pantalla del conductor para gestionar el viaje que acaba de aceptar.
class DriverActiveTripScreen extends StatelessWidget {
  final String tripId;

  const DriverActiveTripScreen({super.key, required this.tripId});

  String _statusLabel(TripStatus status) {
    switch (status) {
      case TripStatus.accepted:
        return 'Dirígete al punto de recojo';
      case TripStatus.arrived:
        return 'Llegaste al punto de recojo';
      case TripStatus.active:
        return 'Viaje en curso';
      case TripStatus.completed:
        return 'Viaje completado';
      case TripStatus.cancelled:
        return 'Viaje cancelado';
      case TripStatus.pending:
        return 'Esperando confirmación';
    }
  }

  Future<void> _updateStatus(BuildContext context, String status) async {
    try {
      await FirestoreService.instance.updateTrip(tripId, {
        'status': status,
        if (status == 'completed') 'completedAt': DateTime.now(),
      });
      if (context.mounted && status == 'completed') {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => DriverRatingPassengerScreen(
              tripId: tripId,
              passengerName: 'Pasajero',
              passengerId: '',
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo actualizar el viaje.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Trip?>(
      stream: FirestoreService.instance.tripStream(tripId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('No se pudo cargar el viaje.')),
          );
        }
        if (!snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final trip = snapshot.data;
        if (trip == null) {
          return const Scaffold(
            body: Center(child: Text('Este viaje ya no está disponible.')),
          );
        }

        final isAccepted = trip.status == TripStatus.accepted;
        final isArrived = trip.status == TripStatus.arrived;
        final isActive = trip.status == TripStatus.active;
        final isFinished =
            trip.status == TripStatus.completed ||
            trip.status == TripStatus.cancelled;

        return Scaffold(
          appBar: AppBar(title: const Text('Viaje asignado')),
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  isFinished ? Icons.check_circle : Icons.directions_car,
                  size: 72,
                  color: isFinished
                      ? Colors.green
                      : Theme.of(context).primaryColor,
                ),
                const SizedBox(height: 24),
                Text(
                  _statusLabel(trip.status),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 32),
                _TripDetail(
                  label: 'Origen',
                  value: trip.originAddress ?? 'Ubicación de recojo',
                ),
                _TripDetail(
                  label: 'Destino',
                  value: trip.destinationAddress ?? 'Destino del pasajero',
                ),
                _TripDetail(
                  label: 'Tarifa',
                  value: 'S/. ${trip.fareAmount.toStringAsFixed(2)}',
                ),
                _TripDetail(label: 'Pago', value: trip.paymentMethod.name),
                if (trip.carriesCargo)
                  _TripDetail(
                    label: 'Carga',
                    value: 'Sí, lleva carga adicional',
                  ),
                if (trip.luggageExtraStatus == 'pending')
                  _TripDetail(
                    label: 'Negociación de bulto',
                    value: 'Esperando respuesta del pasajero (+S/ ${trip.luggageExtraAmount?.toStringAsFixed(2)})',
                  )
                else if (trip.luggageExtraStatus == 'accepted')
                  _TripDetail(
                    label: 'Recargo por bulto acordado',
                    value: '+ S/ ${trip.luggageExtraAmount?.toStringAsFixed(2)} (Total: S/ ${trip.fareAmount.toStringAsFixed(2)})',
                  ),
                const Spacer(),
                if (isAccepted || isArrived) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.luggage, color: Color(0xFF8A5300)),
                    label: Text(
                      trip.luggageExtraStatus == 'pending'
                          ? 'Modificar recargo por bulto'
                          : 'Cobrar adicional por bulto',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      final ctrl = TextEditingController(text: (trip.luggageExtraAmount ?? 2.0).toStringAsFixed(1));
                      showDialog(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Costo adicional por bulto'),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Acuerda el precio con el pasajero antes de enviarlo. Si no acepta, el viaje se cancela.'),
                              const SizedBox(height: 12),
                              TextField(
                                controller: ctrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'Monto adicional (S/)',
                                  prefixText: 'S/ ',
                                ),
                              ),
                            ],
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
                            ElevatedButton(
                              onPressed: () async {
                                final extra = double.tryParse(ctrl.text.replaceAll(',', '.'));
                                if (extra != null && extra > 0) {
                                  await FirestoreService.instance.updateTrip(trip.id, {
                                    'luggageExtraAmount': extra,
                                    'luggageExtraStatus': 'pending',
                                    'carriesCargo': true,
                                  });
                                  if (context.mounted) Navigator.pop(ctx);
                                }
                              },
                              child: const Text('Enviar'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                if (isAccepted)
                  FilledButton.icon(
                    onPressed: () => _updateStatus(context, 'arrived'),
                    icon: const Icon(Icons.location_on),
                    label: const Text('Indicar que llegué'),
                  ),
                if (isArrived)
                  FilledButton.icon(
                    onPressed: () => _updateStatus(context, 'active'),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Iniciar viaje'),
                  ),
                if (isActive)
                  FilledButton.icon(
                    onPressed: () => _updateStatus(context, 'completed'),
                    icon: const Icon(Icons.flag),
                    label: const Text('Finalizar viaje'),
                  ),
                if (isFinished)
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Volver al panel'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TripDetail extends StatelessWidget {
  final String label;
  final String value;

  const _TripDetail({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}
