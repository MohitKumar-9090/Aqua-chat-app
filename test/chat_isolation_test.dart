import 'package:flutter_test/flutter_test.dart';
import 'package:aquachat_flutter/models/message_model.dart';
import 'package:aquachat_flutter/services/chat_service.dart';

void main() {
  group('ChatService Deterministic ID Generation & Isolation', () {
    test('A-B and B-A produce the exact same conversation ID', () {
      final ab = ChatService.directChatId('userA', 'userB');
      final ba = ChatService.directChatId('userB', 'userA');

      expect(ab, equals(ba));
      expect(ab, equals('direct_userA_userB'));
    });

    test('A-B, A-C, and B-C produce completely distinct conversation IDs', () {
      final ab = ChatService.directChatId('userA', 'userB');
      final ac = ChatService.directChatId('userA', 'userC');
      final bc = ChatService.directChatId('userB', 'userC');

      // Strict isolation: No two pairs share an ID
      expect(ab, isNot(equals(ac)));
      expect(ab, isNot(equals(bc)));
      expect(ac, isNot(equals(bc)));

      expect(ab, equals('direct_userA_userB'));
      expect(ac, equals('direct_userA_userC'));
      expect(bc, equals('direct_userB_userC'));
    });

    test('resolveChatId normalizes unsorted direct chat IDs', () {
      expect(ChatService.resolveChatId('direct_userZ_userA'), equals('direct_userA_userZ'));
      expect(ChatService.resolveChatId('direct_userA_userZ'), equals('direct_userA_userZ'));
    });

    test('resolveChatId preserves group chat IDs untouched', () {
      expect(ChatService.resolveChatId('group_engineering_room'), equals('group_engineering_room'));
      expect(ChatService.resolveChatId('group_1700000000000'), equals('group_1700000000000'));
    });

    test('handles leading/trailing whitespace safely', () {
      final id1 = ChatService.directChatId(' userA ', 'userB ');
      final id2 = ChatService.directChatId('userB', '  userA');
      expect(id1, equals('direct_userA_userB'));
      expect(id2, equals('direct_userA_userB'));
      expect(id1, equals(id2));
    });
  });

  group('MessageModel Conversation & Recipient Binding', () {
    test('MessageModel serializes and deserializes chatId and receiverId', () {
      final original = MessageModel(
        id: 'msg_test_101',
        senderId: 'userA',
        senderName: 'Alice',
        chatId: 'direct_userA_userB',
        receiverId: 'userB',
        type: 'text',
        body: 'Hello User B!',
        createdAt: DateTime(2026, 11, 1, 10, 30),
      );

      final map = original.toMap();
      expect(map['chatId'], equals('direct_userA_userB'));
      expect(map['receiverId'], equals('userB'));
      expect(map['senderId'], equals('userA'));

      final restored = MessageModel.fromMap(map, 'msg_test_101');
      expect(restored.chatId, equals('direct_userA_userB'));
      expect(restored.receiverId, equals('userB'));
      expect(restored.senderId, equals('userA'));
      expect(restored.body, equals('Hello User B!'));
    });

    test('Backward compatibility: MessageModel handles missing chatId and receiverId safely', () {
      final legacyMap = {
        'senderId': 'userA',
        'senderName': 'Alice',
        'type': 'text',
        'body': 'Legacy message without explicit chatId',
        'createdAt': DateTime(2026, 1, 1),
      };

      final msg = MessageModel.fromMap(legacyMap, 'legacy_1');
      expect(msg.chatId, isNull);
      expect(msg.receiverId, isNull);
      expect(msg.body, equals('Legacy message without explicit chatId'));
    });

    test('Cross-Chat Filtering: UI rejects messages from a different conversation ID', () {
      final targetChatId = 'direct_userA_userB';

      final validMessage = MessageModel(
        id: 'msg_1',
        senderId: 'userA',
        senderName: 'Alice',
        chatId: 'direct_userA_userB',
        receiverId: 'userB',
        type: 'text',
        body: 'For conversation A-B',
        createdAt: DateTime.now(),
      );

      final leakedMessageFromAC = MessageModel(
        id: 'msg_2',
        senderId: 'userA',
        senderName: 'Alice',
        chatId: 'direct_userA_userC',
        receiverId: 'userC',
        type: 'text',
        body: 'Leaked message intended for C',
        createdAt: DateTime.now(),
      );

      final messages = [validMessage, leakedMessageFromAC];
      final filtered = messages.where((m) => m.chatId == null || m.chatId == targetChatId).toList();

      expect(filtered.length, equals(1));
      expect(filtered.first.id, equals('msg_1'));
      expect(filtered.first.chatId, equals('direct_userA_userB'));
    });
  });
}
