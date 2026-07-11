import 'package:cloud_firestore/cloud_firestore.dart';
import 'logger.dart';

class SchemaVerifier {
  static final FirebaseFirestore _db = FirebaseFirestore.instance;

  static Future<void> runFullAudit() async {
    AppLogger.debug("=== STARTING FULL PRODUCTION SCHEMA AUDIT ===");

    await _auditCollection('users');
    await _auditCollection('chats');
    await _auditCollection('statuses');
    await _auditCollection('connectionRequests');
    await _auditCollection('calls');

    AppLogger.debug("=== PRODUCTION SCHEMA AUDIT COMPLETE ===");
  }

  static Future<void> _auditCollection(String name) async {
    try {
      final snapshot = await _db.collection(name).limit(5).get();
      AppLogger.debug(
        "AUDIT [$name]: Found ${snapshot.docs.length} sample docs",
      );

      for (var doc in snapshot.docs) {
        AppLogger.debug("AUDIT [$name] Doc ID: ${doc.id}");
        AppLogger.debug("AUDIT [$name] Fields: ${doc.data().keys.toList()}");

        if (name == 'chats') {
          AppLogger.debug(
            "AUDIT [chats] participants: ${doc.data()['participants']}",
          );
          AppLogger.debug(
            "AUDIT [chats] participantIds: ${doc.data()['participantIds']}",
          );
        }
        if (name == 'users') {
          AppLogger.debug(
            "AUDIT [users] friendIds: ${doc.data()['friendIds']}",
          );
          AppLogger.debug(
            "AUDIT [users] connections: ${doc.data()['connections']}",
          );
          AppLogger.debug("AUDIT [users] isOnline: ${doc.data()['isOnline']}");
          AppLogger.debug("AUDIT [users] lastSeen: ${doc.data()['lastSeen']}");
        }
        if (name == 'calls') {
          AppLogger.debug("AUDIT [calls] status: ${doc.data()['status']}");
          AppLogger.debug(
            "AUDIT [calls] offer: ${doc.data()['offer'] != null ? 'present' : 'missing'}",
          );
        }
      }
    } catch (e) {
      AppLogger.error("AUDIT [$name] FAILED: $e");
    }
  }
}
