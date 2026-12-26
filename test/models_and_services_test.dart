import 'package:flutter_test/flutter_test.dart';
import 'package:aquachat_flutter/models/message_model.dart';
import 'package:aquachat_flutter/models/user_model.dart';
import 'package:aquachat_flutter/models/connection_request_model.dart';
import 'package:aquachat_flutter/services/chat_service.dart';

void main() {
  group('MessageModel parsing and optimistic timestamps', () {
    test('parses clientCreatedAt from integer timestamp (ms)', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final msg = MessageModel.fromMap({
        'senderId': 'user_a',
        'senderName': 'Alice',
        'type': 'text',
        'body': 'Hello world',
        'clientCreatedAt': nowMs,
        // createdAt missing (simulates optimistic write before Firestore server timestamp resolves)
      }, 'temp_123');

      expect(msg.clientCreatedAt, equals(nowMs));
      expect(msg.createdAt.millisecondsSinceEpoch, equals(nowMs));
      expect(msg.id.startsWith('temp_'), isTrue);
    });

    test('parses clientCreatedAt from String or double', () {
      final msgString = MessageModel.fromMap({
        'senderId': 'user_a',
        'senderName': 'Alice',
        'type': 'text',
        'body': 'Hello',
        'clientCreatedAt': '1700000000000',
      }, 'temp_str');
      expect(msgString.clientCreatedAt, equals(1700000000000));

      final msgDouble = MessageModel.fromMap({
        'senderId': 'user_a',
        'senderName': 'Alice',
        'type': 'text',
        'body': 'Hello double',
        'clientCreatedAt': 1700000000000.0,
      }, 'temp_double');
      expect(msgDouble.clientCreatedAt, equals(1700000000000));
    });

    test('toMap includes clientCreatedAt for optimistic reconciliation', () {
      final msg = MessageModel(
        id: 'msg_1',
        senderId: 'user_a',
        senderName: 'Alice',
        type: 'text',
        body: 'Optimistic test',
        createdAt: DateTime.now(),
        clientCreatedAt: 1712345678901,
      );

      final map = msg.toMap();
      expect(map['clientCreatedAt'], equals(1712345678901));
    });
  });

  group('AppUser connection normalization and cross-schema compatibility', () {
    test('unifies connections, friendIds, contacts, and connectedUsers into connections set', () {
      final user = AppUser.fromMap({
        'email': 'test@example.com',
        'displayName': 'Test User',
        'username': 'testuser',
        'connections': ['conn_1', 'conn_2'],
        'friendIds': ['friend_3', 'conn_1'], // overlap conn_1
        'contacts': ['contact_4'],
        'connectedUsers': ['connected_5'],
      }, 'user_test_1');

      expect(user.connections, containsAll(['conn_1', 'conn_2', 'friend_3', 'contact_4', 'connected_5']));
      expect(user.connections.length, equals(5));
      expect(user.hasContact('conn_1'), isTrue);
      expect(user.hasContact('friend_3'), isTrue);
      expect(user.hasContact('contact_4'), isTrue);
      expect(user.hasContact('connected_5'), isTrue);
      expect(user.hasContact('unknown_user'), isFalse);
    });

    test('handles empty or missing connection lists gracefully without throwing', () {
      final user = AppUser.fromMap({
        'email': 'empty@example.com',
        'displayName': 'Empty Connections',
      }, 'user_test_2');

      expect(user.connections, isEmpty);
      expect(user.hasContact('someone'), isFalse);
    });
  });

  group('ConnectionRequestModel metadata serialization', () {
    test('serializes and deserializes sender profile metadata', () {
      final req = ConnectionRequestModel.fromMap({
        'senderId': 'sender_123456',
        'receiverId': 'receiver_789',
        'status': 'pending',
        'senderName': 'Jane Doe',
        'senderUsername': 'janedoe',
        'senderPhotoUrl': 'https://example.com/photo.jpg',
        'senderBio': 'Flutter & Firebase dev',
      }, 'req_abc');

      expect(req.senderName, equals('Jane Doe'));
      expect(req.senderUsername, equals('janedoe'));
      expect(req.senderPhotoUrl, equals('https://example.com/photo.jpg'));
      expect(req.senderBio, equals('Flutter & Firebase dev'));

      final map = req.toMap();
      expect(map['senderName'], equals('Jane Doe'));
      expect(map['senderUsername'], equals('janedoe'));
      expect(map['senderPhotoUrl'], equals('https://example.com/photo.jpg'));
      expect(map['senderBio'], equals('Flutter & Firebase dev'));
    });

    test('handles null sender profile fields without crash', () {
      final req = ConnectionRequestModel.fromMap({
        'senderId': 's1',
        'receiverId': 'r2',
        'status': 'pending',
      }, 'req_bare');

      expect(req.senderName, isNull);
      expect(req.senderUsername, isNull);
      expect(req.senderPhotoUrl, isNull);
      expect(req.senderBio, isNull);
    });
  });

  group('ChatService deterministic chat ID resolution', () {
    test('resolves direct chat ID deterministically regardless of participant order', () {
      final id1 = ChatService.resolveChatId('direct_userB_userA');
      final id2 = ChatService.resolveChatId('direct_userA_userB');
      expect(id1, equals('direct_userA_userB'));
      expect(id2, equals('direct_userA_userB'));
      expect(id1, equals(id2));
    });

    test('passes non-direct chat IDs through untouched', () {
      final groupChat = ChatService.resolveChatId('group_engineering_team_123');
      expect(groupChat, equals('group_engineering_team_123'));
    });
  });
}
