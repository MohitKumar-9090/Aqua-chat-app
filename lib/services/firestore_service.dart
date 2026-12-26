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
  final Map<String, Stream<String?>> _connectionStatusStreamCache = {};
  Stream<List<AppUser>>? _discoverUsersStreamCache;

  Future<void> setTheme(String uid, String value) => _db.collection('users').doc(uid).update({'themeMode': value, 'settings.theme': value});

  // Update FCM token for push notifications
  Future<void> updateFCMToken(String uid, String token) async {
    try {
      await _db.collection('users').doc(uid).collection('private').doc('push').set({
        'fcmTokens': FieldValue.arrayUnion([token]),
      }, SetOptions(merge: true));
    } catch (e) {
      AppLogger.error("[FirestoreService] updateFCMToken ERROR: $e");
    }
  }

  // Remove FCM token (used during logout)
  Future<void> removeFCMToken(String uid, String token) async {
    try {
      await _db.collection('users').doc(uid).collection('private').doc('push').update({
        'fcmTokens': FieldValue.arrayRemove([token]),
      });
    } catch (e) {
      AppLogger.error("[FirestoreService] removeFCMToken ERROR: $e");
    }
  }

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
  final Map<String, AppUser> _userDataCache = {};
  final Map<String, DateTime> _userDataCacheTime = {};

  Future<AppUser?> getUserData(String uid) async {
    if (uid.isEmpty) return null;
    final cached = _userDataCache[uid];
    final cacheTime = _userDataCacheTime[uid];
    if (cached != null && cacheTime != null && DateTime.now().difference(cacheTime).inSeconds < 120) {
      return cached;
    }
    AppLogger.debug(
      "[FirestoreService] getUserData() requested for UID: $uid at path: /users/$uid",
    );
    try {
      DocumentSnapshot doc = await _db.collection('users').doc(uid).get();
      if (doc.exists) {
        AppLogger.debug(
          "[FirestoreService] getUserData() SUCCESS for UID: $uid",
        );
        final user = AppUser.fromMap(doc.data() as Map<String, dynamic>, uid);
        _userDataCache[uid] = user;
        _userDataCacheTime[uid] = DateTime.now();
        return user;
      }
      AppLogger.debug(
        "[FirestoreService] getUserData() NOT FOUND for UID: $uid",
      );
      return null;
    } catch (e) {
      AppLogger.error(
        "[FirestoreService] getUserData() ERROR at /users/$uid: $e",
      );
      if (cached != null) return cached;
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
    AppLogger.debug("[PERF_PROFILE] START: Discover query");
    final sw = Stopwatch()..start();
    bool isFirstEvent = true;

    final stream = _db
        .collection('users')
        .limit(100)
        .snapshots()
        .map((snapshot) {
          if (isFirstEvent) {
            sw.stop();
            AppLogger.debug("[PERF_PROFILE] END: Discover query");
            AppLogger.debug("[PERF_PROFILE] Duration: ${sw.elapsedMilliseconds} ms");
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
    Timer? cancelTimer;

    controller.onListen = () {
      final platform = kIsWeb ? 'WEB' : 'NATIVE';
      AppLogger.debug("[STARTUP_TRACE_4] [$platform] getUserStream() onListen triggered | uid=$uid");
      if (cancelTimer != null && cancelTimer!.isActive) {
        cancelTimer!.cancel();
        AppLogger.debug("[STARTUP_TRACE_4] [$platform] getUserStream() cancel timer aborted | uid=$uid");
        AppLogger.debug(
          "[FirestoreService] getUserStream() cancel timer aborted for UID: $uid - reusing active subscription",
        );
        return;
      }
      AppLogger.debug(
        "[FirestoreService] getUserStream() cache stream started listening for UID: $uid",
      );
      AppLogger.debug("[STARTUP_TRACE_4] [$platform] Subscribing to Firestore /users/$uid doc snapshots");
      firestoreSub = _db
          .collection('users')
          .doc(uid)
          .snapshots()
          .listen(
            (doc) {
              AppLogger.debug("[STARTUP_TRACE_4] [$platform] Firestore snapshot received | uid=$uid | exists=${doc.exists}");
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
              AppLogger.debug("[STARTUP_TRACE_4] [$platform] Firestore snapshot ERROR | uid=$uid | error=$e");
              AppLogger.error(
                "[FirestoreService] getUserStream Firestore error for UID: $uid: $e",
              );
            },
          );

      AppLogger.debug("[STARTUP_TRACE_5] [$platform] Subscribing to RTDB presence/$uid onValue events");
      presenceSub = FirebaseDatabase.instance
          .ref('presence/$uid')
          .onValue
          .listen(
            (event) {
              final snap = event.snapshot;
              AppLogger.debug("[STARTUP_TRACE_5] [$platform] RTDB presence event received | uid=$uid | exists=${snap.exists} | value=${snap.value}");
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
              AppLogger.debug("[STARTUP_TRACE_5] [$platform] RTDB presence event ERROR | uid=$uid | error=$e");
              AppLogger.error(
                "[FirestoreService] getUserStream Presence error for UID: $uid: $e",
              );
            },
          );
    };

    controller.onCancel = () {
      AppLogger.debug(
        "[FirestoreService] getUserStream() scheduled for cancel in 15s for UID: $uid",
      );
      cancelTimer = Timer(const Duration(seconds: 15), () {
        AppLogger.debug(
          "[FirestoreService] getUserStream() executed cancel for UID: $uid",
        );
        firestoreSub?.cancel();
        presenceSub?.cancel();
        _userStreamCache.remove(uid);
      });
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
            if (sender?.displayName != null) 'senderName': sender!.displayName,
            if (sender?.username != null) 'senderUsername': sender!.username,
            if (sender?.photoUrl != null) 'senderPhotoUrl': sender!.photoUrl,
            if (sender?.bio != null) 'senderBio': sender!.bio,
          });
    } catch (e) {
      AppLogger.error("[FirestoreService] sendConnectionRequest ERROR: $e");
      rethrow;
    }
  }

  // Get stream of connection status between current user and another user
  Stream<String?> getConnectionStatus(String currentUid, String otherUid) {
    final cacheKey = '${currentUid}_$otherUid';
    if (_connectionStatusStreamCache.containsKey(cacheKey)) {
      AppLogger.debug(
        "[FirestoreService] getConnectionStatus() returning cached stream for: $cacheKey",
      );
      return _connectionStatusStreamCache[cacheKey]!;
    }

    final controller = StreamController<String?>.broadcast();
    StreamSubscription? userSub;
    StreamSubscription? sentSub;
    StreamSubscription? receivedSub;
    Timer? cancelTimer;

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
      if (cancelTimer != null && cancelTimer!.isActive) {
        cancelTimer!.cancel();
        AppLogger.debug(
          "[FirestoreService] getConnectionStatus() cancel timer aborted for: $cacheKey - reusing active subscription",
        );
        return;
      }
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
      AppLogger.debug(
        "[FirestoreService] getConnectionStatus() scheduled for cancel in 15s for: $cacheKey",
      );
      cancelTimer = Timer(const Duration(seconds: 15), () {
        AppLogger.debug(
          "[FirestoreService] getConnectionStatus() executed cancel for: $cacheKey",
        );
        userSub?.cancel();
        sentSub?.cancel();
        receivedSub?.cancel();
        _connectionStatusStreamCache.remove(cacheKey);
      });
    };

    final stream = controller.stream;
    _connectionStatusStreamCache[cacheKey] = stream;
    return stream;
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
      });
    } catch (e) {
      AppLogger.error("[FirestoreService] updateOnlineStatus ERROR: $e");
    }
  }

  // Get stream of connections (friends) for a user
  Stream<List<AppUser>> getConnections(List<String> connectionIds) {
    if (connectionIds.isEmpty) {
      AppLogger.debug(
        "[FirestoreService] getConnections() empty connectionIds list (Connections query result count: 0)",
      );
      return Stream.value([]);
    }

    AppLogger.debug(
      "[FirestoreService] getConnections() initialized with ${connectionIds.length} ids: $connectionIds",
    );

    AppLogger.debug("[PERF_PROFILE] START: Connections query");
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
            AppLogger.debug("[PERF_PROFILE] END: Connections query");
            AppLogger.debug("[PERF_PROFILE] Duration: ${sw.elapsedMilliseconds} ms");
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
      "[FirestoreService] removeConnection between $uid1 and $uid2 (delegating to ConnectionService)",
    );
    try {
      await ConnectionService(firestore: _db).removeConnection(uid1, uid2);
      AppLogger.debug("[FirestoreService] removeConnection SUCCESS");
    } catch (e) {
      AppLogger.error("[FirestoreService] removeConnection ERROR: $e");
      rethrow;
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
