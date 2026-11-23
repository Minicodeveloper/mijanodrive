import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' hide User;
import 'package:firebase_storage/firebase_storage.dart';
import '../models/user_model.dart';
import '../models/trip_model.dart';
import '../models/driver_model.dart';
import '../models/driver_plan_model.dart';
import '../models/plan_model.dart';
import '../models/wallet_model.dart';
import '../models/tariff_model.dart';
import '../utils/role_helper.dart';
import '../admin/utils/driver_docs.dart';
import 'auth_service.dart';
import 'document_service.dart';
import 'location_service.dart';
import 'notification_service.dart';
import '../config/app_config.dart';
import '../models/plan_tier.dart';

// ============================================================================
// CONTRATO DE DATOS: PLANES Y SOLICITUDES
// plan_requests: driverId, driverName, driverPhone, planId, planName, amount,
//                days, priority, receiptUrl, notes, status ('pending'|'approved'|'rejected'),
//                rejectReason, createdAt, reviewedBy, reviewedAt.
// driver_plans:  planId, planName, priority, startsAt, expiresAt, status ('active'|'expired'),
//                activatedBy, updatedAt. (ID del documento = driverId)
// drivers:       planPaymentStatus ('pending'|'active'|'rejected'), activePlanId, planExpiresAt
// ============================================================================

class FirestoreService {
  static final FirestoreService instance = FirestoreService._();
  FirestoreService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  // ---- Usuarios ----
  Future<void> saveUser(User user) => _db
      .collection('users')
      .doc(user.uid)
      .set(user.toMap(), SetOptions(merge: true));

  Future<User?> getUser(String uid) async {
    try {
      final doc = await _db.collection('users').doc(uid).get();
      if (!doc.exists) return null;
      return User.fromFirestore(doc);
    } catch (_) {
      return null;
    }
  }

  Future<User?> getUserByPhone(String phone) async {
    try {
      final q = await _db
          .collection('users')
          .where('phone', isEqualTo: phone)
          .limit(1)
          .get();
      if (q.docs.isEmpty) return null;
      return User.fromFirestore(q.docs.first);
    } catch (_) {
      return null;
    }
  }

  // ---- DNI Unicidad con Auto-Saneamiento ----
  Future<bool> isDniTaken(String dni) async {
    final cleanDni = dni.trim();
    if (cleanDni.isEmpty) return false;

    try {
      final indexDoc = await _db.collection('dni_index').doc(cleanDni).get();
      if (indexDoc.exists) {
        final uid = indexDoc.data()?['uid'];
        if (uid != null && uid is String && uid.isNotEmpty) {
          final currentUid = FirebaseAuth.instance.currentUser?.uid;
          if (currentUid != null && currentUid == uid) {
            return false;
          }
          // Verificar si el usuario aún existe en Firestore
          try {
            final userDoc = await _db.collection('users').doc(uid).get();
            if (!userDoc.exists) {
              // El usuario fue eliminado. Purgar índice huérfano automáticamente.
              unawaited(_db.collection('dni_index').doc(cleanDni).delete().catchError((_) {}));
              return false;
            }
          } catch (_) {
            // Si la consulta a users falla por falta de sesión o permisos, asumir tomado
          }
        }
        return true;
      }
    } catch (e) {
      debugPrint('Error en isDniTaken: $e');
    }

    return false;
  }

  /// Elimina a un usuario completamente en cascada:
  /// Colecciones users, drivers, wallets, todos sus índices (DNI, celular, correo, placa, licencia)
  /// y sus archivos en Firebase Storage.
  Future<void> deleteUserCompletely(String uid) async {
    try {
      // 1. Obtener datos del usuario antes de borrarlo
      final userDoc = await _db.collection('users').doc(uid).get();
      final userData = userDoc.data() ?? {};

      final dni = (userData['dni'] ?? '').toString().trim();
      final phone = (userData['phone'] ?? '').toString().trim();
      final email = (userData['email'] ?? '').toString().trim().toLowerCase();
      final plate = (userData['vehiclePlate'] ?? '').toString().trim().toUpperCase();
      final license = (userData['licenseNumber'] ?? '').toString().trim().toUpperCase();

      final batch = _db.batch();

      // 2. Borrar documento principal
      batch.delete(_db.collection('users').doc(uid));

      // 3. Borrar colecciones vinculadas al usuario
      batch.delete(_db.collection('drivers').doc(uid));
      batch.delete(_db.collection('wallets').doc(uid));
      batch.delete(_db.collection('driver_plans').doc(uid));
      batch.delete(_db.collection('driver_locations').doc(uid));
      batch.delete(_db.collection('intercity_vehicles').doc(uid));

      // 4. Borrar índices directos por clave
      if (dni.isNotEmpty) {
        batch.delete(_db.collection('dni_index').doc(dni));
      }
      if (email.isNotEmpty) {
        batch.delete(_db.collection('email_index').doc(email));
      }
      if (phone.isNotEmpty) {
        batch.delete(_db.collection('phone_index').doc(phone));
        if (!phone.startsWith('+')) {
          batch.delete(_db.collection('phone_index').doc('+51$phone'));
        } else if (phone.startsWith('+51')) {
          batch.delete(_db.collection('phone_index').doc(phone.substring(3)));
        }
      }
      if (plate.isNotEmpty) {
        batch.delete(_db.collection('plate_index').doc(plate));
      }
      batch.delete(_db.collection('plate_index').doc('CAR_VEHICLE_$uid'));
      if (license.isNotEmpty) {
        batch.delete(_db.collection('license_index').doc(license));
      }

      // 5. Búsqueda exhaustiva por campo 'uid' en todos los índices
      final indexCollections = [
        'dni_index',
        'phone_index',
        'email_index',
        'plate_index',
        'license_index',
      ];
      for (final col in indexCollections) {
        try {
          final query = await _db.collection(col).where('uid', isEqualTo: uid).get();
          for (final doc in query.docs) {
            batch.delete(doc.reference);
          }
        } catch (_) {}
      }

      await batch.commit();

      // 6. Eliminar archivos de almacenamiento en segundo plano
      unawaited(_deleteUserStorageFiles(uid));
    } catch (e) {
      debugPrint('Error en deleteUserCompletely: $e');
      rethrow;
    }
  }

  Future<void> _deleteUserStorageFiles(String uid) async {
    final storage = FirebaseStorage.instance;
    final filesToDelete = <String>[
      'drivers/$uid/$uid.jpg',
      'drivers/$uid/docFront.jpg',
      'drivers/$uid/docBack.jpg',
      'drivers/$uid/vehiclePhoto.jpg',
      'drivers/$uid/soatPhoto.jpg',
      'drivers/$uid/propertyCardPhoto.jpg',
      'drivers/$uid/licensedDocument.jpg',
      'passengers/$uid/dni_front.jpg',
      'passengers/$uid/dni_back.jpg',
      'profile_images/$uid.jpg',
    ];

    for (final path in filesToDelete) {
      try {
        await storage.ref().child(path).delete();
      } catch (_) {}
    }
  }

  /// Limpia registros huérfanos en todas las colecciones de índice
  /// cuyo usuario correspondiente ya no existe en 'users'.
  Future<int> cleanOrphanIndexes() async {
    int totalCleaned = 0;
    final collections = [
      'dni_index',
      'phone_index',
      'email_index',
      'plate_index',
      'license_index',
    ];

    for (final col in collections) {
      try {
        final snap = await _db.collection(col).get();
        final batch = _db.batch();
        int batchCount = 0;

        for (final doc in snap.docs) {
          final uid = doc.data()['uid'];
          if (uid == null || (uid is String && uid.isEmpty)) {
            batch.delete(doc.reference);
            batchCount++;
            totalCleaned++;
          } else if (uid is String) {
            final userDoc = await _db.collection('users').doc(uid).get();
            if (!userDoc.exists) {
              batch.delete(doc.reference);
              batchCount++;
              totalCleaned++;
            }
          }
          if (batchCount >= 400) {
            await batch.commit();
            batchCount = 0;
          }
        }
        if (batchCount > 0) {
          await batch.commit();
        }
      } catch (e) {
        debugPrint('Error limpiando índices en $col: $e');
      }
    }
    return totalCleaned;
  }

  // ---- Conductores ----
  Future<void> saveDriver(Driver driver) async {
    final batch = _db.batch();
    batch.set(_db.collection('users').doc(driver.uid), driver.toMap(), SetOptions(merge: true));
    batch.set(_db.collection('drivers').doc(driver.uid), driver.toMap(), SetOptions(merge: true));
    await batch.commit();
  }

  Future<Driver?> getDriver(String uid) async {
    try {
      final userDoc = await _db.collection('users').doc(uid).get();
      if (userDoc.exists) return Driver.fromFirestore(userDoc);
      final doc = await _db.collection('drivers').doc(uid).get();
      if (doc.exists) return Driver.fromFirestore(doc);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> setDriverAvailability(String uid, bool available) async {
    final data = {
      'isAvailable': available,
      'manualOffline': !available,
    };
    await _db.collection('users').doc(uid).set(data, SetOptions(merge: true));
    try {
      await _db.collection('drivers').doc(uid).set(data, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> updateDriverLocation(String uid, double lat, double lng) async {
    final data = {
      'currentLatitude': lat,
      'currentLongitude': lng,
      'latitude': lat,
      'longitude': lng,
      'locationUpdatedAt': FieldValue.serverTimestamp(),
    };
    await _db.collection('users').doc(uid).set(data, SetOptions(merge: true));
    try {
      await _db.collection('drivers').doc(uid).set(data, SetOptions(merge: true));
    } catch (_) {}
  }

  // ---- Viajes ----
  Future<Map<String, dynamic>> _buildDispatchData(GeoPoint origin, {String? city}) async {
    double maxDispatchRadiusKm = AppConfig.kMaxDispatchRadiusKm;
    try {
      final pricing = await getPricingSettings();
      if (pricing.maxOfferRadiusKm > 0 && pricing.maxOfferRadiusKm > maxDispatchRadiusKm) {
        maxDispatchRadiusKm = pricing.maxOfferRadiusKm;
      }
    } catch (_) {}

    final List<DispatchCandidate> candidates = [];
    final Map<String, PlanTier> candidateTiers = {};
    final Map<String, Map<String, dynamic>> driversMap = {};

    // 1. Obtener conductores ÃšNICAMENTE de 'users' donde role == 'driver'
    try {
      final usersSnapshot = await _db
          .collection('users')
          .where('role', isEqualTo: 'driver')
          .get();
      for (var doc in usersSnapshot.docs) {
        driversMap[doc.id] = doc.data();
      }
    } catch (e) {
      debugPrint('Error leyendo conductores de users: $e');
    }

    for (var entry in driversMap.entries) {
      final id = entry.key;
      final data = entry.value;

      final rawType = (data['vehicleType'] ?? '').toString().trim().toLowerCase();
      final hasAgency = (data['agencyName'] ?? '').toString().trim().isNotEmpty;
      final isIntercity = data['isIntercityCar'] == true;
      final isCar = rawType == 'carro' ||
          rawType == 'auto' ||
          rawType.contains('carro') ||
          rawType.contains('auto') ||
          hasAgency ||
          isIntercity;

      // Si es carro / auto interprovincial, EXCLUIR rotundamente del despacho de mototaxis
      if (isCar) {
        continue;
      }

      final expiresAt = (data['planExpiresAt'] as Timestamp?)?.toDate();
      final hasNotExpired = expiresAt != null
          ? expiresAt.isAfter(DateTime.now())
          : (data['isAvailable'] == true);

      final isAvailable = data['isAvailable'] == true || AppConfig.demoFallback;

      if (isAvailable && (hasNotExpired || AppConfig.demoFallback)) {
        final double? lat = (data['currentLatitude'] as num?)?.toDouble() ??
            (data['latitude'] as num?)?.toDouble();
        final double? lng = (data['currentLongitude'] as num?)?.toDouble() ??
            (data['longitude'] as num?)?.toDouble();

        double distance = 0.5;
        if (lat != null && lng != null) {
          distance = LocationService.instance.distanceKm(
            lat,
            lng,
            origin.latitude,
            origin.longitude,
          );
        }

        if (distance <= maxDispatchRadiusKm) {
          final tier = PlanTier.resolve(data);
          candidates.add(DispatchCandidate(
            id: id,
            distanceKm: distance,
            tier: tier,
          ));
          candidateTiers[id] = tier;
        }
      }
    }

    // Fallback: si no hubo candidatos con GPS o en pruebas, incluir ÃšNICAMENTE a mototaxis de users
    if (candidates.isEmpty) {
      for (var entry in driversMap.entries) {
        final id = entry.key;
        final data = entry.value;
        final rawType = (data['vehicleType'] ?? '').toString().trim().toLowerCase();
        final hasAgency = (data['agencyName'] ?? '').toString().trim().isNotEmpty;
        final isIntercity = data['isIntercityCar'] == true;
        final isCar = rawType == 'carro' ||
            rawType == 'auto' ||
            rawType.contains('carro') ||
            rawType.contains('auto') ||
            hasAgency ||
            isIntercity;

        // JamÃ¡s incluir autos
        if (isCar) continue;

        final tier = PlanTier.resolve(data);
        candidates.add(DispatchCandidate(
          id: id,
          distanceKm: 0.5,
          tier: tier,
        ));
        candidateTiers[id] = tier;
      }
    }

    final tierPlan = buildTierDispatchPlan(candidates);
    final tierQueue = tierPlan.tierQueue;
    final tierDrivers = tierPlan.tierDrivers;

    final String? firstTier = tierQueue.isNotEmpty ? tierQueue.first : null;
    final List<String> firstTierDrivers = firstTier != null ? (tierDrivers[firstTier] ?? []) : [];

    return {
      'dispatchQueue': tierQueue,
      'dispatchTierDrivers': tierDrivers,
      'dispatchIndex': 0,
      'currentDispatchPlan': firstTier,
      'currentDispatchDriverIds': firstTierDrivers,
      'currentDispatchDriverId': firstTierDrivers.isNotEmpty ? firstTierDrivers.first : null,
      'dispatchDeadline': Timestamp.fromDate(DateTime.now().add(const Duration(seconds: AppConfig.kDispatchTimeoutSeconds))),
      'rejectedDriverIds': [],
      'dispatchExhausted': tierQueue.isEmpty,
    };
  }

  Future<String> createTrip(Trip trip) async {
    final tripData = Map<String, dynamic>.from(trip.toMap());
    
    final dispatchData = await _buildDispatchData(trip.origin, city: trip.city);
    tripData.addAll(dispatchData);

    // cleanup
    tripData.remove('monthlyQueue');
    tripData.remove('currentMonthlyIndex');
    tripData.remove('currentMonthlyDriverId');
    tripData.remove('monthlyDeadline');
    tripData.remove('rejectedMonthlyDriverIds');

    final ref = await _db.collection('trips').add(tripData);
    return ref.id;
  }

  Future<DocumentReference> createTripWithDispatch(Map<String, dynamic> tripData, {required GeoPoint origin}) async {
    final dispatchData = await _buildDispatchData(origin, city: tripData['city']?.toString());
    final mutableTripData = Map<String, dynamic>.from(tripData);
    mutableTripData.addAll(dispatchData);
    return await _db.collection('trips').add(mutableTripData);
  }

  Future<void> _advanceDispatchInTx(Transaction tx, DocumentReference tripRef, Map<String, dynamic> data, int nextIndex) async {
    List<dynamic> tierQueueDyn = data['dispatchQueue'] ?? [];
    Map<String, dynamic> tierDriversMap = Map<String, dynamic>.from(data['dispatchTierDrivers'] ?? {});

    if (nextIndex < tierQueueDyn.length) {
      final nextTier = tierQueueDyn[nextIndex].toString();
      final List<dynamic> driversDyn = tierDriversMap[nextTier] ?? [];
      final List<String> nextDriverIds = driversDyn.map((e) => e.toString()).toList();

      tx.update(tripRef, {
        'dispatchIndex': nextIndex,
        'currentDispatchPlan': nextTier,
        'currentDispatchDriverIds': nextDriverIds,
        'currentDispatchDriverId': nextDriverIds.isNotEmpty ? nextDriverIds.first : null,
        'dispatchDeadline': Timestamp.fromDate(DateTime.now().add(const Duration(seconds: AppConfig.kDispatchTimeoutSeconds))),
      });
    } else {
      tx.update(tripRef, {
        'currentDispatchPlan': null,
        'currentDispatchDriverIds': [],
        'currentDispatchDriverId': null,
        'dispatchExhausted': true,
      });
    }
  }

  Future<void> advanceDispatch(String tripId, {required int expectedIndex}) async {
    final tripRef = _db.collection('trips').doc(tripId);
    
    await _db.runTransaction((tx) async {
      final doc = await tx.get(tripRef);
      if (!doc.exists) return;
      
      final data = doc.data()!;
      if (data['status'] != 'pending') return;
      
      final currentIndex = data['dispatchIndex'] ?? 0;
      if (currentIndex != expectedIndex) return;

      await _advanceDispatchInTx(tx, tripRef, data, currentIndex + 1);
    });
  }

  Future<void> rejectDispatch(String tripId, String driverUid) async {
    final tripRef = _db.collection('trips').doc(tripId);
    
    await _db.runTransaction((tx) async {
      final doc = await tx.get(tripRef);
      if (!doc.exists) return;
      
      final data = doc.data()!;
      if (data['status'] != 'pending') return;
      
      final currentDriverIds = List<String>.from(
        data['currentDispatchDriverIds'] ?? (data['currentDispatchDriverId'] != null ? [data['currentDispatchDriverId']] : []),
      );
      final currentIndex = data['dispatchIndex'] ?? 0;
      final rejected = List<String>.from(data['rejectedDriverIds'] ?? []);
      if (!rejected.contains(driverUid)) {
        rejected.add(driverUid);
      }
      
      tx.update(tripRef, {
        'rejectedDriverIds': FieldValue.arrayUnion([driverUid])
      });
      
      // Si el conductor que rechazó estaba en la fase actual
      if (currentDriverIds.contains(driverUid)) {
        // Verificar si TODOS los conductores de esta fase ya rechazaron
        final allCurrentRejected = currentDriverIds.isNotEmpty &&
            currentDriverIds.every((id) => rejected.contains(id));

        if (allCurrentRejected) {
          await _advanceDispatchInTx(tx, tripRef, data, currentIndex + 1);
        }
      }
    });
  }

  Future<void> resetDispatch(String tripId) async {
    final tripRef = _db.collection('trips').doc(tripId);
    final doc = await tripRef.get();
    if (!doc.exists) return;

    final trip = Trip.fromMap(doc.data()!, doc.id);
    final dispatchData = await _buildDispatchData(trip.origin, city: trip.city);
    await tripRef.update(dispatchData);
  }

  Future<void> updateTrip(String id, Map<String, dynamic> data) =>
      _db.collection('trips').doc(id).set(data, SetOptions(merge: true));

  Future<void> cancelTrip(String id, {required String cancelledBy, String? reason}) =>
      _db.collection('trips').doc(id).set({
        'status': 'cancelled',
        'cancelledBy': cancelledBy,
        'cancelReason': reason,
        'cancelledAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  Stream<Trip?> tripStream(String id) => _db
      .collection('trips')
      .doc(id)
      .snapshots()
      .map((doc) => doc.exists ? Trip.fromFirestore(doc) : null);

  /// Activa un viaje reservado individualmente convirtiéndolo en pending con despacho activo.
  Future<bool> activateScheduledTrip(String tripId) async {
    final docRef = _db.collection('trips').doc(tripId);
    return await _db.runTransaction((tx) async {
      final doc = await tx.get(docRef);
      if (!doc.exists) return false;
      final data = doc.data() as Map<String, dynamic>;
      if (data['status'] != 'scheduled') return false;

      final origin = data['origin'] as GeoPoint?;
      if (origin == null) return false;
      final city = data['city']?.toString();

      final dispatchData = await _buildDispatchData(origin, city: city);
      tx.update(docRef, {
        'status': 'pending',
        'activatedAt': FieldValue.serverTimestamp(),
        ...dispatchData,
      });
      return true;
    });
  }

  /// Verifica y activa viajes reservados que estén a 20 minutos o menos de su fecha y hora programada.
  Future<int> checkAndActivateScheduledTrips({String? passengerId}) async {
    try {
      Query<Map<String, dynamic>> query = _db
          .collection('trips')
          .where('status', isEqualTo: 'scheduled');

      if (passengerId != null && passengerId.isNotEmpty) {
        query = query.where('passengerId', isEqualTo: passengerId);
      }

      final snap = await query.get();
      if (snap.docs.isEmpty) return 0;

      final now = DateTime.now();
      // Se activa si faltan 20 minutos o menos para la hora programada (o si ya pasó)
      final threshold = now.add(const Duration(minutes: 20));
      int activatedCount = 0;

      for (final doc in snap.docs) {
        final data = doc.data();
        final scheduledAt = data['scheduledAt'];
        if (scheduledAt is Timestamp) {
          final scheduledDate = scheduledAt.toDate();
          if (scheduledDate.isBefore(threshold)) {
            final activated = await activateScheduledTrip(doc.id);
            if (activated) {
              activatedCount++;
              final destination = data['destinationAddress']?.toString() ?? 'tu destino';
              NotificationService.showSearchingDriverToPassenger(
                tripId: doc.id,
                destinationAddress: destination,
              ).catchError((_) {});
            }
          }
        }
      }
      return activatedCount;
    } catch (e) {
      debugPrint('[RESERVATIONS] Error al verificar activación de reservas: $e');
      return 0;
    }
  }

  /// Viajes pendientes en una ciudad (para el conductor).
  Stream<List<Trip>> pendingTrips({String? city}) {
    Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('trips')
        .where('status', isEqualTo: 'pending');

    if (city != null && city.trim().isNotEmpty) {
      query = query.where('city', isEqualTo: city.trim());
    }

    return query.snapshots().map((snapshot) {
      return snapshot.docs.map((doc) => Trip.fromFirestore(doc)).toList();
    });
  }

  Stream<List<Trip>> tripsForPassenger(String uid) => _db
      .collection('trips')
      .where('passengerId', isEqualTo: uid)
      .snapshots()
      .map((q) => q.docs.map((d) => Trip.fromFirestore(d)).toList());

  /// Viajes completados por un conductor (para la pantalla de historial).
  Stream<List<Trip>> completedTripsForDriver(String driverId) => _db
      .collection('trips')
      .where('driverId', isEqualTo: driverId)
      .where('status', isEqualTo: 'completed')
      .snapshots()
      .map((q) => q.docs.map((d) => Trip.fromFirestore(d)).toList());

  // ---- Billetera ----
  Future<Wallet> getOrCreateWallet(String uid) async {
    try {
      final doc = await _db.collection('wallets').doc(uid).get();
      if (doc.exists) return Wallet.fromFirestore(doc);
    } catch (_) {}
    final w = Wallet(uid: uid, balance: 0, lastUpdated: DateTime.now());
    try {
      await _db.collection('wallets').doc(uid).set(w.toMap());
    } catch (_) {}
    return w;
  }

  Stream<Wallet?> walletStream(String uid) => _db
      .collection('wallets')
      .doc(uid)
      .snapshots()
      .map((doc) => doc.exists ? Wallet.fromFirestore(doc) : null);

  Stream<List<Map<String, dynamic>>> transactions(String uid) => _db
      .collection('transactions')
      .where('walletId', isEqualTo: uid)
      .snapshots()
      .map((q) => q.docs.map((d) => d.data()).toList());

  // ---- Ciudades / tarifas ----
  Future<Map<String, dynamic>?> getCityTariff(String city) async {
    try {
      final q = await _db
          .collection('cities')
          .where('name', isEqualTo: city)
          .limit(1)
          .get();
      if (q.docs.isEmpty) return null;
      return q.docs.first.data();
    } catch (_) {
      return null;
    }
  }

  // =====================================================
  //  ADMIN (panel web) â€” consume la MISMA colecciÃ³n
  // =====================================================

  
  Stream<List<Trip>> allActiveTrips() => _db
      .collection('trips')
      .where('status', whereIn: ['pending', 'accepted', 'arrived', 'active'])
      .snapshots()
      .map((q) => q.docs.map((d) => Trip.fromFirestore(d)).toList());

  /// Todos los viajes registrados para auditoría, estadísticas y comentarios.
  Stream<List<Trip>> allTrips() => _db
      .collection('trips')
      .snapshots()
      .map((q) => q.docs.map((d) => Trip.fromFirestore(d)).toList());

  Stream<List<Driver>>? _allDriversStream;

  Driver? _mergeDriverData(Map<String, dynamic> uData, Map<String, dynamic> dData, String uid) {
    final role = RoleHelper.normalizeRole(uData['role']);
    if (role != 'driver') return null;

    final merged = <String, dynamic>{
        ...uData,
        'currentLatitude': dData['currentLatitude'],
        'currentLongitude': dData['currentLongitude'],
        'locationUpdatedAt': dData['locationUpdatedAt'],
        'isAvailable': dData['isAvailable'] ?? uData['isAvailable'] ?? false,
    };
    
    try {
      return Driver.fromMap(merged, uid);
    } catch (e) {
      return null;
    }
  }

  
  Stream<List<Driver>> allDrivers() {
    if (_allDriversStream != null) return _allDriversStream!;

    late StreamController<List<Driver>> controller;
    StreamSubscription? usersSub;
    StreamSubscription? driversSub;

    List<Map<String, dynamic>> usersData = [];
    List<Map<String, dynamic>> driversData = [];

    void emit() {
      final driversMap = {for (final d in driversData) d['uid'] ?? d['id']: d};
      final result = <Driver>[];

      for (final u in usersData) {
        final uid = u['uid'] ?? u['id'];
        if (uid == null) continue;
        final dData = driversMap[uid] ?? {};
        final driver = _mergeDriverData(u, dData, uid);
        if (driver != null) {
          result.add(driver);
          try {
            unawaited(
              AuthService.instance.syncCarDriverToPublicIndex(
                User.fromMap({'uid': uid, ...u}),
              ),
            );
          } catch (_) {}
        }
      }
      controller.add(result);
    }

    controller = StreamController<List<Driver>>.broadcast(
      onListen: () {
        usersSub = _db.collection('users').snapshots().listen((snap) {
          usersData = snap.docs.map((d) => {'uid': d.id, 'id': d.id, ...d.data()}).toList();
          emit();
        });
        driversSub = _db.collection('drivers').snapshots().listen((snap) {
          driversData = snap.docs.map((d) => {'uid': d.id, 'id': d.id, ...d.data()}).toList();
          emit();
        });
      },
      onCancel: () {
        usersSub?.cancel();
        driversSub?.cancel();
        _allDriversStream = null;
      }
    );

    _allDriversStream = controller.stream;
    return _allDriversStream!;
  }

  /// Conductores pendientes de aprobaciÃ³n optimizados para la consola web.
  Stream<List<Driver>> pendingDrivers() => 
      allDrivers().map((drivers) => drivers.where((d) => d.status == 'pending').toList());

  /// Actualiza la cuenta en `users` (login / estado de la cuenta) y, si existe,
  /// en `drivers` (listado del panel), para que ambas colecciones no se
  /// desincronicen. Sirve tambiÃ©n para pasajeros: ahÃ­ `drivers/{uid}` no existe.
  Future<void> _updateAccountDocs(String uid, Map<String, dynamic> data) async {
    await _db.collection('users').doc(uid).set(data, SetOptions(merge: true));
    final driverRef = _db.collection('drivers').doc(uid);
    final snap = await driverRef.get();
    if (snap.exists) await driverRef.update(data);
  }

  Future<void> approveDriver(String uid, bool approved) async {
    if (approved) {
      final doc = await _db.collection('users').doc(uid).get();
      if (doc.exists) {
         final d = Driver.fromMap(doc.data()!, uid);
         if (!DriverDocs.allApproved(d)) {
            throw Exception('No se puede aprobar. Faltan documentos requeridos.');
         }
      }
    }
    return _updateAccountDocs(uid, {
        'isApproved': approved,
        'status': approved ? 'approved' : 'rejected',
      });
  }

  Future<void> updateDriverStatus(
    String uid, {
    bool? isApproved,
    bool? isBlocked,
    bool? isRejected,
  }) {
    final Map<String, dynamic> data = {};
    if (isApproved != null) {
      data['isApproved'] = isApproved;
      data['status'] = isApproved ? 'approved' : 'pending';
    }
    if (isBlocked != null) data['isBlocked'] = isBlocked;
    if (isRejected != null) {
      data['isRejected'] = isRejected;
      if (isRejected) data['status'] = 'rejected';
    }
    return _updateAccountDocs(uid, data);
  }

  Future<void> updateDriverDocumentStatus(String uid, String campoEstado, String nuevoEstado) async {
    final userRef = _db.collection('users').doc(uid);
    final doc = await userRef.get();
    if (!doc.exists) return;
    
    final data = doc.data()!;
    var docs = data['documents'];
    
    Map<String, dynamic> parsedDocs = {};
    if (docs is List) {
       for (var item in docs) {
         if (item is Map) {
            final id = item['id'];
            if (id == 'dni') {
              parsedDocs['docFront'] = item['url'];
              parsedDocs['docFrontStatus'] = item['status'];
            } else if (id == 'license') {
              parsedDocs['licensedDocument'] = item['url'];
              parsedDocs['licensedDocumentStatus'] = item['status'];
            } else if (id == 'soat') {
              parsedDocs['soatPhoto'] = item['url'];
              parsedDocs['soatPhotoStatus'] = item['status'];
            } else {
              parsedDocs[id.toString()] = item['url'];
              parsedDocs['${id}Status'] = item['status'];
            }
         }
       }
    } else if (docs is Map) {
       parsedDocs = Map<String, dynamic>.from(docs);
    }

    parsedDocs[campoEstado] = nuevoEstado;
    await _updateAccountDocs(uid, {'documents': parsedDocs});
  }

  // =====================================================
  //  PERMISOS: cuentas del panel, conductores y pasajeros
  // =====================================================

  
  static const List<String> staffRoles = ['admin', 'superAdmin', 'operator', 'support', 'control'];

  
  Stream<List<Map<String, dynamic>>> staffAccounts() => _db
      .collection('users')
      .where('role', whereIn: staffRoles)
      .snapshots()
      .map((q) => q.docs.map((d) => {'uid': d.id, ...d.data()}).toList());

  
  Stream<Map<String, dynamic>?> userDoc(String uid) => _db
      .collection('users')
      .doc(uid)
      .snapshots()
      .map((d) => d.exists ? {'uid': d.id, ...?d.data()} : null);

  
  Stream<Driver?> driverStream(String uid) {
    late StreamController<Driver?> controller;
    StreamSubscription? userSub;
    StreamSubscription? driverSub;

    Map<String, dynamic>? uData;
    Map<String, dynamic>? dData;

    void emit() {
      if (uData == null) {
        controller.add(null);
        return;
      }
      final driver = _mergeDriverData(uData!, dData ?? {}, uid);
      controller.add(driver);
    }

    controller = StreamController<Driver?>.broadcast(
      onListen: () {
        userSub = _db.collection('users').doc(uid).snapshots().listen((snap) {
          if (snap.exists) {
            uData = {'uid': snap.id, 'id': snap.id, ...?snap.data()};
          } else {
            uData = null;
          }
          emit();
        });
        driverSub = _db.collection('drivers').doc(uid).snapshots().listen((snap) {
          if (snap.exists) {
            dData = snap.data();
          } else {
            dData = null;
          }
          emit();
        });
      },
      onCancel: () {
        userSub?.cancel();
        driverSub?.cancel();
      }
    );

    return controller.stream;
  }

  /// Perfil de una cuenta del panel reciÃ©n creada en Firebase Auth.
  Future<void> saveStaffProfile({
    required String uid,
    required String name,
    required String email,
    required String role,
    String? createdBy,
  }) =>
      _db.collection('users').doc(uid).set({
        'uid': uid,
        'name': name,
        'email': email,
        'role': role,
        'status': 'approved',
        'isBlocked': false,
        'createdAt': FieldValue.serverTimestamp(),
        if (createdBy != null) 'createdBy': createdBy,
      });

  Future<void> setStaffRole(String uid, String role) =>
      _db.collection('users').doc(uid).set({'role': role}, SetOptions(merge: true));

  /// Bloquea / desbloquea cualquier cuenta (staff, conductor o pasajero).
  Future<void> setAccountBlocked(String uid, bool blocked) =>
      _updateAccountDocs(uid, {'isBlocked': blocked});

  /// Actualiza el estado del DNI del pasajero (ej. 'aprobado', 'rechazado', 'pendiente')
  Future<void> updatePassengerDniStatus(String uid, String status) async {
    final updates = {
      'dniStatus': status,
      'documents.dniStatus': status,
      'dniVerifiedAt': (status == 'aprobado' || status == 'verificado')
          ? FieldValue.serverTimestamp()
          : null,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    await _updateAccountDocs(uid, updates);
  }

  /// Notificar al conductor
  Future<void> notifyDriver(String driverId, String title, String body) async {
    await _db.collection('notifications').add({
      'userId': driverId,
      'title': title,
      'body': body,
      'createdAt': FieldValue.serverTimestamp(),
      'isRead': false,
    });
  }

  /// Leer notificaciones del usuario actual
  Stream<List<Map<String, dynamic>>> userNotifications(String uid) {
    return _db
        .collection('notifications')
        .where('userId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());
  }

  /// Marcar notificaciÃ³n como leÃ­da
  Future<void> markNotificationRead(String notifId) => _db
      .collection('notifications')
      .doc(notifId)
      .set({'isRead': true}, SetOptions(merge: true));

  /// AÃ±adir transacciÃ³n manual y actualizar billetera
  Future<void> addManualTransaction(
    String walletId,
    double amount,
    String reason,
  ) async {
    await _db.collection('transactions').add({
      'walletId': walletId,
      'amount': amount,
      'type': reason,
      'createdAt': FieldValue.serverTimestamp(),
    });
    // Actualizar balance
    await _db.collection('wallets').doc(walletId).set({
      'balance': FieldValue.increment(amount),
      'lastUpdated': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  
  Stream<List<Map<String, dynamic>>> allReports() => _db
      .collection('reports')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());

  Stream<List<Map<String, dynamic>>> chatMessagesForTrip(String tripId) => _db
      .collection('trips')
      .doc(tripId)
      .collection('messages')
      .orderBy('createdAt', descending: false)
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());

  Future<void> sendSupportMessage(String tripId, String text) async {
    await _db.collection('trips').doc(tripId).collection('messages').add({
      'senderId': 'support',
      'senderName': 'Soporte Admin',
      'text': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> sendTripMessage({
    required String tripId,
    required String senderId,
    required String senderName,
    required String text,
  }) async {
    final now = FieldValue.serverTimestamp();
    await _db.collection('trips').doc(tripId).collection('messages').add({
      'senderId': senderId,
      'senderName': senderName,
      'text': text,
      'createdAt': now,
      'timestamp': now,
    });
  }

  // =====================================================
  //  SOPORTE CENTRALIZADO (`support_chats`)
  // =====================================================

  /// EnvÃ­o de mensaje de soporte para el Administrador hacia cualquier usuario
  Future<void> sendAdminSupportMessage({
    required String userId,
    required String userName,
    required String text,
  }) async {
    final chatRef = _db.collection('support_chats').doc(userId);

    await chatRef.collection('messages').add({
      'senderId': 'admin',
      'senderName': 'Soporte Admin',
      'text': text,
      'isAdmin': true,
      'timestamp': FieldValue.serverTimestamp(),
    });

    await chatRef.set({
      'lastMessage': text,
      'updatedAt': FieldValue.serverTimestamp(),
      'unreadByAdmin': false,
    }, SetOptions(merge: true));
  }

  /// EnvÃ­o de mensaje de soporte desde la app del Conductor
  Future<void> sendDriverSupportMessage({
    required String driverUid,
    required String driverName,
    required String text,
  }) async {
    final chatRef = _db.collection('support_chats').doc(driverUid);

    await chatRef.collection('messages').add({
      'text': text,
      'senderId': driverUid,
      'senderName': driverName.isNotEmpty ? driverName : 'Conductor',
      'senderRole': 'driver',
      'isAdmin': false, 
      'timestamp': FieldValue.serverTimestamp(),
    });

    await chatRef.set({
      'userId': driverUid,
      'driverId': driverUid,
      'name': driverName.isNotEmpty ? driverName : 'Conductor',
      'role': 'driver',
      'lastMessage': text,
      'updatedAt': FieldValue.serverTimestamp(),
      'unreadByAdmin': true, 
    }, SetOptions(merge: true));
  }

  /// EnvÃ­o de mensaje de soporte para el Pasajero
  Future<void> sendPassengerSupportMessage({
    required String passengerUid,
    required String passengerName,
    required String text,
  }) async {
    final chatRef = _db.collection('support_chats').doc(passengerUid);

    await chatRef.collection('messages').add({
      'text': text,
      'senderId': passengerUid,
      'senderName': passengerName.isNotEmpty ? passengerName : 'Pasajero',
      'senderRole': 'passenger',
      'isAdmin': false,
      'timestamp': FieldValue.serverTimestamp(),
    });

    await chatRef.set({
      'userId': passengerUid,
      'driverId': passengerUid,
      'name': passengerName.isNotEmpty ? passengerName : 'Pasajero',
      'role': 'passenger',
      'lastMessage': text,
      'updatedAt': FieldValue.serverTimestamp(),
      'unreadByAdmin': true,
    }, SetOptions(merge: true));
  }

  Stream<List<Map<String, dynamic>>> allSupportChats() => _db
      .collection('support_chats')
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());

  Future<void> markSupportChatRead(String userId) => _db
      .collection('support_chats')
      .doc(userId)
      .set({'unreadByAdmin': false}, SetOptions(merge: true));

  Stream<List<Map<String, dynamic>>> supportMessagesForUser(String userId) => _db
      .collection('support_chats')
      .doc(userId)
      .collection('messages')
      .orderBy('timestamp', descending: false)
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());
  // =====================================================

  Future<void> resolveReport(String id) => _db
      .collection('reports')
      .doc(id)
      .set({'status': 'resolved'}, SetOptions(merge: true));

  /// Todos los usuarios
  Stream<List<Map<String, dynamic>>> allUsers() => _db
      .collection('users')
      .snapshots()
      .map((q) => q.docs.map((d) => {'uid': d.id, ...d.data()}).toList());

  Future<void> updateUserStatus(String uid, {bool? isReported}) {
    final Map<String, dynamic> data = {};
    if (isReported != null) data['isReported'] = isReported;
    return _db.collection('users').doc(uid).set(data, SetOptions(merge: true));
  }

  /// Todas las reservas
  Stream<List<Map<String, dynamic>>> allReservations() => _db
      .collection('reservations')
      .orderBy('scheduledAt', descending: false)
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());

  /// Lee `settings/pricing`; si no existe lo crea con los valores por defecto.
  Future<({PricingSettings settings, bool created})> ensurePricingSettings() {
    final ref = _db.collection('settings').doc('pricing');
    return _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (snap.exists) {
        return (settings: PricingSettings.fromMap(snap.data()), created: false);
      }
      final defaults = PricingSettings.fromMap(null);
      tx.set(ref, {
        ...defaults.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      return (settings: defaults, created: true);
    });
  }

  /// Transmite en tiempo real la configuraciÃ³n de tarifas (`settings/pricing`).
  Stream<PricingSettings> pricingStream() => streamPricingSettings();

  Stream<PricingSettings> streamPricingSettings() => _db
      .collection('settings')
      .doc('pricing')
      .snapshots()
      .map((snap) => PricingSettings.fromMap(snap.data()));

  /// Obtiene la configuraciÃ³n actual de tarifas (`settings/pricing`).
  Future<PricingSettings> getPricingSettings() async {
    try {
      final snap = await _db.collection('settings').doc('pricing').get();
      return PricingSettings.fromMap(snap.data());
    } catch (_) {
      return PricingSettings.fromMap(null);
    }
  }

  Future<void> savePricingSettings(PricingSettings settings) =>
      _db.collection('settings').doc('pricing').set({
        ...settings.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  /// Alertas S.O.S. abiertas.
  Stream<List<Map<String, dynamic>>> openAlerts() => _db
      .collection('alerts')
      .where('status', isEqualTo: 'open')
      .snapshots()
      .map((q) => q.docs.map((d) => {'id': d.id, ...d.data()}).toList());

  /// Alertas S.O.S. resueltas (historial).
  Stream<List<Map<String, dynamic>>> resolvedAlerts() => _db
      .collection('alerts')
      .where('status', isEqualTo: 'resolved')
      .snapshots()
      .map((q) => q.docs
      .map((d) => {'id': d.id, ...d.data()})
      .toList());

  Future<void> resolveAlert(String id, {String? notes, String? resolvedBy}) => _db
      .collection('alerts')
      .doc(id)
      .set({
        'status': 'resolved',
        if (notes != null) 'resolutionNotes': notes,
        if (resolvedBy != null) 'resolvedBy': resolvedBy,
        'resolvedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  Future<void> createSosAlert({
    required String driverId,
    required double latitude,
    required double longitude,
    required String city,
    String? phone,
    String? name,
    String? plate,
    String? emergencyPhone,
    String reportedBy = 'driver', 
  }) =>
      _db.collection('alerts').add({
        'type': 'sos',
        'driverId': driverId,
        'latitude': latitude,
        'longitude': longitude,
        'city': city,
        'phone': phone,
        'name': name,
        'plate': plate,
        'emergencyPhone': emergencyPhone,
        'reportedBy': reportedBy,
        'status': 'open',
        'createdAt': FieldValue.serverTimestamp(),
      });

  // =====================================================================
  // PUBLICIDAD (ADS) Y MÃ‰TRICAS DE SEGUIMIENTO
  // =====================================================================
  Stream<List<Map<String, dynamic>>> streamAds() {
    return _db.collection('ads').orderBy('createdAt', descending: true).snapshots().map(
          (snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList(),
        );
  }

  Future<void> createAd(Map<String, dynamic> data) async {
    data['createdAt'] = FieldValue.serverTimestamp();
    await _db.collection('ads').add(data);
  }

  Future<void> updateAd(String id, Map<String, dynamic> data) async {
    await _db.collection('ads').doc(id).update(data);
  }

  Future<void> toggleAd(String id, bool isActive) async {
    await _db.collection('ads').doc(id).update({'isActive': isActive});
  }

  Future<void> deleteAd(String id) async {
    await _db.collection('ads').doc(id).delete();
  }

  // MÃ©todos aÃ±adidos para registrar Vistas y Clics en tiempo real
  Future<void> trackAdView(String adId) async {
    try {
      await _db.collection('ads').doc(adId).update({
        'viewsCount': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  Future<void> trackAdClick(String adId) async {
    try {
      await _db.collection('ads').doc(adId).update({
        'clicksCount': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  // =====================================================================
  // PLANES
  // =====================================================================
  Stream<List<Map<String, dynamic>>> streamPlans() {
    return _db.collection('plans').orderBy('priority', descending: false).snapshots().map(
          (snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList(),
        );
  }

  Future<void> updatePlan(PlanModel plan, String updatedBy) async {
    final data = plan.toMap();
    data['updatedAt'] = FieldValue.serverTimestamp();
    data['updatedBy'] = updatedBy;
    await _db.collection('plans').doc(plan.id).set(data, SetOptions(merge: true));
  }

  Future<void> togglePlanActive(String planId, bool isActive, String updatedBy) async {
    await _db.collection('plans').doc(planId).set({
      'isActive': isActive,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': updatedBy,
    }, SetOptions(merge: true));
  }

  Future<void> seedDefaultPlans() async {
    final batch = _db.batch();
    
    // Plan Diario
    final dRef = _db.collection('plans').doc('plan_diario');
    batch.set(dRef, {
      'name': 'Diario',
      'price': 2.50,
      'durationDays': 1,
      'priority': 1,
      'tier': 'diario',
      'benefits': ['Carreras ilimitadas', 'Visibilidad normal', 'Soporte estÃ¡ndar'],
      'isActive': true,
    }, SetOptions(merge: true));

    // Plan Semanal
    final sRef = _db.collection('plans').doc('plan_semanal');
    batch.set(sRef, {
      'name': 'Semanal',
      'price': 15.00,
      'durationDays': 7,
      'priority': 2,
      'tier': 'semanal',
      'benefits': ['Ahorras S/2.50', 'Carreras ilimitadas', 'Mayor visibilidad', 'Soporte prioritario'],
      'isActive': true,
    }, SetOptions(merge: true));

    // Plan Mensual
    final mRef = _db.collection('plans').doc('plan_mensual');
    batch.set(mRef, {
      'name': 'Mensual',
      'price': 50.00,
      'durationDays': 30,
      'priority': 3,
      'tier': 'mensual',
      'benefits': ['Ahorras S/25.00', 'Mejor plan valor/precio', 'Visibilidad TOP', 'Prioridad en la asignaciÃ³n de viajes'],
      'isActive': true,
    }, SetOptions(merge: true));

    await batch.commit();
  }

  // =====================================================================
  // SOLICITUDES DE PLANES (REQUESTS)
  // =====================================================================
  Stream<List<Map<String, dynamic>>> streamPendingPlanRequests() {
    return _db
        .collection('plan_requests')
        .where('status', isEqualTo: 'pending')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList());
  }

  Stream<List<Map<String, dynamic>>> streamAllPlanRequests() {
    return _db
        .collection('plan_requests')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList());
  }

  Stream<List<DriverPlanModel>> streamDriverPlans() {
    return _db.collection('driver_plans').snapshots().map(
          (snap) => snap.docs.map((doc) => DriverPlanModel.fromFirestore(doc)).toList(),
        );
  }

  Future<void> createPlanRequest(Map<String, dynamic> data) async {
    final driverId = data['driverId'];
    if (driverId != null) {
      final userDoc = await _db.collection('users').doc(driverId).get();
      if (userDoc.exists) {
        final userData = userDoc.data()!;
        data['driverName'] = userData['name'] ?? userData['fullName'] ?? 'Sin nombre';
        data['driverPhone'] = userData['phone'] ?? '';
      }
    }
    
    // Asegurar compatibilidad de duraciÃ³n si el plan usa horas o dÃ­as
    if (!data.containsKey('durationValue')) {
      data['durationValue'] = data['days'] ?? 1;
      data['durationUnit'] = 'days';
    }

    data['createdAt'] = FieldValue.serverTimestamp();
    data['status'] = 'pending';
    await _db.collection('plan_requests').add(data);
  }

  Future<void> approvePlanRequest(Map<String, dynamic> request, String adminName) async {
    final reqId = request['id'];
    final realAdminName = AuthService.instance.currentUser?.name ?? (adminName.isNotEmpty ? adminName : 'Admin');

    await _db.runTransaction((transaction) async {
      final reqRef = _db.collection('plan_requests').doc(reqId);
      final driverId = request['driverId']?.toString() ?? '';
      final planId = request['planId']?.toString() ?? '';
      final planName = request['planName']?.toString() ?? '';

      // =====================================================================
      // 1. TODAS LAS LECTURAS (READS) PRIMERO
      // =====================================================================
      final reqDoc = await transaction.get(reqRef);
      if (!reqDoc.exists) throw Exception('La solicitud no existe.');
      if (reqDoc.data()?['status'] != 'pending') throw Exception('La solicitud ya fue revisada.');

      DocumentSnapshot? planDoc;
      if (planId.isNotEmpty) {
        final planRef = _db.collection('plans').doc(planId);
        planDoc = await transaction.get(planRef);
      }

      final driverPlanRef = _db.collection('driver_plans').doc(driverId);
      final driverPlanDoc = await transaction.get(driverPlanRef);

      // =====================================================================
      // 2. CÃLCULOS LÃ“GICOS Y DE FECHAS
      // =====================================================================
      int priority = (request['priority'] as num?)?.toInt() ?? 1;
      Map<String, dynamic> planMergeData = {};
      if (planDoc != null && planDoc.exists && planDoc.data() != null) {
        planMergeData = planDoc.data() as Map<String, dynamic>;
        priority = (planMergeData['priority'] as num?)?.toInt() ?? priority;
      }

      // Extraer la cantidad y la unidad (horas o dÃ­as)
      final int durationValue = (request['durationValue'] as num?)?.toInt() 
          ?? (request['days'] as num?)?.toInt() 
          ?? 1;
      final String durationUnit = request['durationUnit']?.toString() ?? 'days';

      final planTierKey = PlanTier.resolve({
        ...planMergeData,
        'planName': planName,
        'durationValue': durationValue,
        'durationUnit': durationUnit,
      }).key;

      DateTime startsAt = DateTime.now();
      DateTime expiresAt = DateTime.now();

      // Calcular fecha de expiraciÃ³n segÃºn la unidad
      if (durationUnit == 'hours') {
        expiresAt = startsAt.add(Duration(hours: durationValue));
      } else {
        expiresAt = startsAt.add(Duration(days: durationValue));
      }

      // Si el conductor ya cuenta con un plan activo que no ha vencido, acumulamos el tiempo
      if (driverPlanDoc.exists && driverPlanDoc.data() != null) {
        final currentData = driverPlanDoc.data()!;
        final currentExpires = (currentData['expiresAt'] as Timestamp?)?.toDate();
        if (currentExpires != null && currentExpires.isAfter(DateTime.now())) {
          startsAt = (currentData['startsAt'] as Timestamp?)?.toDate() ?? startsAt;
          if (durationUnit == 'hours') {
            expiresAt = currentExpires.add(Duration(hours: durationValue));
          } else {
            expiresAt = currentExpires.add(Duration(days: durationValue));
          }
        }
      }

      // =====================================================================
      // 3. TODAS LAS ESCRITURAS (WRITES) DESPUÃ‰S
      // =====================================================================
      // Marcar el request como aprobado
      transaction.update(reqRef, {
        'status': 'approved',
        'reviewedBy': realAdminName,
        'reviewedAt': FieldValue.serverTimestamp(),
      });

      // Actualizar el plan del conductor
      transaction.set(driverPlanRef, {
        'planId': planId,
        'planName': planName,
        'priority': priority,
        'tier': planTierKey,
        'startsAt': startsAt,
        'expiresAt': expiresAt,
        'status': 'active',
        'activatedBy': realAdminName,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // Actualizar el estado general en el perfil del conductor (tanto users como drivers)
      if (driverId.isNotEmpty) {
        final planUpdateData = {
          'planPaymentStatus': 'active',
          'activePlanId': planId,
          'planName': planName,
          'planPriority': priority,
          'planTier': planTierKey,
          'planExpiresAt': expiresAt,
          'pendingPlanId': FieldValue.delete(),
          'pendingPlanName': FieldValue.delete(),
        };
        transaction.set(_db.collection('users').doc(driverId), planUpdateData, SetOptions(merge: true));
        transaction.set(_db.collection('drivers').doc(driverId), planUpdateData, SetOptions(merge: true));
      }
    });
  }

  Future<void> rejectPlanRequest(Map<String, dynamic> request, String reason, String adminName) async {
    final reqId = request['id'];
    final realAdminName = AuthService.instance.currentUser?.name ?? (adminName.isNotEmpty ? adminName : 'Admin');

    await _db.runTransaction((transaction) async {
      final reqRef = _db.collection('plan_requests').doc(reqId);
      final reqDoc = await transaction.get(reqRef);
      if (!reqDoc.exists) throw Exception('La solicitud no existe.');
      if (reqDoc.data()?['status'] != 'pending') throw Exception('La solicitud ya fue revisada.');

      final driverId = request['driverId']?.toString() ?? '';
      DocumentSnapshot<Map<String, dynamic>>? driverDoc;
      if (driverId.isNotEmpty) {
        driverDoc = await transaction.get(_db.collection('drivers').doc(driverId));
      }

      // 1. Marcar request como rechazado
      transaction.update(reqRef, {
        'status': 'rejected',
        'rejectReason': reason,
        'reviewedBy': realAdminName,
        'reviewedAt': FieldValue.serverTimestamp(),
      });

      // 2. Merge en drivers/{driverId}
      if (driverId.isNotEmpty) {
        final driverRef = _db.collection('drivers').doc(driverId);
        final driverData = driverDoc?.data();
        final expiresAt = (driverData?['planExpiresAt'] as Timestamp?)?.toDate();
        final stillActive = driverData?['planPaymentStatus'] == 'active' &&
            expiresAt != null &&
            expiresAt.isAfter(DateTime.now());

        transaction.set(driverRef, {
          if (!stillActive) 'planPaymentStatus': 'rejected',
          'pendingPlanId': FieldValue.delete(),
          'pendingPlanName': FieldValue.delete(),
        }, SetOptions(merge: true));
      }

      // 3. Notificar al conductor
      final notifRef = _db.collection('notifications').doc();
      transaction.set(notifRef, {
        'userId': driverId,
        'title': 'Solicitud de plan rechazada',
        'body': 'Tu pago para el plan ${request['planName']} fue rechazado. Motivo: $reason',
        'createdAt': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    });
  }

  Future<void> notifyPlanRequestIssue(Map<String, dynamic> request, String message, String adminName) async {
    final reqId = request['id'];
    final driverId = request['driverId']?.toString() ?? '';
    final planName = request['planName']?.toString() ?? '';
    final realAdminName = AuthService.instance.currentUser?.name ?? (adminName.isNotEmpty ? adminName : 'Admin');

    final batch = _db.batch();

    // 1. NotificaciÃ³n al conductor
    final notifRef = _db.collection('notifications').doc();
    batch.set(notifRef, {
      'userId': driverId,
      'title': 'Revisa tu comprobante de pago',
      'body': 'No pudimos reconocer tu comprobante del plan $planName.$message Vuelve a subirlo.',
      'createdAt': FieldValue.serverTimestamp(),
      'isRead': false,
    });

    // 2. Actualizar solicitud en plan_requests
    final reqRef = _db.collection('plan_requests').doc(reqId);
    batch.update(reqRef, {
      'lastWarning': message,
      'lastWarningAt': FieldValue.serverTimestamp(),
      'lastWarningBy': realAdminName,
    });

    await batch.commit();
  }

  // =====================================================================
  // CONFIGURACIÃ“N Y QR DE PAGO
  // =====================================================================
  Stream<Map<String, dynamic>?> streamPaymentQr() {
    return _db
        .collection('settings')
        .doc('payment_qr')
        .snapshots()
        .map((snap) => snap.exists ? snap.data() : null);
  }

  Future<void> savePaymentQr({
  required String url,
  required String storagePath,
  String? oldStoragePath,
  String? adminName,
}) async {
  final realAdminName = AuthService.instance.currentUser?.name ?? adminName ?? 'SuperAdmin';
  final docRef = _db.collection('settings').doc('payment_qr');
  
  try {
    await docRef.set({
      'url': url,
      'storagePath': storagePath,
      'label': 'Plin',
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': realAdminName,
    }, SetOptions(merge: false)); 
  } catch (e) {
    await DocumentService.instance.deleteStorageFile(storagePath);
    rethrow;
  }

  if (oldStoragePath != null && oldStoragePath.isNotEmpty && oldStoragePath != storagePath) {
    await DocumentService.instance.deleteStorageFile(oldStoragePath);
  }
}

  Future<void> restoreDefaultPaymentQr({String? oldStoragePath}) async {
    await _db.collection('settings').doc('payment_qr').delete();

    if (oldStoragePath != null && oldStoragePath.isNotEmpty) {
      await DocumentService.instance.deleteStorageFile(oldStoragePath);
    }
  }
  Stream<QuerySnapshot<Map<String, dynamic>>> streamPushCampaigns() {
    return _db
        .collection('push_campaigns')
        .orderBy('createdAt', descending: true)
        .limit(1)
        .snapshots();
  }
}