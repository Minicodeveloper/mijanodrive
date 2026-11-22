import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import '../services/realtime_tracking_service.dart';
import '../theme.dart';

class EmergencyService {
  EmergencyService._();
  static final EmergencyService instance = EmergencyService._();

  /// Obtiene el teléfono de emergencia guardado del usuario (Firestore o Auth)
  Future<String?> getEmergencyPhone(String uid) async {
    if (uid.isEmpty) return null;
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (doc.exists) {
        final data = doc.data();
        final phone = (data?['emergencyPhone'] ?? data?['emergencyContact'])?.toString();
        if (phone != null && phone.trim().isNotEmpty) {
          return phone.trim();
        }
      }
    } catch (e) {
      debugPrint('[EmergencyService] Error fetching emergency phone: $e');
    }

    final localPhone = AuthService.instance.currentUser?.emergencyPhone;
    if (localPhone != null && localPhone.trim().isNotEmpty) {
      return localPhone.trim();
    }
    return null;
  }

  /// Guarda el número de emergencia en Firestore y en la sesión actual
  Future<void> saveEmergencyPhone(String uid, String phone) async {
    final clean = phone.trim();
    if (uid.isEmpty || clean.isEmpty) return;

    await FirebaseFirestore.instance.collection('users').doc(uid).set({
      'emergencyPhone': clean,
    }, SetOptions(merge: true));

    final current = AuthService.instance.currentUser;
    if (current != null && current.uid == uid) {
      AuthService.instance.currentUser = current.copyWith(emergencyPhone: clean);
    }
  }

  /// Construye el mensaje completo con todos los datos del viaje y coordenadas
  String buildEmergencyMessage({
    required String reporterRole, // 'passenger' | 'driver'
    required String reporterName,
    required String reporterPhone,
    required double latitude,
    required double longitude,
    required String originAddress,
    required String destinationAddress,
    required double fare,
    String? driverName,
    String? driverPhone,
    String? driverPlate,
    String? driverVehicleModel,
    String? passengerName,
    String? passengerPhone,
  }) {
    final isPassenger = reporterRole == 'passenger';
    final mapsUrl = 'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';

    final buffer = StringBuffer();
    buffer.writeln('🚨 ¡ALERTA S.O.S. DE EMERGENCIA! 🚨');
    buffer.writeln('App Mijano Drive\n');

    if (isPassenger) {
      buffer.writeln('👤 PASAJERO(A): $reporterName');
      if (reporterPhone.isNotEmpty) buffer.writeln('📞 Teléfono: $reporterPhone');
      buffer.writeln('⚠️ Me encuentro en una situación de emergencia durante mi viaje y requiero asistencia inmediata.\n');
    } else {
      buffer.writeln('🚗 CONDUCTOR: $reporterName');
      if (reporterPhone.isNotEmpty) buffer.writeln('📞 Teléfono: $reporterPhone');
      if (driverPlate != null && driverPlate.isNotEmpty) buffer.writeln('🚘 Mi Placa: $driverPlate');
      buffer.writeln('⚠️ Me encuentro en una situación de emergencia durante el servicio de taxi y requiero asistencia inmediata.\n');
    }

    buffer.writeln('📍 MI UBICACIÓN EN TIEMPO REAL:');
    buffer.writeln(mapsUrl);
    buffer.writeln('Coordenadas: ${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}\n');

    buffer.writeln('📋 DATOS DEL VIAJE:');
    buffer.writeln('• Origen: ${originAddress.isNotEmpty ? originAddress : "Ubicación actual"}');
    buffer.writeln('• Destino: ${destinationAddress.isNotEmpty ? destinationAddress : "Por definir"}');
    buffer.writeln('• Tarifa: S/. ${fare.toStringAsFixed(2)}\n');

    if (isPassenger) {
      buffer.writeln('🚘 DATOS DEL VEHÍCULO Y CONDUCTOR:');
      if (driverName != null && driverName.isNotEmpty) buffer.writeln('• Conductor: $driverName');
      if (driverPhone != null && driverPhone.isNotEmpty) buffer.writeln('• Teléfono conductor: $driverPhone');
      if (driverPlate != null && driverPlate.isNotEmpty) buffer.writeln('• Placa: $driverPlate');
      if (driverVehicleModel != null && driverVehicleModel.isNotEmpty) buffer.writeln('• Modelo: $driverVehicleModel');
    } else {
      buffer.writeln('👤 DATOS DEL PASAJERO:');
      if (passengerName != null && passengerName.isNotEmpty) buffer.writeln('• Pasajero: $passengerName');
      if (passengerPhone != null && passengerPhone.isNotEmpty) buffer.writeln('• Teléfono pasajero: $passengerPhone');
    }

    buffer.writeln('\n🛡️ NOTA: La alerta ya ha sido enviada automáticamente a la central de monitoreo de Mijano Drive.');
    buffer.writeln('Por favor comunícate conmigo o avisa a las autoridades de inmediato.');

    return buffer.toString();
  }

  /// Envía el reporte mediante WhatsApp
  Future<bool> sendViaWhatsApp(String phone, String message) async {
    String clean = phone.replaceAll(RegExp(r'\D'), '');
    if (clean.length == 9 && !clean.startsWith('51')) {
      clean = '51$clean';
    }
    final uri = Uri.parse('https://wa.me/$clean?text=${Uri.encodeComponent(message)}');
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[EmergencyService] Error launching WhatsApp: $e');
      return false;
    }
  }

  /// Envía el reporte mediante SMS
  Future<bool> sendViaSms(String phone, String message) async {
    final clean = phone.replaceAll(RegExp(r'\D'), '');
    // Intento 1: esquema estándar URI con queryParameters
    final uri = Uri(
      scheme: 'sms',
      path: clean,
      queryParameters: {'body': message},
    );

    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri);
      }
    } catch (_) {}

    // Intento 2: fallback para Android / iOS con delimitador
    try {
      final isIOS = !kIsWeb && Platform.isIOS;
      final separator = isIOS ? '&' : '?';
      final fallbackUri = Uri.parse('sms:$clean${separator}body=${Uri.encodeComponent(message)}');
      return await launchUrl(fallbackUri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[EmergencyService] Error launching SMS: $e');
      return false;
    }
  }

  /// Abre WhatsApp con el contacto de emergencia para compartir el viaje y ubicación en tiempo real
  Future<void> shareTripOnWhatsApp({
    required BuildContext context,
    required String reporterRole, // 'passenger' | 'driver'
    required String tripId,
    required double latitude,
    required double longitude,
    required String destinationAddress,
    required double fare,
    String? originAddress,
    String? driverName,
    String? driverPhone,
    String? driverPlate,
    String? driverVehicleModel,
    String? passengerName,
    String? passengerPhone,
  }) async {
    final user = AuthService.instance.currentUser;
    final uid = user?.uid ?? '';
    String? phone = await getEmergencyPhone(uid);

    if (!context.mounted) return;

    if (phone == null || phone.trim().isEmpty) {
      // Pedir número si no está configurado
      final enteredPhone = await _showAddEmergencyPhoneDialog(context, uid);
      if (enteredPhone == null || enteredPhone.trim().isEmpty) return;
      phone = enteredPhone;
    }

    // 1. Iniciar transmisión activa en Firebase Realtime Database
    await RealtimeTrackingService.instance.startTracking(
      tripId: tripId,
      initialLatitude: latitude,
      initialLongitude: longitude,
      originAddress: originAddress ?? 'Ubicación actual',
      destinationAddress: destinationAddress,
      fare: fare,
      passengerName: passengerName ?? (reporterRole == 'passenger' ? user?.name : null),
      passengerPhone: passengerPhone ?? (reporterRole == 'passenger' ? user?.phone : null),
      driverName: driverName ?? (reporterRole == 'driver' ? user?.name : null),
      driverPhone: driverPhone ?? (reporterRole == 'driver' ? user?.phone : null),
      driverPlate: driverPlate,
      driverVehicleModel: driverVehicleModel,
    );

    final trackingWebUrl = RealtimeTrackingService.instance.getTrackingUrl(tripId);
    final mapsUrl = 'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';
    final isPassenger = reporterRole == 'passenger';

    final buffer = StringBuffer();
    buffer.writeln('📍 *SEGUIMIENTO EN TIEMPO REAL - MIJANO DRIVE* 📍\n');
    buffer.writeln('Hola, te comparto mi viaje en curso:');
    buffer.writeln('🛰️ *Sigue mi ubicación en vivo aquí:*');
    buffer.writeln(trackingWebUrl);
    buffer.writeln('\n🗺️ *Ubicación GPS actual:*');
    buffer.writeln(mapsUrl);
    buffer.writeln('\n📋 *Datos del viaje:*');
    if (originAddress != null && originAddress.isNotEmpty) {
      buffer.writeln('• Origen: $originAddress');
    }
    buffer.writeln('• Destino: $destinationAddress');
    buffer.writeln('• Tarifa: S/. ${fare.toStringAsFixed(2)}');

    if (isPassenger) {
      buffer.writeln('\n🚘 *Conductor y vehículo:*');
      if (driverName != null && driverName.isNotEmpty) buffer.writeln('• Conductor: $driverName');
      if (driverPlate != null && driverPlate.isNotEmpty) buffer.writeln('• Placa: $driverPlate');
      if (driverVehicleModel != null && driverVehicleModel.isNotEmpty) buffer.writeln('• Vehículo: $driverVehicleModel');
    } else {
      if (passengerName != null && passengerName.isNotEmpty) {
        buffer.writeln('\n👤 *Pasajero:* $passengerName');
      }
    }

    buffer.writeln('\n_(Al finalizar el viaje, el enlace se cerrará automáticamente e indicará "Viaje terminado")_');

    await sendViaWhatsApp(phone, buffer.toString());
  }

  Future<String?> _showAddEmergencyPhoneDialog(BuildContext context, String uid) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.contact_phone, color: Color(0xFF25D366)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Número de emergencia',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Para compartir tu viaje y ubicación en tiempo real por WhatsApp, ingresa el número de tu contacto de confianza:',
              style: TextStyle(fontSize: 13, color: Colors.black87),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              keyboardType: TextInputType.phone,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Ej: 987654321',
                prefixIcon: const Icon(Icons.phone, size: 20),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            onPressed: () async {
              final text = controller.text.trim();
              if (text.length >= 6) {
                await saveEmergencyPhone(uid, text);
                if (ctx.mounted) Navigator.pop(ctx, text);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Guardar y abrir WhatsApp'),
          ),
        ],
      ),
    );
  }

  /// Procesa la alerta SOS:
  /// 1. Envía la alerta al panel administrativo en Firestore en tiempo real.
  /// 2. Abre el modal de emergencia para enviar el reporte completo al contacto de emergencia guardado.
  Future<void> handleSosTrigger({
    required BuildContext context,
    required String reporterRole, // 'passenger' | 'driver'
    required String tripId,
    required double latitude,
    required double longitude,
    required String originAddress,
    required String destinationAddress,
    required double fare,
    String? driverId,
    String? driverName,
    String? driverPhone,
    String? driverPlate,
    String? driverVehicleModel,
    String? passengerName,
    String? passengerPhone,
    String? city,
    VoidCallback? onSosDispatched,
  }) async {
    final user = AuthService.instance.currentUser;
    final uid = user?.uid ?? '';

    // 1. Obtener número de emergencia guardado
    String? emergencyPhone = await getEmergencyPhone(uid);

    // 2. Enviar inmediatamente al panel administrativo
    try {
      await FirestoreService.instance.createSosAlert(
        driverId: driverId ?? (reporterRole == 'driver' ? uid : 'Sin asignar'),
        latitude: latitude,
        longitude: longitude,
        city: city ?? user?.city ?? 'Tarapoto',
        name: reporterRole == 'passenger'
            ? (user?.name ?? passengerName)
            : (user?.name ?? driverName),
        phone: reporterRole == 'passenger'
            ? (user?.phone ?? passengerPhone)
            : (user?.phone ?? driverPhone),
        plate: driverPlate ?? user?.vehiclePlate,
        emergencyPhone: emergencyPhone,
        reportedBy: reporterRole,
      );
      onSosDispatched?.call();
    } catch (e) {
      debugPrint('[EmergencyService] Error registrando SOS en Firestore: $e');
    }

    if (!context.mounted) return;

    // 3. Construir mensaje
    final message = buildEmergencyMessage(
      reporterRole: reporterRole,
      reporterName: (reporterRole == 'passenger'
              ? (user?.name ?? passengerName)
              : (user?.name ?? driverName)) ??
          'Usuario',
      reporterPhone: (reporterRole == 'passenger'
              ? (user?.phone ?? passengerPhone)
              : (user?.phone ?? driverPhone)) ??
          '',
      latitude: latitude,
      longitude: longitude,
      originAddress: originAddress,
      destinationAddress: destinationAddress,
      fare: fare,
      driverName: driverName,
      driverPhone: driverPhone,
      driverPlate: driverPlate,
      driverVehicleModel: driverVehicleModel,
      passengerName: passengerName,
      passengerPhone: passengerPhone,
    );

    // 4. Mostrar el modal de emergencia interactivo
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _EmergencyBottomSheet(
        uid: uid,
        initialEmergencyPhone: emergencyPhone,
        message: message,
        latitude: latitude,
        longitude: longitude,
        originAddress: originAddress,
        destinationAddress: destinationAddress,
        fare: fare,
        reporterRole: reporterRole,
      ),
    );
  }
}

class _EmergencyBottomSheet extends StatefulWidget {
  final String uid;
  final String? initialEmergencyPhone;
  final String message;
  final double latitude;
  final double longitude;
  final String originAddress;
  final String destinationAddress;
  final double fare;
  final String reporterRole;

  const _EmergencyBottomSheet({
    required this.uid,
    required this.initialEmergencyPhone,
    required this.message,
    required this.latitude,
    required this.longitude,
    required this.originAddress,
    required this.destinationAddress,
    required this.fare,
    required this.reporterRole,
  });

  @override
  State<_EmergencyBottomSheet> createState() => _EmergencyBottomSheetState();
}

class _EmergencyBottomSheetState extends State<_EmergencyBottomSheet> {
  late String? _currentPhone;
  final TextEditingController _phoneController = TextEditingController();
  bool _isSavingPhone = false;
  bool _showPreview = false;

  @override
  void initState() {
    super.initState();
    _currentPhone = widget.initialEmergencyPhone;
    if (_currentPhone != null) {
      _phoneController.text = _currentPhone!;
    }
  }

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _savePhone() async {
    final text = _phoneController.text.trim();
    if (text.isEmpty || text.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Por favor ingresa un número de teléfono válido (mínimo 6 dígitos).'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSavingPhone = true);
    await EmergencyService.instance.saveEmergencyPhone(widget.uid, text);
    if (!mounted) return;

    setState(() {
      _currentPhone = text;
      _isSavingPhone = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Número de emergencia guardado con éxito.'),
        backgroundColor: Colors.green,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPhone = _currentPhone != null && _currentPhone!.trim().isNotEmpty;
    final keyboardSpace = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + keyboardSpace,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Barra superior de agarre
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Cabecera de Alerta SOS
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.emergency, color: Colors.red, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '¡ALERTA S.O.S. ACTIVADA!',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: Colors.red,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(Icons.check_circle, color: Colors.green[700], size: 14),
                          const SizedBox(width: 4),
                          const Expanded(
                            child: Text(
                              'Enviada a la central administrativa',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Tarjeta de contacto de emergencia
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F9FA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.grey[300]!),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.contact_phone, color: Colors.amber[800], size: 18),
                          const SizedBox(width: 6),
                          const Text(
                            'Contacto de Emergencia',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      if (hasPhone)
                        TextButton(
                          onPressed: () {
                            setState(() => _currentPhone = null);
                          },
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(50, 24),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Cambiar', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (hasPhone) ...[
                    Row(
                      children: [
                        const Icon(Icons.phone, size: 16, color: Colors.black54),
                        const SizedBox(width: 6),
                        Text(
                          _currentPhone!,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: Colors.black87,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Se enviará un reporte con tus coordenadas GPS exactas, mapa y datos del viaje.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ] else ...[
                    const Text(
                      'No tienes un número de emergencia guardado. Ingresa el número de tu familiar para enviarle el reporte:',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              hintText: 'Ej: 987654321',
                              prefixIcon: const Icon(Icons.phone, size: 18),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _isSavingPhone ? null : _savePhone,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: MijanoTheme.sol,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: _isSavingPhone
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('Guardar', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Botones de acción: WhatsApp y SMS
            if (hasPhone) ...[
              ElevatedButton.icon(
                onPressed: () async {
                  await EmergencyService.instance.sendViaWhatsApp(_currentPhone!, widget.message);
                },
                icon: const Icon(Icons.chat_bubble, color: Colors.white, size: 20),
                label: const Text(
                  'Enviar reporte por WhatsApp',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366), // Color oficial WhatsApp
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 1,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: () async {
                  await EmergencyService.instance.sendViaSms(_currentPhone!, widget.message);
                },
                icon: const Icon(Icons.sms, color: Colors.white, size: 20),
                label: const Text(
                  'Enviar reporte por SMS (Mensaje de texto)',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E293B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 1,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Opción de ver datos del reporte
            InkWell(
              onTap: () => setState(() => _showPreview = !_showPreview),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _showPreview ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                      size: 18,
                      color: Colors.black54,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _showPreview ? 'Ocultar datos del reporte' : 'Ver datos que se enviarán',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            if (_showPreview) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey[100],
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey[300]!),
                ),
                child: SelectableText(
                  widget.message,
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace', height: 1.4),
                ),
              ),
            ],

            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar ventana', style: TextStyle(color: Colors.grey)),
            ),
          ],
        ),
      ),
    );
  }
}
