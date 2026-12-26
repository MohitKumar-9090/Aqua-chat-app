import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/logger.dart';
import '../models/chat_model.dart';
import '../models/message_model.dart';

class ChatService {
  /// Generates a strictly canonical and deterministic direct chat ID for any two users.
  /// Regardless of which user is initiator, [directChatId] ALWAYS produces the exact same ID.
  static String directChatId(String uidA, String uidB) {
    final a = uidA.trim();
    final b = uidB.trim();
    if (a.compareTo(b) < 0) {
      return 'direct_${a}_$b';
    } else {
      return 'direct_${b}_$a';
    }
  }

  /// Resolves any chat ID to its canonical format.
  /// If it starts with 'direct_', sorts the participant UIDs to guarantee consistency.
  static String resolveChatId(String chatId) {
    final trimmed = chatId.trim();
    if (trimmed.startsWith('direct_')) {
      final parts = trimmed.substring(7).split('_');
      if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
        return directChatId(parts[0], parts[1]);
      }
    }
    return trimmed;
  }

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final Map<String, Stream<List<ChatModel>>> _chatsStreamCache = {};
  final Map<String, Stream<List<MessageModel>>> _messagesStreamCache = {};
  static final Set<String> _knownExistingChats = <String>{};

  /// Register a chat ID as known to exist to bypass redundant network reads
  static void registerExistingChat(String chatId) {
    if (chatId.isNotEmpty) {
      _knownExistingChats.add(chatId);
    }
  }

  // Stream of chats for current user
  Stream<List<ChatModel>> getChats(String uid) {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    if (_chatsStreamCache.containsKey(uid)) {
      AppLogger.debug(
        "[STARTUP_TRACE_9] [$platform] getChats() CACHE HIT | uid=$uid",
      );
      AppLogger.debug(
        "[ChatService] getChats() returning cached stream for UID: $uid",
      );
      return _chatsStreamCache[uid]!;
    }

    AppLogger.debug(
      "[STARTUP_TRACE_9] [$platform] getChats() CACHE MISS | uid=$uid | creating auto-disposing StreamController",
    );
    AppLogger.debug(
      "[ChatService] getChats() requested at path: /chats for UID: $uid",
    );

    final controller = StreamController<List<ChatModel>>.broadcast();
    StreamSubscription? sub;
    Timer? cancelTimer;

    controller.onListen = () {
      if (cancelTimer != null && cancelTimer!.isActive) {
        cancelTimer!.cancel();
        AppLogger.debug(
          "[STARTUP_TRACE_9] [$platform] getChats() cancel timer aborted | uid=$uid",
        );
        return;
      }

      AppLogger.debug(
        "[STARTUP_TRACE_9] [$platform] getChats() StreamController listening on Firestore snapshots | uid=$uid",
      );
      AppLogger.debug("[PERF_PROFILE] START: Chat list query");
      final sw = Stopwatch()..start();
      bool isFirstEvent = true;

      sub = _db
          .collection('chats')
          .where('participantIds', arrayContains: uid)
          .snapshots()
          .map((snapshot) {
            AppLogger.debug(
              "[STARTUP_TRACE_9] [$platform] getChats() Firestore snapshots mapped | uid=$uid | docsCount=${snapshot.docs.length}",
            );
            if (isFirstEvent) {
              sw.stop();
              AppLogger.debug("[PERF_PROFILE] END: Chat list query");
              AppLogger.debug(
                "[PERF_PROFILE] Duration: ${sw.elapsedMilliseconds} ms",
              );
              isFirstEvent = false;
            }

            final chats = <ChatModel>[];
            for (final doc in snapshot.docs) {
              if (doc.data()['hiddenFor']?[uid] != null) continue;
              _knownExistingChats.add(doc.id);
              try {
                final chat = ChatModel.fromMap(doc.data(), doc.id);
                if (chat.isValid()) {
                  chats.add(chat);
                }
              } catch (e) {
                AppLogger.error("[ChatService] Error parsing chat: $e");
              }
            }

            chats.sort((a, b) {
              if (a.lastMessageAt == null) return 1;
              if (b.lastMessageAt == null) return -1;
              return b.lastMessageAt!.compareTo(a.lastMessageAt!);
            });

            return chats;
          })
          .listen(
            (chats) => controller.add(chats),
            onError: (error) {
              AppLogger.debug(
                "[STARTUP_TRACE_9] [$platform] getChats() Firestore error | uid=$uid | error=$error",
              );
              controller.addError(error);
            },
          );
    };

    controller.onCancel = () {
      AppLogger.debug(
        "[STARTUP_TRACE_9] [$platform] getChats() all listeners unsubscribed | starting 10s cancel timer | uid=$uid",
      );
      cancelTimer = Timer(const Duration(seconds: 10), () {
        AppLogger.debug(
          "[STARTUP_TRACE_9] [$platform] getChats() cancel timer fired | disposing subscription and evicting cache | uid=$uid",
        );
        sub?.cancel();
        _chatsStreamCache.remove(uid);
        controller.close();
      });
    };

    final stream = controller.stream;
    _chatsStreamCache[uid] = stream;
    return stream;
  }

  Stream<List<MessageModel>> getMessages(String chatId) {
    final resolvedChatId = resolveChatId(chatId);
    _knownExistingChats.add(resolvedChatId);
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    if (_messagesStreamCache.containsKey(resolvedChatId)) {
      AppLogger.debug(
        "[STARTUP_TRACE_15] [$platform] getMessages() CACHE HIT | chatId=$chatId",
      );
      AppLogger.debug(
        "[ChatService] Returning cached messages stream for chat: $chatId",
      );
      return _messagesStreamCache[resolvedChatId]!;
    }

    AppLogger.debug(
      "[STARTUP_TRACE_15] [$platform] getMessages() CACHE MISS | chatId=$chatId | creating broadcast stream",
    );
    AppLogger.debug(
      "[ChatService] getMessages() requested at path: /chats/$chatId/messages",
    );

    final stream = _db
        .collection('chats')
        .doc(resolvedChatId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) => MessageModel.fromMap(doc.data(), doc.id))
              .toList();
        });

    _messagesStreamCache[resolvedChatId] = stream;
    return stream;
  }

  void evictChatCache(String chatId) {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug("[ChatService] Evicting chat cache for: $resolvedChatId");
    _messagesStreamCache.remove(resolvedChatId);
  }

  Future<List<MessageModel>> getAllMessages(String chatId) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] getAllMessages() requested at /chats/$chatId/messages",
    );
    try {
      final snapshot = await _db
          .collection('chats')
          .doc(resolvedChatId)
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .get();

      return snapshot.docs
          .map((doc) => MessageModel.fromMap(doc.data(), doc.id))
          .toList();
    } catch (e) {
      AppLogger.error("[ChatService] getAllMessages() ERROR: $e");
      rethrow;
    }
  }

  Future<void> markMessageAsDelivered(
    String chatId,
    String messageId,
    String uid,
  ) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] markMessageAsDelivered() requested for message: $messageId in chat: $chatId, user: $uid",
    );
    try {
      final messageRef = _db
          .collection('chats')
          .doc(resolvedChatId)
          .collection('messages')
          .doc(messageId);

      final doc = await messageRef.get();
      if (!doc.exists) return;

      final data = doc.data() ?? {};
      final senderId = data['senderId'];
      if (senderId == uid) return;

      final deliveredTo = List<String>.from(data['deliveredTo'] ?? const []);
      if (deliveredTo.contains(uid)) return;

      await messageRef.update({
        'status': data['status'] == 'seen' ? 'seen' : 'delivered',
        'delivered': true,
        'deliveredTo': FieldValue.arrayUnion([uid]),
        'deliveredAt': FieldValue.serverTimestamp(),
      });
      AppLogger.debug("[ChatService] markMessageAsDelivered() SUCCESS");
    } catch (e) {
      AppLogger.error("[ChatService] markMessageAsDelivered() ERROR: $e");
    }
  }

  Future<void> sendMessage(String chatId, MessageModel message) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] sendMessage() requested for chat: $resolvedChatId, type: ${message.type}",
    );

    final writeInitiatedAt = DateTime.now();
    AppLogger.debug(
      "[MESSAGE_PERF] Step 2: Database write initiated at $writeInitiatedAt for $resolvedChatId",
    );

    try {
      final chatRef = _db.collection('chats').doc(resolvedChatId);

      // Deterministic message ID prevents duplicate messages on retry or network reconnection
      final messageDocId = (message.clientCreatedAt != null)
          ? 'msg_${message.senderId}_${message.clientCreatedAt}'
          : null;
      final docRef = messageDocId != null
          ? chatRef.collection('messages').doc(messageDocId)
          : chatRef.collection('messages').doc();

      final messageData = message.toMap();
      messageData['createdAt'] = FieldValue.serverTimestamp();
      messageData['sentAt'] = FieldValue.serverTimestamp();
      messageData['sent'] = true;
      messageData['status'] = 'sent';

      final lastMessageMap = {
        '_id': docRef.id,
        'chat': resolvedChatId,
        'senderId': message.senderId,
        'senderName': message.senderName,
        'type': message.type,
        'body': messagePreview(message),
        'createdAt': FieldValue.serverTimestamp(),
        'clientCreatedAt':
            message.clientCreatedAt ?? DateTime.now().millisecondsSinceEpoch,
      };

      final Map<String, dynamic> chatUpdateData = {
        'updatedAt': FieldValue.serverTimestamp(),
        'hiddenFor': FieldValue.delete(),
        'lastMessage': lastMessageMap,
        'lastMessageAt': FieldValue.serverTimestamp(),
      };

      if (resolvedChatId.startsWith('direct_')) {
        final parts = resolvedChatId.substring(7).split('_');
        if (parts.length != 2 || !parts.contains(message.senderId)) {
          throw ArgumentError(
            "Security violation: Sender ${message.senderId} is not a valid participant of direct chat $resolvedChatId",
          );
        }
        final receiverId =
            message.receiverId ??
            (parts[0] == message.senderId ? parts[1] : parts[0]);
        messageData['chatId'] = resolvedChatId;
        messageData['receiverId'] = receiverId;
        messageData['participantIds'] = parts;
        lastMessageMap['chat'] = resolvedChatId;
        lastMessageMap['receiverId'] = receiverId;

        chatUpdateData['participantIds'] = parts;
        chatUpdateData['participants'] = parts;
        chatUpdateData['type'] = 'direct';

        final Map<String, dynamic> unreadMap = {};
        for (final uid in parts) {
          if (uid != message.senderId) {
            unreadMap[uid] = FieldValue.increment(1);
          }
        }
        if (unreadMap.isNotEmpty) {
          chatUpdateData['unreadCounts'] = unreadMap;
        }

        // Fast path: if chat document is known to exist, bypass redundant network GET
        if (!_knownExistingChats.contains(resolvedChatId)) {
          await chatRef.set({
            'type': 'direct',
            'participantIds': parts,
            'participants': parts,
          }, SetOptions(merge: true));
          _knownExistingChats.add(resolvedChatId);
        }
      } else {
        // Group membership can change after the first send.
        final group = await chatRef.get();
        final ids = List<String>.from(group.data()?['participantIds'] ?? []);
        if (!ids.contains(message.senderId))
          throw StateError('You are no longer a group member.');
        chatUpdateData['unreadCounts'] = {
          for (final id in ids)
            if (id != message.senderId) id: FieldValue.increment(1),
        };
      }

      final batch = _db.batch();
      batch.set(docRef, messageData);
      batch.set(chatRef, chatUpdateData, SetOptions(merge: true));

      await batch.commit();
      _knownExistingChats.add(resolvedChatId);
      final writeAckAt = DateTime.now();
      final senderWriteLatency = writeAckAt
          .difference(writeInitiatedAt)
          .inMilliseconds;
      AppLogger.debug(
        "[MESSAGE_PERF] Step 3: Database write acknowledgement received at $writeAckAt | Sender write latency: ${senderWriteLatency} ms | docId: ${docRef.id}",
      );
      AppLogger.debug(
        "[ChatService] sendMessage() SUCCESS for message: ${docRef.id}",
      );
    } on FirebaseException catch (e) {
      AppLogger.error(
        "[ChatService] sendMessage() FirebaseException Code: ${e.code}",
      );
      AppLogger.error(
        "[ChatService] sendMessage() FirebaseException Message: ${e.message}",
      );
      rethrow;
    } catch (e) {
      AppLogger.error("[ChatService] sendMessage() ERROR: $e");
      rethrow;
    }
  }

  String messagePreview(MessageModel message) {
    if (message.isDeleted) return 'Message was deleted';
    switch (message.type) {
      case 'image':
        return '📷 Photo';
      case 'video':
        return '🎥 Video';
      case 'audio':
        return '🎵 Audio';
      case 'file':
        return '📄 File';
      case 'text':
      default:
        return message.body;
    }
  }

  // Unified, high-performance read & delivery marking.
  // When messages are already present in memory, updates them directly without extra queries.
  Future<void> markMessagesAsRead(
    String chatId,
    String uid, {
    List<MessageModel>? unreadMessages,
  }) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] markMessagesAsRead() requested for chat: $resolvedChatId, user: $uid",
    );
    try {
      final batch = _db.batch();
      int updateCount = 0;

      if (unreadMessages != null && unreadMessages.isNotEmpty) {
        for (final msg in unreadMessages) {
          if (msg.senderId == uid || msg.isDeleted) continue;
          if (!msg.seenBy.contains(uid) || !msg.deliveredTo.contains(uid)) {
            final docRef = _db
                .collection('chats')
                .doc(resolvedChatId)
                .collection('messages')
                .doc(msg.id);
            batch.update(docRef, {
              'status': 'seen',
              'delivered': true,
              'seen': true,
              'deliveredTo': FieldValue.arrayUnion([uid]),
              'seenBy': FieldValue.arrayUnion([uid]),
              'readBy': FieldValue.arrayUnion([uid]),
              'deliveredAt': FieldValue.serverTimestamp(),
              'seenAt': FieldValue.serverTimestamp(),
            });
            updateCount++;
          }
        }
      } else {
        final messages = await _db
            .collection('chats')
            .doc(resolvedChatId)
            .collection('messages')
            .orderBy('createdAt', descending: true)
            .limit(30)
            .get(const GetOptions(source: Source.serverAndCache));

        for (final doc in messages.docs) {
          final data = doc.data();
          if (data['senderId'] == uid || data['type'] == 'deleted') continue;
          final List deliveredTo = data['deliveredTo'] ?? [];
          final List seenBy = data['seenBy'] ?? [];
          if (!deliveredTo.contains(uid) || !seenBy.contains(uid)) {
            batch.update(doc.reference, {
              'status': 'seen',
              'delivered': true,
              'seen': true,
              'deliveredTo': FieldValue.arrayUnion([uid]),
              'seenBy': FieldValue.arrayUnion([uid]),
              'readBy': FieldValue.arrayUnion([uid]),
              'deliveredAt': FieldValue.serverTimestamp(),
              'seenAt': FieldValue.serverTimestamp(),
            });
            updateCount++;
          }
        }
      }

      batch.update(_db.collection('chats').doc(resolvedChatId), {
        'readState.$uid': {'lastReadAt': FieldValue.serverTimestamp()},
        'lastReadAt.$uid': FieldValue.serverTimestamp(),
        'unreadCounts.$uid': 0,
      });

      await batch.commit();
      AppLogger.debug(
        "[ChatService] markMessagesAsRead() SUCCESS: Updated $updateCount messages in $resolvedChatId",
      );
    } catch (e) {
      AppLogger.error("[ChatService] markMessagesAsRead() ERROR: $e");
    }
  }

  // Backward compatibility delegates
  Future<void> markMessagesAsDelivered(String chatId, String uid) async {
    await markMessagesAsRead(chatId, uid);
  }

  Future<void> markMessagesAsSeen(String chatId, String uid) async {
    await markMessagesAsRead(chatId, uid);
  }

  Stream<int> getUnreadCount(String chatId, String uid) {
    final resolvedChatId = resolveChatId(chatId);
    return _db
        .collection('chats')
        .doc(resolvedChatId)
        .snapshots()
        .asyncExpand((chatDoc) {
          final data = chatDoc.data() ?? {};
          final readState = data['readState'];
          final legacyLastReadAt = data['lastReadAt'];
          Timestamp? lastReadAt;

          if (readState is Map &&
              readState[uid] is Map &&
              (readState[uid] as Map)['lastReadAt'] is Timestamp) {
            lastReadAt = (readState[uid] as Map)['lastReadAt'] as Timestamp;
          } else if (legacyLastReadAt is Map &&
              legacyLastReadAt[uid] is Timestamp) {
            lastReadAt = legacyLastReadAt[uid] as Timestamp;
          }

          Query<Map<String, dynamic>> query = _db
              .collection('chats')
              .doc(resolvedChatId)
              .collection('messages')
              .orderBy('createdAt', descending: true)
              .limit(200);

          if (lastReadAt != null) {
            query = query.where('createdAt', isGreaterThan: lastReadAt);
          }

          return query.snapshots().map((snapshot) {
            return snapshot.docs.where((doc) {
              final data = doc.data();
              return data['senderId'] != uid &&
                  data['type'] != 'deleted' &&
                  !(List<String>.from(
                    data['deletedFor'] ?? const [],
                  )).contains(uid);
            }).length;
          });
        })
        .handleError((error) {
          AppLogger.error(
            "[ChatService] getUnreadCount() ERROR for chat=$chatId uid=$uid: $error",
          );
          return 0;
        });
  }

  // Create or get direct chat
  Future<String> getOrCreateDirectChat(
    String uid1,
    String uid2,
    String name2,
  ) async {
    AppLogger.debug(
      "[ChatService] getOrCreateDirectChat() for UIDs: $uid1, $uid2",
    );
    String chatId = directChatId(uid1, uid2);

    try {
      await _db.collection('chats').doc(chatId).set({
        'type': 'direct',
        'participantIds': [uid1, uid2]..sort(),
        'participants': [uid1, uid2]..sort(),
      }, SetOptions(merge: true));
      _knownExistingChats.add(chatId);
      return chatId;
    } catch (e) {
      AppLogger.error(
        "[ChatService] getOrCreateDirectChat() ERROR at /chats/$chatId: $e",
      );
      rethrow;
    }
  }

  // Create a new group chat
  Future<String> createGroupChat({
    required String title,
    required String description,
    required String? groupIcon,
    required List<String> participantIds,
    required String creatorId,
  }) async {
    final chatId = 'group_${DateTime.now().millisecondsSinceEpoch}';
    final Map<String, int> unreadCounts = {};
    for (final id in participantIds) {
      unreadCounts[id] = 0;
    }

    try {
      AppLogger.debug(
        "[ChatService] creating NEW group chat at /chats/$chatId",
      );
      await _db.collection('chats').doc(chatId).set({
        'name': title,
        'adminIds': [creatorId],
        'createdBy': creatorId,
        'avatarUrl': groupIcon,
        'title': title,
        'type': 'group',
        'description': description,
        'groupIcon': groupIcon,
        'participantIds': participantIds,
        'participants': participantIds,
        'admins': [creatorId],
        'creatorId': creatorId,
        'lastMessage': 'Group "$title" was created',
        'lastMessageAt': FieldValue.serverTimestamp(),
        'unreadCounts': unreadCounts,
        'readState': {
          for (final id in participantIds)
            id: {'lastReadAt': FieldValue.serverTimestamp()},
        },
        'settingsLocked': false,
        'messagesRestricted': false,
        'joinApprovalRequired': false,
        'disappearingDuration': null,
        'newMemberHistoryVisible': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return chatId;
    } catch (e) {
      AppLogger.error(
        "[ChatService] createGroupChat() ERROR at /chats/$chatId: $e",
      );
      rethrow;
    }
  }

  Future<void> editText(
    String chatId,
    MessageModel original,
    String text,
  ) async {
    final body = text.trim();
    if (body.isEmpty || body.length > 4096)
      throw ArgumentError('Invalid message length');
    final chat = _db.collection('chats').doc(resolveChatId(chatId));
    final message = chat.collection('messages').doc(original.id);
    await _db.runTransaction((tx) async {
      final current = (await tx.get(message)).data();
      final preview = (await tx.get(chat)).data()?['lastMessage'];
      if (current == null ||
          current['type'] != 'text' ||
          current['body'] != original.body ||
          current['isDeleted'] == true ||
          current['deletedForEveryone'] == true) {
        throw StateError('Message changed');
      }
      tx.update(message, {
        'body': body,
        'editedAt': FieldValue.serverTimestamp(),
      });
      if (preview is Map && preview['_id'] == original.id) {
        tx.update(chat, {'lastMessage.body': body});
      }
    });
  }

  Future<void> deleteMessageForMe(
    String chatId,
    String messageId,
    String uid,
  ) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] deleteMessageForMe() message=$messageId uid=$uid chat=$chatId",
    );
    await _db
        .collection('chats')
        .doc(resolvedChatId)
        .collection('messages')
        .doc(messageId)
        .update({
          'deletedFor': FieldValue.arrayUnion([uid]),
        });
  }

  Future<void> deleteMessagesForMe(
    String chatId,
    List<String> messageIds,
    String uid,
  ) async {
    final resolvedChatId = resolveChatId(chatId);
    if (messageIds.isEmpty) return;
    AppLogger.debug(
      "[ChatService] deleteMessagesForMe() count=${messageIds.length} uid=$uid chat=$chatId",
    );

    for (var i = 0; i < messageIds.length; i += 450) {
      final batch = _db.batch();
      final chunk = messageIds.skip(i).take(450);
      for (final id in chunk) {
        final ref = _db
            .collection('chats')
            .doc(resolvedChatId)
            .collection('messages')
            .doc(id);
        batch.update(ref, {
          'deletedFor': FieldValue.arrayUnion([uid]),
        });
      }
      await batch.commit();
    }
  }

  Future<void> clearChatForUser(String chatId, String uid) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug("[ChatService] clearChatForUser() uid=$uid chat=$chatId");
    final snapshot = await _db
        .collection('chats')
        .doc(resolvedChatId)
        .collection('messages')
        .get();
    final ids = snapshot.docs.map((doc) => doc.id).toList();
    await deleteMessagesForMe(chatId, ids, uid);
  }

  Future<void> deleteMessageForEveryone(
    String chatId,
    MessageModel message,
    String uid,
  ) async {
    await deleteMessagesForEveryone(chatId, [message], uid);
  }

  Future<void> deleteMessagesForEveryone(
    String chatId,
    List<MessageModel> messages,
    String uid,
  ) async {
    final resolvedChatId = resolveChatId(chatId);
    if (messages.isEmpty) return;
    if (messages.any((message) => message.senderId != uid)) {
      throw Exception(
        'Only the sender can delete selected messages for everyone.',
      );
    }

    AppLogger.debug(
      "[ChatService] deleteMessagesForEveryone() count=${messages.length} uid=$uid chat=$chatId",
    );
    for (var i = 0; i < messages.length; i += 450) {
      final batch = _db.batch();
      final chunk = messages.skip(i).take(450);
      for (final message in chunk) {
        final ref = _db
            .collection('chats')
            .doc(resolvedChatId)
            .collection('messages')
            .doc(message.id);
        batch.update(ref, {
          'type': 'deleted',
          'body': '',
          'mediaUrl': '',
          'fileName': '',
          'deletedForEveryone': true,
          'isDeleted': true,
          'deletedBy': uid,
          'deletedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }

    await _refreshLastMessage(chatId);
  }

  Future<void> _refreshLastMessage(String chatId) async {
    final resolvedChatId = resolveChatId(chatId);
    final snapshot = await _db
        .collection('chats')
        .doc(resolvedChatId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .get();

    MessageModel? newestVisible;
    for (final doc in snapshot.docs) {
      final message = MessageModel.fromMap(doc.data(), doc.id);
      if (message.isExportable) {
        newestVisible = message;
        break;
      }
    }

    await _db.collection('chats').doc(chatId).update({
      'lastMessage': newestVisible == null
          ? null
          : messagePreview(newestVisible),
      'lastMessageAt': newestVisible == null
          ? null
          : Timestamp.fromDate(newestVisible.createdAt),
    });
  }

  // Delete message
  Future<void> deleteMessage(String chatId, String messageId) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] deleteMessage() for ID: $messageId in chat: $chatId",
    );
    try {
      await _db
          .collection('chats')
          .doc(resolvedChatId)
          .collection('messages')
          .doc(messageId)
          .delete();
      AppLogger.debug("[ChatService] deleteMessage() SUCCESS");
    } catch (e) {
      AppLogger.error("[ChatService] deleteMessage() ERROR: $e");
      rethrow;
    }
  }

  // Bulk delete messages
  Future<void> deleteMessages(String chatId, List<String> messageIds) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] deleteMessages() for ${messageIds.length} messages in chat: $chatId",
    );
    try {
      final batch = _db.batch();
      for (final id in messageIds) {
        final ref = _db
            .collection('chats')
            .doc(resolvedChatId)
            .collection('messages')
            .doc(id);
        batch.delete(ref);
      }
      await batch.commit();
      AppLogger.debug("[ChatService] deleteMessages() SUCCESS");
    } catch (e) {
      AppLogger.error("[ChatService] deleteMessages() ERROR: $e");
      rethrow;
    }
  }

  /// Toggle message reaction. If the user already reacted with the same emoji, remove it.
  /// Otherwise, set/replace it with the new emoji.
  Future<void> toggleMessageReaction(
    String chatId,
    String messageId,
    String uid,
    String emoji,
  ) async {
    final resolvedChatId = resolveChatId(chatId);
    AppLogger.debug(
      "[ChatService] toggleMessageReaction() message=$messageId uid=$uid emoji=$emoji",
    );
    try {
      final docRef = _db
          .collection('chats')
          .doc(resolvedChatId)
          .collection('messages')
          .doc(messageId);

      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(docRef);
        if (!snapshot.exists) return;

        final data = snapshot.data();
        final reactions = Map<String, dynamic>.from(data?['reactions'] ?? {});
        final existingEmoji = reactions[uid];

        if (existingEmoji == emoji) {
          // If tapping the same reaction, remove it
          transaction.update(docRef, {'reactions.$uid': FieldValue.delete()});
        } else {
          // Set new reaction
          transaction.update(docRef, {'reactions.$uid': emoji});
        }
      });
      AppLogger.debug("[ChatService] toggleMessageReaction() SUCCESS");
    } catch (e) {
      AppLogger.error("[ChatService] toggleMessageReaction() ERROR: $e");
      rethrow;
    }
  }

  // Join a group chat manually
  Future<void> joinGroupChat(String chatId, String uid) async {
    try {
      AppLogger.debug("[ChatService] joinGroupChat: $chatId for UID: $uid");
      final chatRef = _db.collection('chats').doc(chatId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(chatRef);
        if (!snapshot.exists) throw Exception('Group chat not found.');
        final data = snapshot.data() ?? {};
        final participants = List<String>.from(data['participantIds'] ?? []);
        if (participants.contains(uid)) return;
        participants.add(uid);
        transaction.update(chatRef, {
          'participantIds': participants,
          'participants': participants,
          'unreadCounts.$uid': 0,
        });
      });
    } catch (e) {
      AppLogger.error("[ChatService] joinGroupChat ERROR: $e");
      rethrow;
    }
  }

  // Leave a group chat manually
  Future<void> leaveGroupChat(String chatId, String uid) async {
    try {
      AppLogger.debug("[ChatService] leaveGroupChat: $chatId for UID: $uid");
      final chatRef = _db.collection('chats').doc(chatId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(chatRef);
        if (!snapshot.exists) return;
        final data = snapshot.data() ?? {};
        final participants = List<String>.from(data['participantIds'] ?? []);
        final admins = List<String>.from(
          data['adminIds'] ?? data['admins'] ?? [],
        );
        participants.remove(uid);
        admins.remove(uid);

        if (participants.isEmpty) {
          transaction.delete(chatRef);
        } else {
          final updates = <String, dynamic>{
            'participantIds': participants,
            'participants': participants,
            'admins': admins,
          };
          if (admins.isEmpty && participants.isNotEmpty) {
            updates['admins'] = [participants.first];
          }
          updates['adminIds'] = updates['admins'];
          transaction.update(chatRef, updates);
        }
      });
    } catch (e) {
      AppLogger.error("[ChatService] leaveGroupChat ERROR: $e");
      rethrow;
    }
  }

  // Create a new Community
  Future<String> createCommunity({
    required String name,
    required String description,
    required String? iconUrl,
    required String creatorId,
    required List<String> groupIds,
  }) async {
    final communityId = 'community_${DateTime.now().millisecondsSinceEpoch}';
    final announcementChatId =
        'group_announcement_${DateTime.now().millisecondsSinceEpoch}';

    try {
      AppLogger.debug("[ChatService] creating Community: $name");

      // Create announcement group chat
      await _db.collection('chats').doc(announcementChatId).set({
        'title': '📢 $name Announcements',
        'type': 'group',
        'communityId': communityId,
        'description': 'Announcements for $name community.',
        'groupIcon': iconUrl,
        'participantIds': [creatorId],
        'participants': [creatorId],
        'admins': [creatorId],
        'creatorId': creatorId,
        'lastMessage': 'Welcome to Announcements for $name!',
        'lastMessageAt': FieldValue.serverTimestamp(),
        'unreadCounts': {creatorId: 0},
        'readState': {
          creatorId: {'lastReadAt': FieldValue.serverTimestamp()},
        },
        'settingsLocked': true,
        'messagesRestricted': true,
        'joinApprovalRequired': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

      // Create community document
      await _db.collection('communities').doc(communityId).set({
        'name': name,
        'description': description,
        'iconUrl': iconUrl,
        'creatorId': creatorId,
        'admins': [creatorId],
        'memberIds': [creatorId],
        'groupIds': groupIds,
        'announcementChatId': announcementChatId,
        'createdAt': FieldValue.serverTimestamp(),
      });

      return communityId;
    } catch (e) {
      AppLogger.error("[ChatService] createCommunity ERROR: $e");
      rethrow;
    }
  }

  // Join a community and auto-join announcements group
  Future<void> joinCommunity(String communityId, String uid) async {
    try {
      AppLogger.debug(
        "[ChatService] joinCommunity: $communityId for UID: $uid",
      );
      final commRef = _db.collection('communities').doc(communityId);

      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(commRef);
        if (!snapshot.exists) throw Exception('Community not found.');

        final data = snapshot.data() ?? {};
        final memberIds = List<String>.from(data['memberIds'] ?? []);
        final announcementChatId = data['announcementChatId']?.toString() ?? '';

        if (memberIds.contains(uid)) return;
        memberIds.add(uid);

        transaction.update(commRef, {'memberIds': memberIds});
        if (announcementChatId.isNotEmpty) {
          transaction.update(_db.collection('chats').doc(announcementChatId), {
            'participantIds': FieldValue.arrayUnion([uid]),
            'participants': FieldValue.arrayUnion([uid]),
          });
        }
      });
    } catch (e) {
      AppLogger.error("[ChatService] joinCommunity ERROR: $e");
      rethrow;
    }
  }

  // Leave a community, its announcements, and linked subgroups
  Future<void> leaveCommunity(String communityId, String uid) async {
    try {
      AppLogger.debug(
        "[ChatService] leaveCommunity: $communityId for UID: $uid",
      );
      final commRef = _db.collection('communities').doc(communityId);

      final snapshot = await commRef.get();
      if (!snapshot.exists) return;

      final data = snapshot.data() ?? {};
      final memberIds = List<String>.from(data['memberIds'] ?? []);
      final admins = List<String>.from(data['admins'] ?? []);
      final groupIds = List<String>.from(data['groupIds'] ?? []);
      final announcementChatId = data['announcementChatId']?.toString() ?? '';

      memberIds.remove(uid);
      admins.remove(uid);

      final batch = _db.batch();

      if (memberIds.isEmpty) {
        batch.delete(commRef);
        if (announcementChatId.isNotEmpty) {
          batch.delete(_db.collection('chats').doc(announcementChatId));
        }
      } else {
        final updates = <String, dynamic>{
          'memberIds': memberIds,
          'admins': admins,
        };
        if (admins.isEmpty) {
          updates['admins'] = [memberIds.first];
        }
        batch.update(commRef, updates);

        if (announcementChatId.isNotEmpty) {
          final announceRef = _db.collection('chats').doc(announcementChatId);
          batch.update(announceRef, {
            'participantIds': FieldValue.arrayRemove([uid]),
            'participants': FieldValue.arrayRemove([uid]),
            'admins': FieldValue.arrayRemove([uid]),
          });
        }

        for (final groupId in groupIds) {
          batch.update(_db.collection('chats').doc(groupId), {
            'participantIds': FieldValue.arrayRemove([uid]),
            'participants': FieldValue.arrayRemove([uid]),
            'admins': FieldValue.arrayRemove([uid]),
          });
        }
      }

      await batch.commit();
    } catch (e) {
      AppLogger.error("[ChatService] leaveCommunity ERROR: $e");
      rethrow;
    }
  }

  // Get stream of all communities
  Stream<List<Map<String, dynamic>>> getCommunities(String uid) {
    return _db.collection('communities').snapshots().map((snapshot) {
      return snapshot.docs.map((doc) => doc.data()..['id'] = doc.id).toList();
    });
  }
}
