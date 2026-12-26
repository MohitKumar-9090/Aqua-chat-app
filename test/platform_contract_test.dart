import 'package:flutter_test/flutter_test.dart';
import 'package:aquachat_flutter/models/message_model.dart';
import 'package:aquachat_flutter/models/chat_model.dart';

void main() {
  test('a sender acknowledgement is not a delivery or peer read', () {
    final raw = {
      'senderId': 'alice',
      'seenBy': ['alice'],
      'deliveredTo': ['alice'],
      'status': 'sent',
    };
    final message = MessageModel.fromMap(raw, 'm');
    expect(message.seen, isFalse);
    expect(message.delivered, isFalse);
    expect(message.status, 'sent');
    final seen = MessageModel.fromMap({
      ...raw,
      'seenBy': ['alice', 'bob'],
    }, 'm');
    expect(seen.status, 'seen');
    expect(seen.seen, isTrue);
  });
  test('web tombstones are excluded from exports', () {
    final msg = MessageModel.fromMap({
      'deletedForEveryone': true,
      'type': 'text',
    }, 'm');
    expect(msg.isExportable, isFalse);
    expect(msg.toMap()['deletedForEveryone'], isTrue);
  });
  test('web group metadata is readable by mobile', () {
    final chat = ChatModel.fromMap({
      'type': 'group',
      'name': 'Lake',
      'adminIds': ['a'],
      'createdBy': 'a',
      'avatarUrl': 'image',
      'participantIds': ['a', 'b'],
    }, 'g');
    expect(chat.title, 'Lake');
    expect(chat.admins, ['a']);
    expect(chat.participants, ['a', 'b']);
    expect(chat.creatorId, 'a');
    expect(chat.groupIcon, 'image');
  });
}
