import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';
import '../utils/logger.dart';
import '../models/user_model.dart';
import '../models/connection_request_model.dart';
import 'connection_service.dart';

class FirestoreService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final Map<String, Stream<AppUser?>> _userStreamCache = {};
  Stream<List<AppUser>>? _discoverUsersStreamCache;

  // Create or update user data
  Future<void> saveUserData(AppUser user) async {
    AppLogger.debug(
      "[FirestoreService] saveUserData() requested for UID: ${user.uid} at path: /users/${user.uid}",
    );
    try {
      await _db
          .collection('users')
          .doc(user.uid)
          .set(user.toMap(), SetOptions(merge: true));
      AppLogger.debug(
        "[FirestoreService] saveUserData() SUCCESS for UID: ${user.uid}",
      );
    } catch (e) {
      AppLogger.error("[FirestoreService] saveUserData() ERROR at /users: $e");
      rethrow;
    }
  }

  Future<void> setBlockStatus({
    required String currentUid,
    required String otherUid,
    required bool shouldBlock,
  }) async {
    AppLogger.debug(
      "[FirestoreService] setBlockStatus current=$currentUid other=$otherUid block=$shouldBlock",
    );
    final batch = _db.batch();
    final currentRef = _db.collection('users').doc(currentUid);
    final otherRef = _db.collection('users').doc(otherUid);

    if (shouldBlock) {
      batch.update(currentRef, {
        'blocked': FieldValue.arrayUnion([otherUid]),
        'blockedUsers': FieldValue.arrayUnion([otherUid]),
      });
      batch.update(otherRef, {
        'blockedBy': FieldValue.arrayUnion([currentUid]),
      });
    } else {
      batch.update(currentRef, {
        'blocked': FieldValue.arrayRemove([otherUid]),
        'blockedUsers': FieldValue.arrayRemove([otherUid]),
      });
      batch.update(otherRef, {
        'blockedBy': FieldValue.arrayRemove([currentUid]),
      });
    }

    await batch.commit();
  }

  Future<bool> areUsersBlocked(String uid1, String uid2) async {
    final users = await Future.wait([getUserData(uid1), getUserData(uid2)]);
    final first = users[0];
    final second = users[1];
    return (first?.blockedUsers.contains(uid2) ?? false) ||
        (first?.blockedBy.contains(uid2) ?? false) ||
        (second?.blockedUsers.contains(uid1) ?? false) ||
        (second?.blockedBy.contains(uid1) ?? false);
  }

  Future<void> reportUser({
    required String reporterId,
    required String reportedUserId,
    required String reason,
    String? chatId,
  }) async {
    AppLogger.debug(
      "[FirestoreService] reportUser reporter=$reporterId reported=$reportedUserId",
    );
    await _db.collection('reports').add({
      'reporterId': reporterId,
      'reportedUserId': reportedUserId,
      'reason': reason.trim(),
      'chatId': chatId,
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  // Get user data
  Future<AppUser?> getUserData(String uid) async {
    AppLogger.debug(
      "[FirestoreService] getUserData() requested for UID: $uid at path: /users/$uid",
    );
    try {
      DocumentSnapshot doc = await _db.collection('users').doc(uid).get();
      if (doc.exists) {
        AppLogger.debug(
          "[FirestoreService] getUserData() SUCCESS for UID: $uid",
        );
        return AppUser.fromMap(doc.data() as Map<String, dynamic>, uid);
      }
      AppLogger.debug(
        "[FirestoreService] getUserData() NOT FOUND for UID: $uid",
      );
      return null;
    } catch (e) {
      AppLogger.error(
        "[FirestoreService] getUserData() ERROR at /users/$uid: $e",
      );
      rethrow;
    }
  }

  // Get stream of users for discovery
  Stream<List<AppUser>> get users {
    if (_discoverUsersStreamCache != null) {
      AppLogger.debug(
        "[FirestoreService] Returning cached discover users stream",
      );
      return _discoverUsersStreamCache!;
    }

    AppLogger.debug(
      "[FirestoreService] users stream requested at path: /users",
    );
    debugPrint("[PERF_PROFILE] START: Discover query");
    final sw = Stopwatch()..start();
    bool isFirstEvent = true;

    final stream = _db
        .collection('users')
        .limit(100)
        .snapshots()
        .map((snapshot) {
          if (isFirstEvent) {
            sw.stop();
            debugPrint("[PERF_PROFILE] END: Discover query");
            debugPrint("[PERF_PROFILE] Duration: ${sw.elapsedMilliseconds} ms");
            isFirstEvent = false;
          }

          AppLogger.debug(
            "[FirestoreService] RECEIVED ${snapshot.docs.length} docs from /users (Discover query result count: ${snapshot.docs.length})",
          );
          final usersList = <AppUser>[];
          for (var doc in snapshot.docs) {
            try {
              usersList.add(AppUser.fromMap(doc.data(), doc.id));
            } catch (e) {
              AppLogger.error(
                "[FirestoreService] discover query ERROR mapping user doc ${doc.id}: $e",
              );
            }
          }
          AppLogger.debug(
            "[FirestoreService] Discover stream successfully mapped ${usersList.length}/${snapshot.docs.length} users",
          );
          return usersList;
        })
        .handleError((error) {
          AppLogger.error(
            "[FirestoreService] users stream ERROR at /users: $error",
          );
        })
        .asBroadcastStream();

    _discoverUsersStreamCache = stream;
    return stream;
  }

  // Get stream for a single user, merging RTDB presence with Firestore profile in parallel
  Stream<AppUser?> getUserStream(String uid) {
    if (_userStreamCache.containsKey(uid)) {
      AppLogger.debug(
        "[FirestoreService] getUserStream() returning cached stream for UID: $uid",
      );
      return _userStreamCache[uid]!;
    }

    AppLogger.debug(
      "[FirestoreService] getUserStream() initialized for UID: $uid. Path being read: RTDB presence/$uid and Firestore /users/$uid",
    );
    final controller = StreamController<AppUser?>.broadcast();
    AppUser? latestUser;
    bool latestIsOnline = false;
    DateTime? latestLastSeen;
    String latestPresenceStatus = 'offline';
    StreamSubscription? firestoreSub;
    StreamSubscription? presenceSub;

    controller.onListen = () {
      AppLogger.debug(
        "[FirestoreService] getUserStream() cache stream started listening for UID: $uid",
      );
      firestoreSub = _db
          .collection('users')
          .doc(uid)
          .snapshots()
          .listen(
            (doc) {
              if (doc.exists) {
                latestUser = AppUser.fromMap(doc.data()!, doc.id);
                controller.add(
                  _merge(latestUser, latestIsOnline, latestLastSeen, latestPresenceStatus),
                );
              } else {
                controller.add(null);
              }
            },
            onError: (e) {
              AppLogger.error(
                "[FirestoreService] getUserStream Firestore error for UID: $uid: $e",
              );
            },
          );

      presenceSub = FirebaseDatabase.instance
          .ref('presence/$uid')
          .onValue
          .listen(
            (event) {
              final snap = event.snapshot;
              AppLogger.debug(
                "[FirestoreService] getUserStream() RTDB event path: presence/$uid, exists: ${snap.exists}",
              );
              if (snap.exists && snap.value is Map) {
                final presenceMap = Map<String, dynamic>.from(
                  snap.value as Map,
                );
                latestIsOnline =
                    presenceMap['online'] ?? presenceMap['isOnline'] ?? false;
                latestPresenceStatus = presenceMap['presenceStatus']?.toString() ??
                    presenceMap['activity']?.toString() ??
                    (latestIsOnline ? 'online' : 'offline');
                final lastSeenMs = presenceMap['lastSeen'];
                if (lastSeenMs != null) {
                  latestLastSeen = DateTime.fromMillisecondsSinceEpoch(
                    lastSeenMs,
                  );
                }

                AppLogger.debug(
                  "[FirestoreService] getUserStream() received values — UID: $uid, online: $latestIsOnline, status: $latestPresenceStatus, lastSeen: $latestLastSeen",
                );

                if (latestUser != null) {
                  controller.add(
                    _merge(latestUser, latestIsOnline, latestLastSeen, latestPresenceStatus),
                  );
                }
              } else if (snap.exists) {
                AppLogger.debug(
                  "[FirestoreService] getUserStream() RTDB presence value is flat: ${snap.value}",
                );
                if (snap.value is bool) {
                  latestIsOnline = snap.value as bool;
                } else if (snap.value is String) {
                  latestIsOnline = (snap.value as String) == 'online';
                }
                latestPresenceStatus = latestIsOnline ? 'online' : 'offline';
                AppLogger.debug(
                  "[FirestoreService] getUserStream() received flat value — UID: $uid, online: $latestIsOnline",
                );
                if (latestUser != null) {
                  controller.add(
                    _merge(latestUser, latestIsOnline, latestLastSeen, latestPresenceStatus),
                  );
                }
              }
            },
            onError: (e) {
              AppLogger.error(
                "[FirestoreService] getUserStream Presence error for UID: $uid: $e",
              );
            },
          );
    };

    controller.onCancel = () {
      AppLogger.debug(
        "[FirestoreService] getUserStream() cancelled for UID: $uid",
      );
      firestoreSub?.cancel();
      presenceSub?.cancel();
      _userStreamCache.remove(uid);
    };

    final stream = controller.stream;
    _userStreamCache[uid] = stream;
    return stream;
  }

  AppUser? _merge(AppUser? user, bool isOnline, DateTime? lastSeen, String presenceStatus) {
    if (user == null) return null;
    return AppUser(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      username: user.username,
      bio: user.bio,
      photoUrl: user.photoUrl,
      isOnline: isOnline,
      presenceStatus: presenceStatus,
      lastSeen: lastSeen ?? user.lastSeen,
      createdAt: user.createdAt,
      friendIds: user.friendIds,
      themeMode: user.themeMode,
      blockedUsers: user.blockedUsers,
      blockedBy: user.blockedBy,
      statusPrivacy: user.statusPrivacy,
      statusPrivacyAllowedUids: user.statusPrivacyAllowedUids,
    );
  }

  // --- Connections & Requests ---

  // Stream of connection requests for current user
  Stream<List<ConnectionRequestModel>> getConnectionRequests(String uid) {
    AppLogger.debug(
      "[FirestoreService] getConnectionRequests() for UID: $uid at /connectionRequests",
    );
    return _db
        .collection('connectionRequests')
        .where('receiverId', isEqualTo: uid)
        .snapshots()
        .map((snapshot) {
          AppLogger.debug(
            "[FirestoreService] RECEIVED ${snapshot.docs.length} raw requests at /connectionRequests",
          );
          final list = snapshot.docs
              .map((doc) => ConnectionRequestModel.fromMap(doc.data(), doc.id))
              .toList();
          final pendingList = list
              .where((req) => req.status == 'pending')
              .toList();
          AppLogger.debug(
            "[FirestoreService] Connection requests result count (pending): ${pendingList.length}",
          );
          return pendingList;
        })
        .handleError((e) {
          AppLogger.error(
            "[FirestoreService] connectionRequests stream ERROR: $e",
          );
          return const Stream<List<ConnectionRequestModel>>.empty();
        });
  }

  // Send connection request
  Future<void> sendConnectionRequest(String senderId, String receiverId) async {
    AppLogger.debug(
      "[FirestoreService] sendConnectionRequest from $senderId to $receiverId",
    );
    try {
      // Check for existing pending request to avoid duplicates
      final existing = await _db
          .collection('connectionRequests')
          .where('senderId', isEqualTo: senderId)
          .where('receiverId', isEqualTo: receiverId)
          .where('status', isEqualTo: 'pending')
          .get();
      if (existing.docs.isNotEmpty) {
        AppLogger.debug(
          "[FirestoreService] Connection request already pending",
        );
        return; // Already sent, skip
      }

      // Check block lists before sending request
      final receiver = await getUserData(receiverId);
      final sender = await getUserData(senderId);
      if ((receiver?.blockedUsers.contains(senderId) ?? false) ||
          (sender?.blockedBy.contains(receiverId) ?? false)) {
        throw Exception("You are blocked by this user.");
      }
      if ((sender?.blockedUsers.contains(receiverId) ?? false) ||
          (receiver?.blockedBy.contains(senderId) ?? false)) {
        throw Exception("You have blocked this user.");
      }

      await _db
          .collection('connectionRequests')
          .doc('${senderId}_$receiverId')
          .set({
            'senderId': senderId,
            'receiverId': receiverId,
            'status': 'pending',
            'createdAt': FieldValue.serverTimestamp(),
          });
    } catch (e) {
      AppLogger.error("[FirestoreService] sendConnectionRequest ERROR: $e");
      rethrow;
    }
  }

  // Get stream of connection status between current user and another user
  Stream<String?> getConnectionStatus(String currentUid, String otherUid) {
    final controller = StreamController<String?>.broadcast();
    StreamSubscription? userSub;
    StreamSubscription? sentSub;
    StreamSubscription? receivedSub;

    void updateStatus(
      DocumentSnapshot? userSnap,
      QuerySnapshot? sentSnap,
      QuerySnapshot? receivedSnap,
    ) {
      if (controller.isClosed) return;
      if (userSnap != null && userSnap.exists) {
        final userData = userSnap.data() as Map<String, dynamic>;
        final List<dynamic> connections =
            userData['connections'] ?? userData['friendIds'] ?? [];
        if (connections.contains(otherUid)) {
          controller.add('connected');
          return;
        }
      }
      if (sentSnap != null && sentSnap.docs.isNotEmpty) {
        controller.add('pending_sent');
        return;
      }
      if (receivedSnap != null && receivedSnap.docs.isNotEmpty) {
        controller.add('pending_received');
        return;
      }
      controller.add(null);
    }

    DocumentSnapshot? lastUser;
    QuerySnapshot? lastSent;
    QuerySnapshot? lastReceived;

    controller.onListen = () {
      userSub = _db.collection('users').doc(currentUid).snapshots().listen((
        snap,
      ) {
        lastUser = snap;
        updateStatus(lastUser, lastSent, lastReceived);
      });
      sentSub = _db
          .collection('connectionRequests')
          .where('senderId', isEqualTo: currentUid)
          .where('receiverId', isEqualTo: otherUid)
          .where('status', isEqualTo: 'pending')
          .snapshots()
          .listen((snap) {
            lastSent = snap;
            updateStatus(lastUser, lastSent, lastReceived);
          });
      receivedSub = _db
          .collection('connectionRequests')
          .where('senderId', isEqualTo: otherUid)
          .where('receiverId', isEqualTo: currentUid)
          .where('status', isEqualTo: 'pending')
          .snapshots()
          .listen((snap) {
            lastReceived = snap;
            updateStatus(lastUser, lastSent, lastReceived);
          });
    };

    controller.onCancel = () {
      userSub?.cancel();
      sentSub?.cancel();
      receivedSub?.cancel();
    };

    return controller.stream;
  }

  // Accept connection request
  Future<void> acceptConnectionRequest(ConnectionRequestModel request) async {
    AppLogger.debug(
      "[FirestoreService] acceptConnectionRequest: ${request.id}",
    );
    final batch = _db.batch();

    try {
      // 1. Update request status
      batch.update(_db.collection('connectionRequests').doc(request.id), {
        'status': 'accepted',
      });

      // 2. Add to each other's connections (Standardized on 'connections' field)
      batch.set(_db.collection('users').doc(request.senderId), {
        'connections': FieldValue.arrayUnion([request.receiverId]),
        'friendIds': FieldValue.arrayUnion([request.receiverId]),
      }, SetOptions(merge: true));
      batch.set(_db.collection('users').doc(request.receiverId), {
        'connections': FieldValue.arrayUnion([request.senderId]),
        'friendIds': FieldValue.arrayUnion([request.senderId]),
      }, SetOptions(merge: true));
      batch.set(
        _db
            .collection('connections')
            .doc(ConnectionService.connectionIdFor(
              request.senderId,
              request.receiverId,
            )),
        {
          'participants': [request.senderId, request.receiverId],
          'participantIds': [request.senderId, request.receiverId],
          'status': 'connected',
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'requestId': request.id,
        },
        SetOptions(merge: true),
      );

      await batch.commit();
    } catch (e) {
      AppLogger.error("[FirestoreService] acceptConnectionRequest ERROR: $e");
      rethrow;
    }
  }

  // Update online status
  Future<void> updateOnlineStatus(String uid, bool isOnline) async {
    AppLogger.debug(
      "[FirestoreService] updateOnlineStatus() for UID: $uid at path: /users/$uid to $isOnline",
    );
    try {
      await _db.collection('users').doc(uid).update({
        'isOnline': isOnline,
    debugPrint("[PERF_PROFILE] START: Connections query");
    final sw = Stopwatch()..start();
    bool isFirstEvent = true;

    // Firestore 'whereIn' is limited to 10-30 items depending on version,
    // but for connections it's often the best way if list is small.
    // For larger lists, we'd need to fetch them differently.
    return _db
        .collection('users')
        .where(FieldPath.documentId, whereIn: connectionIds.take(30).toList())
        .snapshots()
        .asyncMap((snapshot) async {
          AppLogger.debug(
            "[FirestoreService] getConnections RECEIVED ${snapshot.docs.length} docs (Connections query result count: ${snapshot.docs.length})",
          );

          final users = <AppUser>[];
          for (var doc in snapshot.docs) {
            try {
              users.add(AppUser.fromMap(doc.data(), doc.id));
            } catch (e) {
              AppLogger.error(
                "[FirestoreService] getConnections() ERROR mapping user doc ${doc.id}: $e",
              );
            }
          }

          final presenceFutures = users.map((user) async {
            try {
              final path = 'presence/${user.uid}';
              AppLogger.debug(
                "[FirestoreService] getConnections() reading RTDB path: $path for connection: ${user.displayName}",
              );
              final snap = await FirebaseDatabase.instance.ref(path).get();
              if (snap.exists && snap.value is Map) {
                final map = Map<String, dynamic>.from(snap.value as Map);
                final isOnline = map['online'] ?? map['isOnline'] ?? false;
                final lastSeenMs = map['lastSeen'];
                DateTime? lastSeen;
                if (lastSeenMs != null) {
                  lastSeen = DateTime.fromMillisecondsSinceEpoch(lastSeenMs);
                }

                AppLogger.debug(
                  "[FirestoreService] getConnections() received values — UID: ${user.uid}, online: $isOnline, lastSeen: $lastSeen",
                );

                return AppUser(
                  uid: user.uid,
                  email: user.email,
                  displayName: user.displayName,
                  username: user.username,
                  bio: user.bio,
                  photoUrl: user.photoUrl,
                  isOnline: isOnline,
                  lastSeen: lastSeen ?? user.lastSeen,
                  createdAt: user.createdAt,
                  friendIds: user.friendIds,
                  themeMode: user.themeMode,
                  blockedUsers: user.blockedUsers,
                  blockedBy: user.blockedBy,
                  statusPrivacy: user.statusPrivacy,
                  statusPrivacyAllowedUids: user.statusPrivacyAllowedUids,
                );
              } else if (snap.exists) {
                bool isOnline = false;
                if (snap.value is bool) {
                  isOnline = snap.value as bool;
                } else if (snap.value is String) {
                  isOnline = (snap.value as String) == 'online';
                }
                AppLogger.debug(
                  "[FirestoreService] getConnections() received flat value — UID: ${user.uid}, online: $isOnline",
                );
                return AppUser(
                  uid: user.uid,
                  email: user.email,
                  displayName: user.displayName,
                  username: user.username,
                  bio: user.bio,
                  photoUrl: user.photoUrl,
                  isOnline: isOnline,
                  lastSeen: user.lastSeen,
                  createdAt: user.createdAt,
                  friendIds: user.friendIds,
                  themeMode: user.themeMode,
                  blockedUsers: user.blockedUsers,
                  blockedBy: user.blockedBy,
                  statusPrivacy: user.statusPrivacy,
                  statusPrivacyAllowedUids: user.statusPrivacyAllowedUids,
                );
              }
            } catch (e) {
              AppLogger.error(
                "Error merging presence for connection ${user.uid}: $e",
              );
            }
            return user;
          }).toList();

          final mergedUsers = await Future.wait(presenceFutures);

          if (isFirstEvent) {
            sw.stop();
            debugPrint("[PERF_PROFILE] END: Connections query");
            debugPrint("[PERF_PROFILE] Duration: ${sw.elapsedMilliseconds} ms");
            isFirstEvent = false;
          }

          AppLogger.debug(
            "[FirestoreService] getConnections() successfully mapped ${mergedUsers.length} connections",
          );
          return mergedUsers;
        });
  }

  // Remove connection
  Future<void> removeConnection(String uid1, String uid2) async {
    AppLogger.debug(
      "[FirestoreService] removeConnection between $uid1 and $uid2",
    );
    final batch = _db.batch();
    try {
      batch.set(_db.collection('users').doc(uid1), {
        'connections': FieldValue.arrayRemove([uid2]),
        'friendIds': FieldValue.arrayRemove([uid2]),
      }, SetOptions(merge: true));
      batch.set(_db.collection('users').doc(uid2), {
        'connections': FieldValue.arrayRemove([uid1]),
        'friendIds': FieldValue.arrayRemove([uid1]),
      }, SetOptions(merge: true));
      batch.set(
        _db
            .collection('connections')
            .doc(ConnectionService.connectionIdFor(uid1, uid2)),
        {
          'participants': [uid1, uid2],
          'participantIds': [uid1, uid2],
          'status': 'disconnected',
          'updatedAt': FieldValue.serverTimestamp(),
          'disconnectedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      await batch.commit();
      AppLogger.debug("[FirestoreService] removeConnection SUCCESS");
    } catch (e) {
      AppLogger.error("[FirestoreService] removeConnection ERROR: $e");
    }
  }

  // Reject connection request
  Future<void> rejectConnectionRequest(ConnectionRequestModel request) async {
    AppLogger.debug(
      "[FirestoreService] rejectConnectionRequest: ${request.id}",
    );
    try {
      await _db.collection('connectionRequests').doc(request.id).update({
        'status': 'rejected',
      });
      AppLogger.debug("[FirestoreService] rejectConnectionRequest SUCCESS");
    } catch (e) {
      AppLogger.error("[FirestoreService] rejectConnectionRequest ERROR: $e");
      rethrow;
    }
  }
}
