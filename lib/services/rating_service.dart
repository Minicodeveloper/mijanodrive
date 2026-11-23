import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb;

/// Resumen de calificaciones recibidas por un usuario.
class RatingSummary {
  final double average; // 0 si no tiene calificaciones
  final int count;
  const RatingSummary(this.average, this.count);
  bool get hasRatings => count > 0;
}

/// Calificaciones mutuas conductor ⇄ pasajero.
///
/// Cada calificación se guarda en `user_ratings/{usuarioCalificado}/received/{tripId}`
/// (una por viaje). Solo se guardan calificaciones de 1 a 5 estrellas; las de 0
/// nunca se registran, por eso no afectan el promedio.
class RatingService {
  RatingService._();
  static final RatingService instance = RatingService._();

  final _db = FirebaseFirestore.instance;
  final Map<String, RatingSummary> _cache = {};

  CollectionReference<Map<String, dynamic>> _received(String userId) =>
      _db.collection('user_ratings').doc(userId).collection('received');

  /// Registra la calificación del viaje para la contraparte.
  /// [raterRole]: 'passenger' (califica al conductor) o 'driver' (califica al pasajero).
  Future<void> submitRating({
    required String tripId,
    required String raterRole,
    required double stars,
    String comment = '',
  }) async {
    if (stars <= 0 || tripId.isEmpty) return; // 0 no se toma en cuenta
    try {
      final trip = await _db.collection('trips').doc(tripId).get();
      final data = trip.data();
      if (data == null) return;
      final targetId = (raterRole == 'passenger' ? data['driverId'] : data['passengerId'])?.toString() ?? '';
      if (targetId.isEmpty) return;

      await _received(targetId).doc(tripId).set({
        'stars': stars.clamp(1, 5).toDouble(),
        'comment': comment,
        'raterId': fb.FirebaseAuth.instance.currentUser?.uid ?? '',
        'raterRole': raterRole,
        'tripId': tripId,
        'createdAt': FieldValue.serverTimestamp(),
      });
      _cache.remove(targetId);
    } catch (e) {
      debugPrint('[RatingService] Error guardando calificación: $e');
    }
  }

  /// Promedio de las calificaciones (> 0) recibidas por el usuario.
  Future<RatingSummary> getSummary(String userId, {bool refresh = false}) async {
    if (userId.isEmpty) return const RatingSummary(0, 0);
    if (!refresh && _cache.containsKey(userId)) return _cache[userId]!;
    try {
      final snap = await _received(userId)
          .where('stars', isGreaterThan: 0)
          .aggregate(count(), average('stars'))
          .get();
      final c = snap.count ?? 0;
      final avg = c > 0 ? (snap.getAverage('stars') ?? 0) : 0.0;
      final summary = RatingSummary(avg, c);
      _cache[userId] = summary;
      return summary;
    } catch (e) {
      debugPrint('[RatingService] Error obteniendo promedio: $e');
      return const RatingSummary(0, 0);
    }
  }
}

/// Fila de estrellas con el promedio del usuario, p. ej. ★★★★☆ 4.3 (12)
class UserRatingStars extends StatelessWidget {
  final String? userId;
  final double size;

  const UserRatingStars({super.key, required this.userId, this.size = 15});

  @override
  Widget build(BuildContext context) {
    final id = userId ?? '';
    if (id.isEmpty) return const SizedBox.shrink();

    return FutureBuilder<RatingSummary>(
      future: RatingService.instance.getSummary(id),
      builder: (context, snap) {
        if (!snap.hasData) return SizedBox(height: size + 2);
        final s = snap.data!;
        if (!s.hasRatings) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_border_rounded, size: size, color: Colors.grey),
              const SizedBox(width: 4),
              Text('Sin calificaciones', style: TextStyle(fontSize: size - 3, color: Colors.grey[600])),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...List.generate(5, (i) {
              final IconData icon = s.average >= i + 1
                  ? Icons.star_rounded
                  : (s.average > i + 0.25 ? Icons.star_half_rounded : Icons.star_border_rounded);
              return Icon(icon, size: size, color: const Color(0xFFF5B301));
            }),
            const SizedBox(width: 5),
            Text(
              '${s.average.toStringAsFixed(1)} (${s.count})',
              style: TextStyle(fontSize: size - 2, fontWeight: FontWeight.w700, color: Colors.black87),
            ),
          ],
        );
      },
    );
  }
}
