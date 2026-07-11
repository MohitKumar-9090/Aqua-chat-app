import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/logger.dart';
import '../models/status_model.dart';

class StatusService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  Stream<List<StatusModel>>? _statusesStreamCache;

  // Get active statuses (not expired)
  Stream<List<StatusModel>> getStatuses() {
    if (_statusesStreamCache != null) {
      AppLogger.debug("[StatusService] getStatuses() returning cached stream");
      return _statusesStreamCache!;
    }

    AppLogger.debug(
      "[StatusService] getStatuses() requested at path: /statuses",
    );
    final stream = _db
        .collection('statuses')
        .where('expiresAt', isGreaterThan: Timestamp.now())
        .orderBy('expiresAt', descending: true)
        .snapshots()
        .map((snapshot) {
          AppLogger.debug(
            "[StatusService] getStatuses() RECEIVED ${snapshot.docs.length} active statuses",
          );
          return snapshot.docs
              .map((doc) => StatusModel.fromMap(doc.data(), doc.id))
              .toList();
        })
        .handleError((error) {
          AppLogger.error("[StatusService] getStatuses() ERROR: $error");
        })
        .asBroadcastStream();

    _statusesStreamCache = stream;
    return stream;
  }

  // Upload status
  Future<void> uploadStatus(StatusModel status) async {
    AppLogger.debug(
      "[StatusService] uploadStatus() for user: ${status.userId}",
    );
    try {
      await _db.collection('statuses').add(status.toMap());
      AppLogger.debug("[StatusService] uploadStatus() SUCCESS");
    } catch (e) {
      AppLogger.error("[StatusService] uploadStatus() ERROR: $e");
      rethrow;
    }
  }

  // Mark status as seen
  Future<void> markAsSeen(String statusId, String uid) async {
    try {
      await _db.collection('statuses').doc(statusId).update({
        'seenBy': FieldValue.arrayUnion([uid]),
      });
    } catch (e) {
      AppLogger.error("[StatusService] markAsSeen() ERROR: $e");
    }
  }

  // Delete status
  Future<void> deleteStatus(String statusId) async {
    try {
      await _db.collection('statuses').doc(statusId).delete();
    } catch (e) {
      AppLogger.error("[StatusService] deleteStatus() ERROR: $e");
    }
  }
}
