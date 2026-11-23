import 'package:flutter/material.dart';
import '../../models/trip_model.dart';
import '../../services/firestore_service.dart';
import '../../theme.dart';
import 'shared_admin_widgets.dart';

/// Módulo de Comentarios y Calificaciones del Panel Administrativo.
///
/// Dispone de 2 secciones principales:
/// 1. Pasajeros: Calificaciones y comentarios hechos por pasajeros hacia conductores.
/// 2. Conductores: Calificaciones y comentarios hechos por conductores hacia pasajeros.
///
/// Solo se consideran calificaciones con estrellas > 0 o comentarios con texto.
class CommentsModule extends StatefulWidget {
  const CommentsModule({super.key});

  @override
  State<CommentsModule> createState() => _CommentsModuleState();
}

class _CommentsModuleState extends State<CommentsModule> {
  final FirestoreService _fs = FirestoreService.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  // 0 = Pasajeros (calificaron a conductores)
  // 1 = Conductores (calificaron a pasajeros)
  int _mainTab = 0;

  // Filtro de estrellas: 0 = Todas, 5 = 5★, 4 = 4★, 3 = 3★, 2 = 2★, 1 = 1★, -1 = Solo con texto
  int _starFilter = 0;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- FORMATTERS
  String _two(int n) => n.toString().padLeft(2, '0');

  String _fmt(DateTime d) {
    final l = d.toLocal();
    return '${_two(l.day)}/${_two(l.month)}/${l.year} ${_two(l.hour)}:${_two(l.minute)}';
  }

  String _ago(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'hace instantes';
    if (diff.inMinutes < 60) return 'hace ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'hace ${diff.inHours} h';
    return 'hace ${diff.inDays} d';
  }

  Widget _buildStarDisplay(double rating, {double size = 18}) {
    final clamped = rating.clamp(0, 5).toDouble();
    final fullStars = clamped.floor();
    final hasHalf = (clamped - fullStars) >= 0.4;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < 5; i++)
          Icon(
            i < fullStars
                ? Icons.star_rounded
                : (i == fullStars && hasHalf
                    ? Icons.star_half_rounded
                    : Icons.star_outline_rounded),
            size: size,
            color: const Color(0xFFFFB800),
          ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFFFB800).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            clamped.toStringAsFixed(1),
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13,
              color: Color(0xFF996500),
            ),
          ),
        ),
      ],
    );
  }

  void _showTripDetailModal(
    BuildContext context,
    Trip trip,
    Map<String, Map<String, dynamic>> userCache,
  ) {
    final passName = trip.passengerName ??
        userCache[trip.passengerId]?['name'] ??
        'Pasajero desconocido';
    final passPhone = trip.passengerPhone ??
        userCache[trip.passengerId]?['phone'] ??
        'Sin teléfono';
    final driverName = trip.driverName ??
        userCache[trip.driverId ?? '']?['name'] ??
        'Conductor no asignado';
    final driverPlate = trip.driverPlate ??
        userCache[trip.driverId ?? '']?['vehiclePlate'] ??
        'Sin placa';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.receipt_long_rounded, color: MijanoTheme.ink),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Detalle del Viaje · #${trip.id.substring(0, trip.id.length > 8 ? 8 : trip.id.length)}',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Ruta
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.circle, size: 12, color: Colors.green),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Origen: ${trip.originAddress ?? "Ubicación inicial"}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.location_on, size: 14, color: Colors.red),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Destino: ${trip.destinationAddress ?? "Ubicación final"}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Participantes
                LayoutBuilder(
                  builder: (ctx, constraints) {
                    final isSmallDialog = constraints.maxWidth < 360;
                    final passCard = Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'PASAJERO',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.black45,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(passName, style: const TextStyle(fontWeight: FontWeight.bold)),
                          Text(passPhone, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                        ],
                      ),
                    );

                    final driverCard = Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'CONDUCTOR',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.black45,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(driverName, style: const TextStyle(fontWeight: FontWeight.bold)),
                          Text('Placa: $driverPlate', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                        ],
                      ),
                    );

                    if (isSmallDialog) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          passCard,
                          const SizedBox(height: 8),
                          driverCard,
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(child: passCard),
                        const SizedBox(width: 10),
                        Expanded(child: driverCard),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),

                // Calificación del Pasajero al Conductor
                if (trip.rating != null && trip.rating! > 0) ...[
                  const Text(
                    'Calificación emitida por el Pasajero:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  _buildStarDisplay(trip.rating!),
                  if (trip.feedback != null && trip.feedback!.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '"${trip.feedback}"',
                      style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.black87),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],

                // Calificación del Conductor al Pasajero
                if (trip.passengerRating != null && trip.passengerRating! > 0) ...[
                  const Text(
                    'Calificación emitida por el Conductor:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  _buildStarDisplay(trip.passengerRating!),
                  if (trip.passengerFeedback != null && trip.passengerFeedback!.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '"${trip.passengerFeedback}"',
                      style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.black87),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],

                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Tarifa: S/. ${trip.fareAmount.toStringAsFixed(2)}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    Text('Fecha: ${_fmt(trip.completedAt ?? trip.createdAt)}',
                        style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 750;

        return SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 14 : 28),
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _fs.allUsers(),
            builder: (context, usersSnap) {
              final usersList = usersSnap.data ?? [];
              final Map<String, Map<String, dynamic>> userCache = {
                for (final u in usersList) (u['uid'] ?? '').toString(): u,
              };

              return StreamBuilder<List<Trip>>(
                stream: _fs.allTrips(),
                builder: (context, tripsSnap) {
                  if (tripsSnap.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: CircularProgressIndicator(),
                      ),
                    );
                  }

                  final allTrips = tripsSnap.data ?? [];

                  // 1. Filtrar viajes calificados por Pasajero hacia Conductor (rating > 0 o feedback)
                  final passengerReviews = allTrips.where((t) {
                    final hasStars = t.rating != null && t.rating! > 0;
                    final hasText = t.feedback != null && t.feedback!.trim().isNotEmpty;
                    return hasStars || hasText;
                  }).toList();

                  // 2. Filtrar viajes calificados por Conductor hacia Pasajero (passengerRating > 0 o passengerFeedback)
                  final driverReviews = allTrips.where((t) {
                    final hasStars = t.passengerRating != null && t.passengerRating! > 0;
                    final hasText = t.passengerFeedback != null && t.passengerFeedback!.trim().isNotEmpty;
                    return hasStars || hasText;
                  }).toList();

                  // Estadísticas generales
                  final totalPassengerCount = passengerReviews.length;
                  final totalDriverCount = driverReviews.length;
                  final totalAll = totalPassengerCount + totalDriverCount;

                  double avgPassengerRating = 0;
                  if (passengerReviews.isNotEmpty) {
                    final sum = passengerReviews.fold<double>(
                      0,
                      (acc, t) => acc + (t.rating ?? 0),
                    );
                    final ratedCount = passengerReviews.where((t) => (t.rating ?? 0) > 0).length;
                    avgPassengerRating = ratedCount > 0 ? sum / ratedCount : 0.0;
                  }

                  double avgDriverRating = 0;
                  if (driverReviews.isNotEmpty) {
                    final sum = driverReviews.fold<double>(
                      0,
                      (acc, t) => acc + (t.passengerRating ?? 0),
                    );
                    final ratedCount = driverReviews.where((t) => (t.passengerRating ?? 0) > 0).length;
                    avgDriverRating = ratedCount > 0 ? sum / ratedCount : 0.0;
                  }

                  double globalAvg = 0;
                  final totalValidRated = (passengerReviews.where((t) => (t.rating ?? 0) > 0).length) +
                      (driverReviews.where((t) => (t.passengerRating ?? 0) > 0).length);
                  if (totalValidRated > 0) {
                    final totalSum = (avgPassengerRating * passengerReviews.where((t) => (t.rating ?? 0) > 0).length) +
                        (avgDriverRating * driverReviews.where((t) => (t.passengerRating ?? 0) > 0).length);
                    globalAvg = totalSum / totalValidRated;
                  }

                  // Selección según pestaña activa
                  final currentList = _mainTab == 0 ? passengerReviews : driverReviews;

                  // Aplicar búsqueda y filtro de estrellas
                  final filteredList = currentList.where((trip) {
                    final stars = _mainTab == 0 ? (trip.rating ?? 0) : (trip.passengerRating ?? 0);
                    final comment = (_mainTab == 0 ? trip.feedback : trip.passengerFeedback) ?? '';

                    // Filtro de estrellas
                    if (_starFilter > 0) {
                      if (stars.round() != _starFilter) return false;
                    } else if (_starFilter == -1) {
                      // Solo con comentario de texto
                      if (comment.trim().isEmpty) return false;
                    }

                    // Búsqueda por texto
                    if (_searchQuery.isNotEmpty) {
                      final q = _searchQuery.toLowerCase();
                      final passName = (trip.passengerName ??
                              userCache[trip.passengerId]?['name'] ??
                              '')
                          .toString()
                          .toLowerCase();
                      final passPhone = (trip.passengerPhone ??
                              userCache[trip.passengerId]?['phone'] ??
                              '')
                          .toString()
                          .toLowerCase();
                      final dName = (trip.driverName ??
                              userCache[trip.driverId ?? '']?['name'] ??
                              '')
                          .toString()
                          .toLowerCase();
                      final dPlate = (trip.driverPlate ??
                              userCache[trip.driverId ?? '']?['vehiclePlate'] ??
                              '')
                          .toString()
                          .toLowerCase();
                      final commentLower = comment.toLowerCase();
                      final tripIdLower = trip.id.toLowerCase();

                      final matches = passName.contains(q) ||
                          passPhone.contains(q) ||
                          dName.contains(q) ||
                          dPlate.contains(q) ||
                          commentLower.contains(q) ||
                          tripIdLower.contains(q);
                      if (!matches) return false;
                    }

                    return true;
                  }).toList();

                  // Ordenar por fecha más reciente
                  filteredList.sort((a, b) {
                    final dateA = a.completedAt ?? a.createdAt;
                    final dateB = b.completedAt ?? b.createdAt;
                    return dateB.compareTo(dateA);
                  });

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      const AdminHeader(
                        'Comentarios y Calificaciones',
                        'Monitoreo, filtrado y auditoría de calificaciones y reseñas entre pasajeros y conductores.',
                      ),

                      // Tarjetas de Estadísticas
                      AdminStatsGrid(
                        items: [
                          AdminStat(
                            'Total Calificaciones',
                            '$totalAll',
                            Icons.rate_review,
                            MijanoTheme.ink,
                          ),
                          AdminStat(
                            'Satisfacción Global',
                            globalAvg > 0 ? '${globalAvg.toStringAsFixed(1)} ★' : 'N/A',
                            Icons.star_rounded,
                            const Color(0xFFFFB800),
                          ),
                          AdminStat(
                            'A Conductores (Pasajeros)',
                            '$totalPassengerCount ${avgPassengerRating > 0 ? "(${avgPassengerRating.toStringAsFixed(1)} ★)" : ""}',
                            Icons.two_wheeler,
                            Colors.blue.shade700,
                          ),
                          AdminStat(
                            'A Pasajeros (Conductores)',
                            '$totalDriverCount ${avgDriverRating > 0 ? "(${avgDriverRating.toStringAsFixed(1)} ★)" : ""}',
                            Icons.people_alt,
                            Colors.green.shade700,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

                      // ==========================================
                      // SELECTOR DE SECCIONES PRINCIPALES (TABS)
                      // ==========================================
                      adminCard(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (compact)
                              Column(
                                children: [
                                  _buildMainTabButton(
                                    tabIndex: 0,
                                    title: 'Pasajeros a Conductores',
                                    subtitle: 'Calificaciones hechas por pasajeros',
                                    icon: Icons.person_pin_rounded,
                                    count: totalPassengerCount,
                                    badgeColor: Colors.blue.shade100,
                                    badgeTextColor: Colors.blue.shade900,
                                  ),
                                  const SizedBox(height: 10),
                                  _buildMainTabButton(
                                    tabIndex: 1,
                                    title: 'Conductores a Pasajeros',
                                    subtitle: 'Calificaciones hechas por conductores',
                                    icon: Icons.two_wheeler_rounded,
                                    count: totalDriverCount,
                                    badgeColor: Colors.green.shade100,
                                    badgeTextColor: Colors.green.shade900,
                                  ),
                                ],
                              )
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMainTabButton(
                                      tabIndex: 0,
                                      title: 'Pasajeros a Conductores',
                                      subtitle: 'Calificaciones hechas por pasajeros',
                                      icon: Icons.person_pin_rounded,
                                      count: totalPassengerCount,
                                      badgeColor: Colors.blue.shade100,
                                      badgeTextColor: Colors.blue.shade900,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _buildMainTabButton(
                                      tabIndex: 1,
                                      title: 'Conductores a Pasajeros',
                                      subtitle: 'Calificaciones hechas por conductores',
                                      icon: Icons.two_wheeler_rounded,
                                      count: totalDriverCount,
                                      badgeColor: Colors.green.shade100,
                                      badgeTextColor: Colors.green.shade900,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ==========================================
                      // BARRA DE FILTROS SECUNDARIOS & BÚSQUEDA
                      // ==========================================
                      adminCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Buscador
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _searchCtrl,
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.search),
                                      hintText: _mainTab == 0
                                          ? 'Buscar por pasajero, conductor calificado, placa, comentario...'
                                          : 'Buscar por conductor, pasajero calificado, teléfono, comentario...',
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Colors.black12),
                                      ),
                                      isDense: true,
                                      suffixIcon: _searchCtrl.text.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.clear, size: 18),
                                              onPressed: () {
                                                _searchCtrl.clear();
                                                setState(() => _searchQuery = '');
                                              },
                                            )
                                          : null,
                                    ),
                                    onChanged: (val) {
                                      setState(() => _searchQuery = val.trim());
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Chips de estrellas
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text(
                                  'Filtrar por:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black54,
                                  ),
                                ),
                                _buildStarFilterChip('Todas', 0),
                                _buildStarFilterChip('5 ★', 5),
                                _buildStarFilterChip('4 ★', 4),
                                _buildStarFilterChip('3 ★', 3),
                                _buildStarFilterChip('2 ★', 2),
                                _buildStarFilterChip('1 ★', 1),
                                _buildStarFilterChip('Solo con texto', -1, icon: Icons.comment_rounded),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Título de la sección activa
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(
                            _mainTab == 0 ? Icons.people_outline : Icons.two_wheeler,
                            color: MijanoTheme.ink,
                            size: compact ? 18 : 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _mainTab == 0
                                  ? 'Calificaciones de Pasajeros a Conductores'
                                  : 'Calificaciones de Conductores a Pasajeros',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: compact ? 14 : 16,
                                color: MijanoTheme.ink,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: MijanoTheme.ink.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              compact
                                  ? '${filteredList.length}'
                                  : '${filteredList.length} resultado${filteredList.length == 1 ? "" : "s"}',
                              style: const TextStyle(
                                color: MijanoTheme.ink,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // ==========================================
                      // LISTA DE CALIFICACIONES / RESEÑAS
                      // ==========================================
                      if (filteredList.isEmpty)
                        adminCard(
                          padding: const EdgeInsets.all(40),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.rate_review_outlined,
                                  size: 48,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _searchQuery.isNotEmpty || _starFilter != 0
                                      ? 'No se encontraron calificaciones con los filtros seleccionados.'
                                      : (_mainTab == 0
                                          ? 'Aún no hay calificaciones de pasajeros a conductores.'
                                          : 'Aún no hay calificaciones de conductores a pasajeros.'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filteredList.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 12),
                          itemBuilder: (context, idx) {
                            final trip = filteredList[idx];
                            return _buildReviewCard(trip, userCache, compact);
                          },
                        ),
                    ],
                  );
                },
              );
            },
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------- WIDGETS
  Widget _buildMainTabButton({
    required int tabIndex,
    required String title,
    required String subtitle,
    required IconData icon,
    required int count,
    required Color badgeColor,
    required Color badgeTextColor,
  }) {
    final isSelected = _mainTab == tabIndex;
    return InkWell(
      onTap: () {
        setState(() {
          _mainTab = tabIndex;
        });
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isSelected ? MijanoTheme.ink : Colors.grey.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? MijanoTheme.ink : Colors.black12,
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? MijanoTheme.sol
                    : Colors.grey.shade200,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                color: isSelected ? MijanoTheme.ink : Colors.black54,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                            color: isSelected ? Colors.white : MijanoTheme.ink,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: isSelected ? MijanoTheme.sol : badgeColor,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: isSelected ? MijanoTheme.ink : badgeTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: isSelected ? Colors.white70 : Colors.black54,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStarFilterChip(String label, int value, {IconData? icon}) {
    final isSelected = _starFilter == value;
    return FilterChip(
      avatar: icon != null
          ? Icon(icon, size: 14, color: isSelected ? MijanoTheme.ink : Colors.black54)
          : null,
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => setState(() => _starFilter = value),
      selectedColor: MijanoTheme.sol,
      checkmarkColor: MijanoTheme.ink,
      backgroundColor: Colors.white,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
        color: isSelected ? MijanoTheme.ink : Colors.black87,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: isSelected ? MijanoTheme.ink : Colors.black12),
      ),
    );
  }

  Widget _buildReviewCard(
    Trip trip,
    Map<String, Map<String, dynamic>> userCache,
    bool compact,
  ) {
    // Resolver datos del pasajero
    final passName = (trip.passengerName?.trim().isNotEmpty ?? false)
        ? trip.passengerName!
        : (userCache[trip.passengerId]?['name'] ?? 'Pasajero');
    final passPhone = (trip.passengerPhone?.trim().isNotEmpty ?? false)
        ? trip.passengerPhone!
        : (userCache[trip.passengerId]?['phone'] ?? 'Sin teléfono');

    // Resolver datos del conductor
    final driverName = (trip.driverName?.trim().isNotEmpty ?? false)
        ? trip.driverName!
        : (userCache[trip.driverId ?? '']?['name'] ?? 'Conductor');
    final driverPlate = (trip.driverPlate?.trim().isNotEmpty ?? false)
        ? trip.driverPlate!
        : (userCache[trip.driverId ?? '']?['vehiclePlate'] ?? 'Sin placa');
    final driverVehicle = [
      if (trip.driverVehicleBrand != null && trip.driverVehicleBrand!.isNotEmpty)
        trip.driverVehicleBrand,
      if (trip.driverVehicleModel != null && trip.driverVehicleModel!.isNotEmpty)
        trip.driverVehicleModel,
    ].join(' ');

    // Datos según la pestaña activa
    final bool isPassengerTab = _mainTab == 0;
    final double rating = isPassengerTab ? (trip.rating ?? 0) : (trip.passengerRating ?? 0);
    final String comment = (isPassengerTab ? trip.feedback : trip.passengerFeedback) ?? '';
    final date = trip.completedAt ?? trip.createdAt;

    // Quién califica y quién es calificado
    final raterTitle = isPassengerTab ? 'Pasajero (Calificador)' : 'Conductor (Calificador)';
    final raterName = isPassengerTab ? passName : driverName;
    final raterDetail = isPassengerTab ? 'Tel: $passPhone' : 'Placa: $driverPlate';
    final raterColor = isPassengerTab ? Colors.blue.shade700 : Colors.green.shade700;

    final ratedTitle = isPassengerTab ? 'Conductor calificado' : 'Pasajero calificado';
    final ratedName = isPassengerTab ? driverName : passName;
    final ratedDetail = isPassengerTab
        ? 'Placa: $driverPlate${driverVehicle.isNotEmpty ? " · $driverVehicle" : ""}'
        : 'Tel: $passPhone';
    final ratedColor = isPassengerTab ? Colors.green.shade700 : Colors.blue.shade700;

    return adminCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // FILA SUPERIOR: Participantes y Calificación
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildStarDisplay(rating, size: compact ? 18 : 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _ago(date),
                        style: const TextStyle(fontSize: 12, color: Colors.black45),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildParticipantBadge(
                  title: raterTitle,
                  name: raterName,
                  detail: raterDetail,
                  tagColor: raterColor,
                  isRater: true,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const SizedBox(width: 20),
                    Icon(Icons.arrow_downward_rounded, size: 16, color: Colors.grey.shade400),
                    const SizedBox(width: 8),
                    Text('Calificó a:', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                  ],
                ),
                const SizedBox(height: 8),
                _buildParticipantBadge(
                  title: ratedTitle,
                  name: ratedName,
                  detail: ratedDetail,
                  tagColor: ratedColor,
                  isRater: false,
                ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Calificador
                Expanded(
                  child: _buildParticipantBadge(
                    title: raterTitle,
                    name: raterName,
                    detail: raterDetail,
                    tagColor: raterColor,
                    isRater: true,
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Icons.arrow_forward_rounded, color: Colors.grey.shade400, size: 20),
                const SizedBox(width: 12),
                // Calificado
                Expanded(
                  child: _buildParticipantBadge(
                    title: ratedTitle,
                    name: ratedName,
                    detail: ratedDetail,
                    tagColor: ratedColor,
                    isRater: false,
                  ),
                ),
                const SizedBox(width: 20),
                // Estrellas y Fecha
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _buildStarDisplay(rating, size: 20),
                    const SizedBox(height: 4),
                    Text(
                      '${_fmt(date)} (${_ago(date)})',
                      style: const TextStyle(fontSize: 11, color: Colors.black45),
                    ),
                  ],
                ),
              ],
            ),

          const SizedBox(height: 16),

          // COMENTARIO / FEEDBACK
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: comment.trim().isNotEmpty
                  ? const Color(0xFFFFFBEA)
                  : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: comment.trim().isNotEmpty
                    ? const Color(0xFFFFD54F)
                    : Colors.black12,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.format_quote_rounded,
                  color: comment.trim().isNotEmpty
                      ? const Color(0xFFF9A825)
                      : Colors.grey.shade400,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    comment.trim().isNotEmpty
                        ? comment.trim()
                        : 'Sin reseña escrita (únicamente puntuación por estrellas).',
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: comment.trim().isNotEmpty ? FontStyle.normal : FontStyle.italic,
                      color: comment.trim().isNotEmpty ? Colors.black87 : Colors.black45,
                      fontWeight: comment.trim().isNotEmpty ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // FILA INFERIOR: Origen, Destino, Tarifa y Acción
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Colors.black12)),
            ),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.route_outlined, size: 16, color: Colors.black54),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${trip.originAddress ?? "Origen"}  ➔  ${trip.destinationAddress ?? "Destino"}',
                              style: const TextStyle(fontSize: 12, color: Colors.black87),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.green.shade50,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'S/. ${trip.fareAmount.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.green.shade800,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => _showTripDetailModal(context, trip, userCache),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.black26),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(Icons.visibility_outlined, size: 14, color: MijanoTheme.ink),
                                  SizedBox(width: 4),
                                  Text(
                                    'Ver viaje',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: MijanoTheme.ink),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            const Icon(Icons.route_outlined, size: 16, color: Colors.black54),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${trip.originAddress ?? "Origen"}  ➔  ${trip.destinationAddress ?? "Destino"}',
                                style: const TextStyle(fontSize: 12, color: Colors.black87),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'S/. ${trip.fareAmount.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.green.shade800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _showTripDetailModal(context, trip, userCache),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.black26),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Icon(Icons.visibility_outlined, size: 14, color: MijanoTheme.ink),
                              SizedBox(width: 4),
                              Text(
                                'Ver viaje',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: MijanoTheme.ink),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildParticipantBadge({
    required String title,
    required String name,
    required String detail,
    required Color tagColor,
    required bool isRater,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isRater ? Colors.grey.shade50 : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black12),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: tagColor.withValues(alpha: 0.15),
            child: Text(
              name.isNotEmpty ? name.substring(0, 1).toUpperCase() : '?',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                color: tagColor,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: tagColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: tagColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  name,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: MijanoTheme.ink,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  detail,
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
