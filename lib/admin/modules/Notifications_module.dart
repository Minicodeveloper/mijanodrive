import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import '../../services/sound_service.dart';
import '../../services/fcm_sender_service.dart';
import '../../services/notification_service.dart';

class AdminNotificationsScreen extends StatefulWidget {
  const AdminNotificationsScreen({super.key});

  @override
  State<AdminNotificationsScreen> createState() => _AdminNotificationsScreenState();
}

class _AdminNotificationsScreenState extends State<AdminNotificationsScreen> {
  String? _currentlyPlayingSound;
  String? _uploadingSoundKey;

  void _showNewCampaignModal(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const NewCampaignDialog(),
    );
  }

  void _showFcmConfigModal(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const FcmConfigDialog(),
    );
  }

  Future<void> _updateCampaignStatus(String docId, String status) async {
    await FirebaseFirestore.instance.collection('push_campaigns').doc(docId).update({'status': status});
  }

  Future<void> _resendCampaign(Map<String, dynamic> data) async {
    final Map<String, dynamic> newData = {
      'title': data['title'] ?? '',
      'message': data['message'] ?? '',
      'audience': data['audience'] ?? 'PASSENGER',
      'targetVehicleType': data['targetVehicleType'] ?? 'ALL',
      'filterType': data['filterType'] ?? 'none',
      'filterDetails': data['filterDetails'] ?? {},
      'createdAt': FieldValue.serverTimestamp(),
      'status': 'sent',
      'sentCount': 1,
      'failedCount': 0,
      'scheduledAt': null,
      'repeat': 'none',
      'repeatDays': null,
    };
    
    try {
      await FirebaseFirestore.instance.collection('push_campaigns').add(newData);
      
      // Mostrar y reproducir de inmediato en el dispositivo
      await NotificationService.showGeneralCampaignNotification(
        title: data['title'] ?? 'Mijano Drive',
        body: data['message'] ?? '',
      );

      // Enviar push a FCM para llegar a dispositivos con la app cerrada o en segundo plano
      unawaited(FcmSenderService.instance.sendCampaignPush(
        title: data['title'] ?? '',
        message: data['message'] ?? '',
        audience: data['audience'] ?? 'PASSENGER',
        targetVehicleType: data['targetVehicleType'] ?? 'ALL',
      ));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('¡Campaña reenviada con éxito (Enviada a los dispositivos)!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al reenviar la campaña: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _pickAndUploadSound(String soundKey) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'wav', 'm4a', 'aac', 'ogg'],
        withData: true,
      );

      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      Uint8List? bytes = file.bytes;

      if (bytes == null && !kIsWeb && file.path != null) {
        final ioFile = File(file.path!);
        bytes = await ioFile.readAsBytes();
      }

      if (bytes == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No se pudieron leer los datos del archivo seleccionado.'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      setState(() => _uploadingSoundKey = soundKey);

      await SoundService.instance.uploadSoundFile(
        type: soundKey,
        fileBytes: bytes,
        fileName: file.name,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('¡Melodía "${file.name}" actualizada con éxito!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al subir la melodía: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _uploadingSoundKey = null);
      }
    }
  }

  Widget _buildSingleSoundCard({
    required String title,
    required String subtitle,
    required String soundKey,
    required String soundName,
    required String? soundUrl,
    required bool isEnabled,
    required double volume,
    required IconData icon,
    required Color iconColor,
  }) {
    final isCustom = soundUrl != null && soundUrl.isNotEmpty;
    final isPlaying = _currentlyPlayingSound == soundKey;
    final isUploading = _uploadingSoundKey == soundKey;
    final plomoColor = Colors.grey[500]!;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF262626),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isPlaying
              ? iconColor.withValues(alpha: 0.8)
              : (isEnabled ? Colors.grey[800]! : Colors.grey[850]!),
          width: isPlaying ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isEnabled
                      ? iconColor.withValues(alpha: 0.15)
                      : const Color(0xFF333333),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  icon,
                  color: isEnabled ? iconColor : plomoColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: isEnabled ? Colors.white : Colors.white60,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(color: Colors.grey, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: isEnabled,
                activeThumbColor: iconColor,
                inactiveThumbColor: Colors.grey[400],
                inactiveTrackColor: Colors.grey[800],
                onChanged: (val) async {
                  if (!val && isPlaying) {
                    await SoundService.instance.stopPreview(type: soundKey);
                    if (mounted) setState(() => _currentlyPlayingSound = null);
                  }
                  await SoundService.instance.toggleSound(type: soundKey, enabled: val);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black38,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  isCustom ? Icons.cloud_done : Icons.folder,
                  color: isEnabled
                      ? (isCustom ? Colors.greenAccent : Colors.grey)
                      : Colors.grey[600],
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    soundName,
                    style: TextStyle(
                      color: isEnabled ? Colors.white70 : Colors.grey[500],
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isEnabled
                        ? (isCustom
                            ? Colors.blue.withValues(alpha: 0.2)
                            : Colors.grey.withValues(alpha: 0.2))
                        : Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    isCustom ? 'Personalizado' : 'Por defecto',
                    style: TextStyle(
                      color: isEnabled
                          ? (isCustom ? Colors.blueAccent : Colors.grey)
                          : Colors.grey[500],
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Control de Volumen interactivo e independiente (bloqueado si está desactivado)
          IgnorePointer(
            ignoring: !isEnabled,
            child: StatefulBuilder(
              builder: (context, setLocalState) {
                double localVol = volume.clamp(0.0, 1.0);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isEnabled
                          ? Colors.white12
                          : Colors.white.withValues(alpha: 0.04),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                localVol <= 0.01
                                    ? Icons.volume_off
                                    : localVol < 0.5
                                        ? Icons.volume_down
                                        : Icons.volume_up,
                                color: isEnabled ? iconColor : Colors.grey[600],
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                isEnabled ? 'Volumen:' : 'Volumen (bloqueado):',
                                style: TextStyle(
                                  color: isEnabled ? Colors.white70 : Colors.grey[600],
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${(localVol * 100).round()}%',
                            style: TextStyle(
                              color: isEnabled ? iconColor : Colors.grey[600],
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 4,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                          activeTrackColor: isEnabled ? iconColor : Colors.grey[700],
                          inactiveTrackColor: isEnabled ? Colors.white24 : Colors.grey[850],
                          thumbColor: isEnabled ? iconColor : Colors.grey[600],
                          overlayColor: (isEnabled ? iconColor : Colors.grey).withValues(alpha: 0.2),
                          disabledActiveTrackColor: Colors.grey[700],
                          disabledInactiveTrackColor: Colors.grey[850],
                          disabledThumbColor: Colors.grey[600],
                        ),
                        child: Slider(
                          value: localVol,
                          min: 0.0,
                          max: 1.0,
                          divisions: 100,
                          label: '${(localVol * 100).round()}%',
                          onChanged: isEnabled
                              ? (newVal) {
                                  setLocalState(() => localVol = newVal);
                                  SoundService.instance.setRealtimeVolume(
                                    type: soundKey,
                                    volume: newVal,
                                  );
                                }
                              : null,
                          onChangeEnd: isEnabled
                              ? (finalVal) async {
                                  await SoundService.instance.setVolume(
                                    type: soundKey,
                                    volume: finalVal,
                                  );
                                }
                              : null,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: !isEnabled
                    ? null
                    : () async {
                        if (isPlaying) {
                          await SoundService.instance.stopPreview(type: soundKey);
                          if (mounted) setState(() => _currentlyPlayingSound = null);
                        } else {
                          if (mounted) setState(() => _currentlyPlayingSound = soundKey);
                          await SoundService.instance.playPreview(type: soundKey, customUrl: soundUrl);
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: isEnabled
                      ? (isPlaying ? Colors.redAccent : iconColor)
                      : const Color(0xFF383838),
                  disabledBackgroundColor: const Color(0xFF383838),
                  foregroundColor: isEnabled
                      ? (soundKey == 'app' ? Colors.black87 : Colors.white)
                      : Colors.grey[500],
                  disabledForegroundColor: Colors.grey[500],
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                icon: Icon(
                  isPlaying ? Icons.stop : Icons.play_arrow,
                  size: 16,
                  color: isEnabled
                      ? (isPlaying
                          ? Colors.white
                          : (soundKey == 'app' ? Colors.black87 : Colors.white))
                      : Colors.grey[500],
                ),
                label: Text(
                  isPlaying ? 'Detener' : 'Probar sonido',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isEnabled
                        ? (isPlaying
                            ? Colors.white
                            : (soundKey == 'app' ? Colors.black87 : Colors.white))
                        : Colors.grey[500],
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: isUploading ? null : () => _pickAndUploadSound(soundKey),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isEnabled ? Colors.white : Colors.grey[500],
                  disabledForegroundColor: Colors.grey[600],
                  side: BorderSide(
                    color: isEnabled ? Colors.grey : Colors.grey[800]!,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                icon: isUploading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Icon(
                        Icons.upload_file,
                        size: 16,
                        color: isEnabled ? Colors.white : Colors.grey[500],
                      ),
                label: Text(
                  isUploading ? 'Subiendo...' : 'Cambiar MP3',
                  style: TextStyle(
                    fontSize: 12,
                    color: isEnabled ? Colors.white : Colors.grey[500],
                  ),
                ),
              ),
              if (isCustom && isEnabled)
                TextButton.icon(
                  onPressed: () async {
                    await SoundService.instance.resetToDefault(soundKey);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Melodía restablecida a la predeterminada.'),
                          backgroundColor: Colors.blueAccent,
                        ),
                      );
                    }
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                  icon: const Icon(Icons.restore, size: 14),
                  label: const Text('Restablecer original', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSoundSettingsSection() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('app_settings').doc('sounds').snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? {};
        final appSoundName = data['appEntrySoundName'] as String? ?? 'melodia_app.mp3';
        final appSoundUrl = data['appEntrySoundUrl'] as String?;
        final appSoundEnabled = data['appEntrySoundEnabled'] as bool? ?? true;
        final appSoundVolume = (data['appEntryVolume'] as num?)?.toDouble() ?? 1.0;

        final notifSoundName = data['notificationSoundName'] as String? ?? 'melodia_notificacion.mp3';
        final notifSoundUrl = data['notificationSoundUrl'] as String?;
        final notifSoundEnabled = data['notificationSoundEnabled'] as bool? ?? true;
        final notifSoundVolume = (data['notificationVolume'] as num?)?.toDouble() ?? 1.0;

        return Container(
          margin: const EdgeInsets.only(bottom: 24),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E1E),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey[850]!),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.music_note, color: Colors.amberAccent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Melodías y Sonidos de la App',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Personaliza la melodía de bienvenida al entrar a la app y la alerta sonora para notificaciones masivas',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 700;
                    final sound1 = _buildSingleSoundCard(
                      title: 'Melodía al Ingresar a la App',
                      subtitle: 'Suena automáticamente cuando el pasajero o conductor abre la app (melodia_app.mp3)',
                      soundKey: 'app',
                      soundName: appSoundName,
                      soundUrl: appSoundUrl,
                      isEnabled: appSoundEnabled,
                      volume: appSoundVolume,
                      icon: Icons.directions_car_filled,
                      iconColor: const Color(0xFFF9D408),
                    );
                    final sound2 = _buildSingleSoundCard(
                      title: 'Melodía de Notificaciones Push',
                      subtitle: 'Suena cuando llega una notificación push masiva o alerta de viaje (melodia_notificacion.mp3)',
                      soundKey: 'notification',
                      soundName: notifSoundName,
                      soundUrl: notifSoundUrl,
                      isEnabled: notifSoundEnabled,
                      volume: notifSoundVolume,
                      icon: Icons.notifications_active,
                      iconColor: Colors.blueAccent,
                    );

                    if (isNarrow) {
                      return Column(
                        children: [
                          sound1,
                          const SizedBox(height: 16),
                          sound2,
                        ],
                      );
                    } else {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: sound1),
                          const SizedBox(width: 16),
                          Expanded(child: sound2),
                        ],
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.notifications, color: Colors.blueAccent, size: 28),
                ),
                const SizedBox(width: 16),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Notificaciones',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Gestiona notificaciones push y campañas masivas',
                        style: TextStyle(color: Colors.grey, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            _buildSoundSettingsSection(),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E1E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey[850]!),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(20.0),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isSmall = constraints.maxWidth < 500;
                        final textBlock = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('📢 ', style: TextStyle(fontSize: 18)),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: const [
                                  Text(
                                    'Campañas Push Masivas',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Envía notificaciones push masivas a clientes o conductores con segmentación avanzada',
                                    style: TextStyle(color: Colors.grey, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                        final btnFcm = OutlinedButton.icon(
                          onPressed: () => _showFcmConfigModal(context),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFF9D408),
                            side: const BorderSide(color: Color(0xFFF9D408)),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          icon: const Icon(Icons.settings_remote, size: 18),
                          label: const Text('Configurar FCM (App Cerrada)'),
                        );

                        final btn = ElevatedButton.icon(
                          onPressed: () => _showNewCampaignModal(context),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blueAccent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Nueva Campaña'),
                        );

                        if (isSmall) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              textBlock,
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [btnFcm, btn],
                              ),
                            ],
                          );
                        } else {
                          return Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(child: textBlock),
                              const SizedBox(width: 16),
                              Wrap(
                                spacing: 10,
                                children: [btnFcm, btn],
                              ),
                            ],
                          );
                        }
                      },
                    ),
                  ),
                  const Divider(color: Colors.grey, height: 1),
                  StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('push_campaigns')
                        .orderBy('createdAt', descending: true)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.all(40.0),
                          child: Center(child: CircularProgressIndicator(color: Colors.blueAccent)),
                        );
                      }

                      if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(40.0),
                          child: Center(
                            child: Text(
                              'No hay campañas masivas registradas.',
                              style: TextStyle(color: Colors.grey),
                            ),
                          ),
                        );
                      }

                      final docs = snapshot.data!.docs;

                      return ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: docs.length,
                        separatorBuilder: (_, __) => Divider(color: Colors.grey[850], height: 1),
                        itemBuilder: (context, index) {
                          final data = docs[index].data() as Map<String, dynamic>;
                          final docId = docs[index].id;
                          final title = data['title'] ?? '';
                          final message = data['message'] ?? '';
                          final audience = data['audience'] ?? 'PASSENGER';

                          final status = data['status'] ?? 'sent';
                          final scheduledAt = data['scheduledAt'] as Timestamp?;
                          final repeat = data['repeat'] ?? 'none';
                          
                          final sentCount = data['sentCount'] as int? ?? 0;
                          final failedCount = data['failedCount'] as int? ?? 0;

                          String dateStr = '';
                          if (scheduledAt != null && status == 'scheduled') {
                            final limaTime = scheduledAt.toDate().toUtc().subtract(const Duration(hours: 5));
                            dateStr = 'Prog: ${DateFormat('dd/MM/yyyy hh:mm a').format(limaTime)}';
                          } else {
                            final timestamp = data['createdAt'] as Timestamp?;
                            dateStr = timestamp != null
                                ? DateFormat('dd/MM/yyyy hh:mm a').format(timestamp.toDate().toUtc().subtract(const Duration(hours: 5)))
                                : 'Reciente';
                          }

                          Color statusColor;
                          String statusText;
                          switch (status) {
                            case 'scheduled':
                              statusColor = Colors.orangeAccent;
                              statusText = 'Programada';
                              break;
                            case 'sending':
                              statusColor = Colors.blueAccent;
                              statusText = 'Enviando';
                              break;
                            case 'cancelled':
                              statusColor = Colors.redAccent;
                              statusText = 'Cancelada';
                              break;
                            case 'error':
                              statusColor = Colors.red;
                              statusText = 'Con errores';
                              break;
                            case 'sent':
                            default:
                              statusColor = Colors.green;
                              statusText = 'Enviada';
                              break;
                          }

                          String repeatStr = '';
                          if (repeat == 'daily') repeatStr = ' (Diario)';
                          if (repeat == 'weekly') repeatStr = ' (Semanal)';

                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 260),
                                  child: Row(
                                    children: [
                                      const Text('📱', style: TextStyle(fontSize: 16)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              title,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              message,
                                              style: const TextStyle(color: Colors.grey, fontSize: 12),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: statusColor.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: statusColor.withOpacity(0.5)),
                                  ),
                                  child: Text(
                                    statusText,
                                    style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: audience == 'PASSENGER' ? Colors.blue[900] : Colors.orange[900],
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    audience,
                                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                if (audience == 'DRIVER') ...[
                                  Builder(
                                    builder: (context) {
                                      final targetVehicle = (data['targetVehicleType'] ?? 'ALL').toString().toUpperCase();
                                      String vehicleLabel = 'Todos';
                                      if (targetVehicle == 'MOTOTAXI') vehicleLabel = '🛺 Mototaxis';
                                      if (targetVehicle == 'AUTO') vehicleLabel = '🚗 Autos';
                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withOpacity(0.15),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.amber.withOpacity(0.4)),
                                        ),
                                        child: Text(
                                          vehicleLabel,
                                          style: const TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                                Text(
                                  '$dateStr$repeatStr',
                                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                                ),
                                if (status == 'sent' || status == 'error' || status == 'sending') ...[
                                  Text(
                                    'Enviados: $sentCount | Errores: $failedCount',
                                    style: const TextStyle(color: Colors.grey, fontSize: 11),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _resendCampaign(data),
                                    icon: const Icon(Icons.refresh, size: 16, color: Colors.blueAccent),
                                    label: const Text('Reenviar', style: TextStyle(color: Colors.blueAccent, fontSize: 12)),
                                  ),
                                ],
                                if (status == 'scheduled') ...[
                                  TextButton.icon(
                                    onPressed: () => _updateCampaignStatus(docId, 'cancelled'),
                                    icon: const Icon(Icons.cancel, size: 16, color: Colors.redAccent),
                                    label: const Text('Cancelar', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                                  ),
                                ],
                                if (status != 'scheduled')
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                                    onPressed: () async {
                                      await FirebaseFirestore.instance.collection('push_campaigns').doc(docId).delete();
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NewCampaignDialog extends StatefulWidget {
  const NewCampaignDialog({super.key});

  @override
  State<NewCampaignDialog> createState() => _NewCampaignDialogState();
}

class _NewCampaignDialogState extends State<NewCampaignDialog> {
  final _titleController = TextEditingController();
  final _messageController = TextEditingController();

  String _selectedAudience = 'PASSENGER';
  String _targetVehicleType = 'ALL';
  String _filterType = 'none';

  double _minAge = 18;
  double _maxAge = 50;

  String _selectedTimeUnit = 'Meses';
  final _timeValueController = TextEditingController();

  int _daysWithoutTrips = 7;

  // Nuevos campos para programación
  String _scheduleType = 'now'; // now, scheduled
  DateTime? _scheduledDate;
  TimeOfDay? _scheduledTime;
  String _repeatType = 'none'; // none, daily, weekly
  final List<int> _repeatDays = []; // 1=Lun .. 7=Dom

  bool _isLoading = false;

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    _timeValueController.dispose();
    super.dispose();
  }

  DateTime get _limaTimeNow {
    return DateTime.now().toUtc().subtract(const Duration(hours: 5));
  }

  Future<void> _pickDate() async {
    final nowLima = _limaTimeNow;
    final initial = _scheduledDate ?? nowLima;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(nowLima) ? nowLima : initial,
      firstDate: nowLima,
      lastDate: nowLima.add(const Duration(days: 365)),
      builder: (context, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Colors.blueAccent,
            onPrimary: Colors.white,
            surface: Color(0xFF2C2C2C),
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() => _scheduledDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final initial = _scheduledTime ?? TimeOfDay.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder: (context, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Colors.blueAccent,
            onPrimary: Colors.white,
            surface: Color(0xFF2C2C2C),
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() => _scheduledTime = picked);
    }
  }

  DateTime? _getScheduledUtc() {
    if (_scheduleType == 'now') return null;
    if (_scheduledDate == null || _scheduledTime == null) return null;
    final limaSelected = DateTime(
      _scheduledDate!.year, _scheduledDate!.month, _scheduledDate!.day,
      _scheduledTime!.hour, _scheduledTime!.minute,
    );
    return limaSelected.add(const Duration(hours: 5)).toUtc();
  }

  String _getScheduleSummary() {
    if (_scheduleType == 'now') return 'Se enviará inmediatamente.';
    if (_scheduledDate == null || _scheduledTime == null) {
      return 'Seleccione fecha y hora.';
    }
    final limaSelected = DateTime(
      _scheduledDate!.year, _scheduledDate!.month, _scheduledDate!.day,
      _scheduledTime!.hour, _scheduledTime!.minute,
    );
    final dateStr = DateFormat('dd/MM/yyyy').format(limaSelected);
    final timeStr = DateFormat('hh:mm a').format(limaSelected);
    return 'Se enviará el $dateStr a las $timeStr (hora Perú).';
  }

  void _toggleRepeatDay(int day) {
    setState(() {
      if (_repeatDays.contains(day)) {
        _repeatDays.remove(day);
      } else {
        _repeatDays.add(day);
      }
    });
  }

  Future<void> _sendCampaign() async {
    if (_titleController.text.isEmpty || _messageController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Por favor completa el título y el mensaje')),
      );
      return;
    }

    DateTime? scheduledUtc;
    if (_scheduleType == 'scheduled') {
      scheduledUtc = _getScheduledUtc();
      if (scheduledUtc == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Seleccione fecha y hora válidas')),
        );
        return;
      }
      final nowUtc = DateTime.now().toUtc();
      if (scheduledUtc.difference(nowUtc).inMinutes < 2) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('La hora programada debe ser al menos 2 minutos en el futuro')),
        );
        return;
      }
      if (_repeatType == 'weekly' && _repeatDays.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Seleccione al menos un día de la semana')),
        );
        return;
      }
    }

    setState(() => _isLoading = true);

    try {
      final title = _titleController.text.trim();
      final body = _messageController.text.trim();
      final audience = _selectedAudience;

      final status = _scheduleType == 'now' ? 'sent' : 'scheduled';
      final scheduledAt = scheduledUtc != null ? Timestamp.fromDate(scheduledUtc) : null;

      final targetVeh = audience == 'DRIVER' ? _targetVehicleType : 'ALL';

      await FirebaseFirestore.instance.collection('push_campaigns').add({
        'title': title,
        'message': body,
        'audience': audience,
        'targetVehicleType': targetVeh,
        'filterType': _filterType,
        'filterDetails': _getFilterDetailsMap(),
        'createdAt': FieldValue.serverTimestamp(),
        'status': status,
        'sentCount': _scheduleType == 'now' ? 1 : 0,
        'failedCount': 0,
        'scheduledAt': scheduledAt,
        'repeat': _scheduleType == 'now' ? 'none' : _repeatType,
        'repeatDays': (_scheduleType == 'scheduled' && _repeatType == 'weekly') ? _repeatDays : null,
      });

      // Disparar de inmediato en el dispositivo emisor y enviar push en segundo plano / app cerrada
      if (_scheduleType == 'now') {
        await NotificationService.showGeneralCampaignNotification(
          title: title,
          body: body,
        );

        unawaited(FcmSenderService.instance.sendCampaignPush(
          title: title,
          message: body,
          audience: audience,
          targetVehicleType: targetVeh,
        ));
      }

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_scheduleType == 'now' ? '¡Campaña iniciada con éxito!' : '¡Campaña programada!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al enviar la campaña: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Map<String, dynamic> _getFilterDetailsMap() {
    switch (_filterType) {
      case 'age_range':
        return {'minAge': _minAge, 'maxAge': _maxAge};
      case 'time_in_app':
        return {'value': _timeValueController.text.trim(), 'unit': _selectedTimeUnit};
      case 'inactive_time':
        return {'daysWithoutTrips': _daysWithoutTrips};
      default:
        return {'description': 'Sin filtros adicionales'};
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: const Color(0xFF1E1E1E),
      title: const Text(
        'Nueva Campaña Push Masiva',
        style: TextStyle(color: Colors.white, fontSize: 18),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Título de la notificación', style: TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: _titleController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Ej. ¡Promoción especial fin de semana!',
                  hintStyle: const TextStyle(color: Colors.grey),
                  filled: true,
                  fillColor: Colors.black26,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(height: 16),

              const Text('Mensaje', style: TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: _messageController,
                maxLines: 3,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Escribe el cuerpo del mensaje...',
                  hintStyle: const TextStyle(color: Colors.grey),
                  filled: true,
                  fillColor: Colors.black26,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Audiencia Principal', style: TextStyle(color: Colors.grey, fontSize: 12)),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          value: _selectedAudience,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF2C2C2C),
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.black26,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'PASSENGER', child: Text('Pasajeros (Clientes)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'DRIVER', child: Text('Conductores', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (val) => setState(() => _selectedAudience = val!),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Momento de envío', style: TextStyle(color: Colors.grey, fontSize: 12)),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          value: _scheduleType,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF2C2C2C),
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.black26,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'now', child: Text('Enviar ahora', maxLines: 1, overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'scheduled', child: Text('Programar', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (val) => setState(() => _scheduleType = val!),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (_selectedAudience == 'DRIVER') ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.withOpacity(0.4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.directions_car, color: Colors.amberAccent, size: 18),
                          SizedBox(width: 8),
                          Text(
                            'Tipo de Vehículo (Solo Conductores)',
                            style: TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Selecciona qué tipo de conductores recibirán la notificación:',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: _targetVehicleType,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF2C2C2C),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.black45,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'ALL',
                            child: Text('🚖 Todos los conductores (Auto y Mototaxi)'),
                          ),
                          DropdownMenuItem(
                            value: 'MOTOTAXI',
                            child: Text('🛺 Solo Mototaxis'),
                          ),
                          DropdownMenuItem(
                            value: 'AUTO',
                            child: Text('🚗 Solo Autos / Carros'),
                          ),
                        ],
                        onChanged: (val) => setState(() => _targetVehicleType = val ?? 'ALL'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              if (_scheduleType == 'scheduled') ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green.withOpacity(0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🗓 Programación', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _pickDate,
                              icon: const Icon(Icons.calendar_today, size: 16, color: Colors.white70),
                              label: Text(
                                _scheduledDate == null ? 'Elegir Fecha' : DateFormat('dd/MM/yyyy').format(_scheduledDate!),
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _pickTime,
                              icon: const Icon(Icons.access_time, size: 16, color: Colors.white70),
                              label: Text(
                                _scheduledTime == null ? 'Elegir Hora' : _scheduledTime!.format(context),
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(_getScheduleSummary(), style: const TextStyle(color: Colors.orangeAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      const Text('Repetición:', style: TextStyle(color: Colors.grey, fontSize: 12)),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        value: _repeatType,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF2C2C2C),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.black45,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'none', child: Text('Una sola vez', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'daily', child: Text('Todos los días a esta hora', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'weekly', child: Text('Días de la semana', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) => setState(() => _repeatType = val!),
                      ),
                      if (_repeatType == 'weekly') ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (int i = 1; i <= 7; i++)
                              ChoiceChip(
                                label: Text(['L', 'M', 'X', 'J', 'V', 'S', 'D'][i - 1]),
                                selected: _repeatDays.contains(i),
                                onSelected: (_) => _toggleRepeatDay(i),
                                selectedColor: Colors.blueAccent.withOpacity(0.5),
                                backgroundColor: Colors.black45,
                                labelStyle: const TextStyle(color: Colors.white),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              const Text('Segmentación y Filtros Avanzados', style: TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _filterType,
                isExpanded: true,
                dropdownColor: const Color(0xFF2C2C2C),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.black26,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                items: const [
                  DropdownMenuItem(value: 'none', child: Text('1. Todos (Sin filtro adicional)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'age_range', child: Text('2. Filtrar por Rango de Edad', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'time_in_app', child: Text('3. Filtrar por Tiempo en la App', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'inactive_time', child: Text('4. Inactividad (sin pedir viajes)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (val) => setState(() => _filterType = val!),
              ),

              if (_filterType == 'age_range') ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blueAccent.withOpacity(0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🎯 Configuración de Rango de Edad:', style: TextStyle(color: Colors.blueAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 10),
                      Text('Edad Mínima: ${_minAge.toInt()} años', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      Slider(
                        value: _minAge,
                        min: 18,
                        max: 80,
                        divisions: 62,
                        activeColor: Colors.blueAccent,
                        label: _minAge.toInt().toString(),
                        onChanged: (val) => setState(() => _minAge = val),
                      ),
                      Text('Edad Máxima: ${_maxAge.toInt()} años', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      Slider(
                        value: _maxAge,
                        min: 18,
                        max: 80,
                        divisions: 62,
                        activeColor: Colors.blueAccent,
                        label: _maxAge.toInt().toString(),
                        onChanged: (val) => setState(() => _maxAge = val),
                      ),
                    ],
                  ),
                ),
              ],

              if (_filterType == 'time_in_app') ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orangeAccent.withOpacity(0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('⏳ Configuración de Antigüedad en la App:', style: TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _timeValueController,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                hintText: 'Ej. 6',
                                hintStyle: const TextStyle(color: Colors.grey),
                                filled: true,
                                fillColor: Colors.black45,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 3,
                            child: DropdownButtonFormField<String>(
                              value: _selectedTimeUnit,
                              isExpanded: true,
                              dropdownColor: const Color(0xFF2C2C2C),
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: Colors.black45,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              items: const [
                                DropdownMenuItem(value: 'Días', child: Text('Días en la app', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(value: 'Meses', child: Text('Meses en la app', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(value: 'Años', child: Text('Años en la app', maxLines: 1, overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (val) => setState(() => _selectedTimeUnit = val!),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              if (_filterType == 'inactive_time') ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.redAccent.withOpacity(0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🚗 Configuración de Inactividad:', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 10),
                      const Text('Seleccione el tiempo mínimo sin pedir servicios:', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<int>(
                        value: _daysWithoutTrips,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF2C2C2C),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.black45,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        items: const [
                          DropdownMenuItem(value: 7, child: Text('Al menos 7 días sin viajes', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 15, child: Text('Al menos 15 días sin viajes', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 30, child: Text('Al menos 1 mes sin viajes', maxLines: 1, overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 90, child: Text('Más de 3 meses sin viajes', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) => setState(() => _daysWithoutTrips = val!),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowSpacing: 10,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              onPressed: _isLoading ? null : _sendCampaign,
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
              child: _isLoading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(_scheduleType == 'now' ? 'Crear y Enviar' : 'Programar', style: const TextStyle(color: Colors.white)),
            ),
          ],
        )
      ],
    );
  }
}

class FcmConfigDialog extends StatefulWidget {
  const FcmConfigDialog({super.key});

  @override
  State<FcmConfigDialog> createState() => _FcmConfigDialogState();
}

class _FcmConfigDialogState extends State<FcmConfigDialog> {
  final _jsonController = TextEditingController();
  final _serverKeyController = TextEditingController();
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isTesting = false;
  bool _isConfigured = false;
  String _configuredEmail = '';
  String _configuredProject = '';

  @override
  void initState() {
    super.initState();
    _loadCurrentConfig();
  }

  Future<void> _loadCurrentConfig() async {
    final creds = await FcmSenderService.instance.getCredentials();
    if (mounted) {
      setState(() {
        _isLoading = false;
        if (creds != null) {
          _configuredEmail = creds['clientEmail']?.toString() ?? '';
          _configuredProject = creds['projectId']?.toString() ?? '';
          final sk = creds['serverKey']?.toString() ?? '';
          _serverKeyController.text = sk;
          _isConfigured = (_configuredEmail.isNotEmpty && (creds['privateKey'] ?? '').toString().isNotEmpty) || sk.isNotEmpty;
        }
      });
    }
  }

  Future<void> _saveJson() async {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pega el contenido del archivo JSON de Firebase')),
      );
      return;
    }

    setState(() => _isSaving = true);
    final (ok, msg) = await FcmSenderService.instance.saveCredentialsFromJson(raw);
    setState(() => _isSaving = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: ok ? Colors.green : Colors.red,
        ),
      );
      if (ok) {
        _jsonController.clear();
        _loadCurrentConfig();
      }
    }
  }

  Future<void> _saveServerKey() async {
    final sk = _serverKeyController.text.trim();
    if (sk.isEmpty) return;

    setState(() => _isSaving = true);
    final ok = await FcmSenderService.instance.saveCredentials(
      projectId: _configuredProject.isNotEmpty ? _configuredProject : 'mijanodrive-peru',
      clientEmail: _configuredEmail,
      privateKey: '',
      serverKey: sk,
    );
    setState(() => _isSaving = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'Clave de servidor guardada.' : 'Error al guardar.'),
          backgroundColor: ok ? Colors.green : Colors.red,
        ),
      );
      if (ok) _loadCurrentConfig();
    }
  }

  Future<void> _testPush() async {
    setState(() => _isTesting = true);
    final (ok, msg) = await FcmSenderService.instance.sendCampaignPush(
      title: '🔔 Notificación de Prueba Mijano Drive',
      message: '¡Prueba de notificación push exitosa con la app en segundo plano!',
      audience: 'ALL',
      targetVehicleType: 'ALL',
    );
    setState(() => _isTesting = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: ok ? Colors.green : Colors.red,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: Row(
        children: [
          const Icon(Icons.cloud_sync, color: Color(0xFFF9D408), size: 24),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Configuración FCM (Push en Segundo Plano)',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Estado actual
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _isConfigured ? Colors.green.withOpacity(0.15) : Colors.orange.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _isConfigured ? Colors.green : Colors.orange,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _isConfigured ? Icons.check_circle : Icons.warning_amber_rounded,
                      color: _isConfigured ? Colors.green : Colors.orange,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isConfigured ? 'FCM Activo y Configurado' : 'FCM No Configurado',
                            style: TextStyle(
                              color: _isConfigured ? Colors.green : Colors.orange,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          if (_isConfigured && _configuredEmail.isNotEmpty)
                            Text(
                              'Cuenta: $_configuredEmail',
                              style: const TextStyle(color: Colors.white70, fontSize: 11),
                            ),
                          if (!_isConfigured)
                            const Text(
                              'Pega tu clave de Service Account de Firebase para que las notificaciones lleguen con la app cerrada.',
                              style: TextStyle(color: Colors.white70, fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              const Text(
                '¿Cómo obtener la clave Service Account JSON de Firebase?',
                style: TextStyle(color: Color(0xFFF9D408), fontWeight: FontWeight.bold, fontSize: 12),
              ),
              const SizedBox(height: 4),
              const Text(
                '1. Abre la Consola de Firebase > Configuración del proyecto ⚙️.\n'
                '2. Ve a la pestaña "Cuentas de servicio" (Service accounts).\n'
                '3. Haz clic en "Generar nueva clave privada" y descarga el archivo .json.\n'
                '4. Abre el archivo descargado, copia todo su texto y pégalo abajo.',
                style: TextStyle(color: Colors.grey, fontSize: 11, height: 1.4),
              ),
              const SizedBox(height: 14),

              TextField(
                controller: _jsonController,
                maxLines: 5,
                style: const TextStyle(color: Colors.white, fontSize: 12, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  hintText: 'Pega aquí el contenido de tu archivo service-account.json...',
                  hintStyle: const TextStyle(color: Colors.white24, fontSize: 11),
                  filled: true,
                  fillColor: const Color(0xFF2A2A2A),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: Colors.grey[700]!),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _saveJson,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF9D408),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    icon: _isSaving
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Icon(Icons.save, size: 16),
                    label: const Text('Guardar Credenciales JSON', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ],
              ),
              const Divider(color: Colors.grey, height: 28),

              // Probar Envío
              if (_isConfigured)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF262626),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Envía una notificación de prueba ahora mismo a todos los dispositivos:',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: _isTesting ? null : _testPush,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                          foregroundColor: Colors.white,
                        ),
                        icon: _isTesting
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.send, size: 16),
                        label: const Text('Probar Envío', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar', style: TextStyle(color: Colors.grey)),
        ),
      ],
    );
  }
}
