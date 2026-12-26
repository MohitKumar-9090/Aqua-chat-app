import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/logger.dart';

class ConnectionService {
  final FirebaseFirestore _db;
  final Map<String, bool> _connectionCache = {};
  final Map<String, DateTime> _connectionCacheTime = {};

  ConnectionService({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  static String connectionIdFor(String uidA, String uidB) {
    final ids = [uidA, uidB]..sort();
    return '${ids[0]}_${ids[1]}';
  }

  /// Single source of truth validation method.
  Future<bool> isConnected(String uidA, String uidB) async {
    if (uidA.isEmpty || uidB.isEmpty || uidA == uidB) {
      AppLogger.debug(
        "[ConnectionService] isConnected check aborted: empty or identical UIDs",
      );
      return false;
    }

    final connectionId = connectionIdFor(uidA, uidB);
    final cached = _connectionCache[connectionId];
    final cacheTime = _connectionCacheTime[connectionId];
    if (cached == true && cacheTime != null && DateTime.now().difference(cacheTime).inSeconds < 120) {
      return true;
    }

    // 1. Primary Check: connections collection
    try {
      final connectionDoc = await _db.collection('connections').doc(connectionId).get();
      if (connectionDoc.exists) {
        final data = connectionDoc.data() ?? {};
        final status = data['status']?.toString();
        final isConnectedResult = (status == 'connected');
        
        AppLogger.debug(
          "[ConnectionService] isConnected check for $uidA and $uidB (connections doc): "
          "$isConnectedResult (status: $status)",
        );
        if (isConnectedResult) {
          _connectionCache[connectionId] = true;
          _connectionCacheTime[connectionId] = DateTime.now();
          return true;
        }
      }
    } catch (e) {
      AppLogger.error("[ConnectionService] Error reading connections doc: $e");
    }

    // 2. Fallback Check: users collection (for legacy/backward compatibility or recovering from stale connection doc)
    try {
      final userDocs = await Future.wait([
        _db.collection('users').doc(uidA).get(),
        _db.collection('users').doc(uidB).get(),
      ]);
      
      final firstData = userDocs[0].data() ?? {};
      final secondData = userDocs[1].data() ?? {};

      final firstConnections = List<String>.from(
        firstData['connections'] ??
            firstData['friendIds'] ??
            firstData['contacts'] ??
            firstData['connectedUsers'] ??
            const [],
      );
      final secondConnections = List<String>.from(
        secondData['connections'] ??
            secondData['friendIds'] ??
            secondData['contacts'] ??
            secondData['connectedUsers'] ??
            const [],
      );

      // Union check: if either has the other, consider connected to guard against rules/sync lag
      final isConnectedFallback =
          firstConnections.contains(uidB) || secondConnections.contains(uidA);
      
      AppLogger.debug(
        "[ConnectionService] isConnected check for $uidA and $uidB (users fallback): $isConnectedFallback "
        "(uidA contains uidB: ${firstConnections.contains(uidB)}, uidB contains uidA: ${secondConnections.contains(uidA)})",
      );
      if (isConnectedFallback) {
        _connectionCache[connectionId] = true;
        _connectionCacheTime[connectionId] = DateTime.now();
        return true;
      }
    } catch (e) {
      AppLogger.error("[ConnectionService] Fallback check failed: $e");
    }

    // 3. Fallback Check: connectionRequests collection (check for accepted requests)
    try {
      final reqDocs = await Future.wait([
        _db.collection('connectionRequests').doc('${uidA}_${uidB}').get(),
        _db.collection('connectionRequests').doc('${uidB}_${uidA}').get(),
      ]);
      final req1 = reqDocs[0];
      final req2 = reqDocs[1];
      if ((req1.exists && req1.data()?['status'] == 'accepted') ||
          (req2.exists && req2.data()?['status'] == 'accepted')) {
        AppLogger.debug(
          "[ConnectionService] isConnected check for $uidA and $uidB (requests fallback): true",
        );
        _connectionCache[connectionId] = true;
        _connectionCacheTime[connectionId] = DateTime.now();
        return true;
      }
    } catch (e) {
      AppLogger.error("[ConnectionService] Connection requests fallback check failed: $e");
    }

    _connectionCache[connectionId] = false;
    _connectionCacheTime[connectionId] = DateTime.now();
    return false;
  }

  /// Remove connection conforming to security rules.
  Future<void> removeConnection(String uidA, String uidB) async {
    final connectionId = connectionIdFor(uidA, uidB);
    _connectionCache.remove(connectionId);
    _connectionCacheTime.remove(connectionId);
    final batch = _db.batch();

    // 1. Mark connections document as disconnected
    batch.set(_db.collection('connections').doc(connectionId), {
      'participants': [uidA, uidB],
      'participantIds': [uidA, uidB],
      'status': 'disconnected',
      'updatedAt': FieldValue.serverTimestamp(),
      'disconnectedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    // 2. Update initiator's document (self) - allowed to modify connections and friendIds
    batch.set(_db.collection('users').doc(uidA), {
      'connections': FieldValue.arrayRemove([uidB]),
      'friendIds': FieldValue.arrayRemove([uidB]),
    }, SetOptions(merge: true));

    // 3. Update peer's document (foreign) - ONLY allowed to modify connections
    batch.set(_db.collection('users').doc(uidB), {
      'connections': FieldValue.arrayRemove([uidA]),
    }, SetOptions(merge: true));

    await batch.commit();
    AppLogger.debug(
      "[ConnectionService] removeConnection between $uidA and $uidB succeeded",
    );
  }
}
