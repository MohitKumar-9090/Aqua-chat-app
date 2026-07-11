import 'package:cloud_firestore/cloud_firestore.dart';

DateTime? _parseDateTime(dynamic value) {
  if (value == null) return null;
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  return null;
}

class MessageModel {
  final String id;
  final String senderId;
  final String senderName;
  final String type;
  final String body;
  final String? mediaUrl;
  final String? fileName;
  final DateTime createdAt;
  final int? clientCreatedAt;
  final bool isDeleted;
  final String? deletedBy;
  final DateTime? deletedAt;
  final List<String> deletedFor;

  // Read Receipts (Production Schema)
  final bool sent;
  final bool delivered;
  final bool seen;
  final String status;
  final DateTime? sentAt;
  final List<String> deliveredTo;
  final List<String> seenBy;
  final List<String> readBy;
  final DateTime? deliveredAt;
  final DateTime? seenAt;

  // Replied message meta
  final String? replyToId;
  final String? replyToBody;
  final String? replyToName;
  final String? replyToType;

  // Reactions map (uid -> emoji)
  final Map<String, String> reactions;

  MessageModel({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.type,
    required this.body,
    this.mediaUrl,
    this.fileName,
    required this.createdAt,
    this.clientCreatedAt,
    this.isDeleted = false,
    this.deletedBy,
    this.deletedAt,
    this.deletedFor = const [],
    this.sent = true,
    this.delivered = false,
    this.seen = false,
    this.status = 'sent',
    this.sentAt,
    this.deliveredTo = const [],
    this.seenBy = const [],
    this.readBy = const [],
    this.deliveredAt,
    this.seenAt,
    this.replyToId,
    this.replyToBody,
    this.replyToName,
    this.replyToType,
    this.reactions = const {},
  });

  factory MessageModel.fromMap(
    Map<String, dynamic> data,
    String id, {
    bool? sentOverride,
  }) {
    return MessageModel(
      id: id,
      senderId: data['senderId'] ?? '',
      senderName: data['senderName'] ?? '',
      type: data['type'] ?? 'text',
      body: data['body'] ?? '',
      mediaUrl: data['mediaUrl'],
      fileName: data['fileName'],
      createdAt: (data['createdAt'] is Timestamp)
          ? (data['createdAt'] as Timestamp).toDate()
          : (data['createdAt'] is String
                ? DateTime.parse(data['createdAt'])
                : DateTime.now()),
      clientCreatedAt: data['clientCreatedAt'],
      isDeleted: data['isDeleted'] == true || data['type'] == 'deleted',
      deletedBy: data['deletedBy'],
      deletedAt: _parseDateTime(data['deletedAt']),
      deletedFor: List<String>.from(data['deletedFor'] ?? []),
      sent: sentOverride ?? data['sent'] ?? true,
      status: data['status']?.toString() ?? _deriveStatus(data),
      sentAt: _parseDateTime(data['sentAt']),
      delivered:
          data['delivered'] == true ||
          (data['deliveredTo'] is List && (data['deliveredTo'] as List).isNotEmpty),
      seen:
          data['seen'] == true ||
          (data['seenBy'] is List && (data['seenBy'] as List).isNotEmpty) ||
          (data['readBy'] is List && (data['readBy'] as List).isNotEmpty),
      deliveredTo: List<String>.from(data['deliveredTo'] ?? []),
      seenBy: List<String>.from(data['seenBy'] ?? []),
      readBy: List<String>.from(data['readBy'] ?? []),
      deliveredAt: _parseDateTime(data['deliveredAt']),
      seenAt: _parseDateTime(data['seenAt']),
      replyToId: data['replyToId'] ?? (data['replyTo'] is Map ? data['replyTo']['messageId'] : null),
      replyToBody: data['replyToBody'] ?? (data['replyTo'] is Map ? data['replyTo']['body'] : null),
      replyToName: data['replyToName'] ?? (data['replyTo'] is Map ? data['replyTo']['senderName'] : null),
      replyToType: data['replyToType'] ?? (data['replyTo'] is Map ? data['replyTo']['type'] : null),
      reactions: Map<String, String>.from(data['reactions'] ?? {}),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'senderId': senderId,
      'senderName': senderName,
      'type': type,
      'body': body,
      'mediaUrl': mediaUrl ?? '',
      'fileName': fileName ?? '',
      'createdAt': Timestamp.fromDate(createdAt),
      'clientCreatedAt':
          clientCreatedAt ?? DateTime.now().millisecondsSinceEpoch,
      'isDeleted': isDeleted,
      'deletedBy': deletedBy,
      'deletedAt': deletedAt != null ? Timestamp.fromDate(deletedAt!) : null,
      'deletedFor': deletedFor,
      'sent': sent,
      'status': status,
      'sentAt': sentAt != null ? Timestamp.fromDate(sentAt!) : null,
      'delivered': delivered,
      'seen': seen,
      'deliveredTo': deliveredTo,
      'seenBy': seenBy,
      'readBy': readBy,
      'deliveredAt': deliveredAt != null
          ? Timestamp.fromDate(deliveredAt!)
          : null,
      'seenAt': seenAt != null ? Timestamp.fromDate(seenAt!) : null,
      'replyToId': replyToId,
      'replyToBody': replyToBody,
      'replyToName': replyToName,
      'replyToType': replyToType,
      'replyTo': replyToId != null ? {
        'messageId': replyToId,
        'senderId': '',
        'senderName': replyToName ?? '',
        'type': replyToType ?? 'text',
        'body': replyToBody ?? '',
      } : null,
      'reactions': reactions,
    };
  }

  bool isVisibleTo(String uid) {
    return !deletedFor.contains(uid);
  }

  bool get isExportable {
    return !isDeleted && type != 'deleted';
  }

  bool get hasTextContent {
    return body.trim().isNotEmpty;
  }
}

String _deriveStatus(Map<String, dynamic> data) {
  final seenBy = data['seenBy'];
  final readBy = data['readBy'];
  final deliveredTo = data['deliveredTo'];
  if (data['seen'] == true ||
      (seenBy is List && seenBy.isNotEmpty) ||
      (readBy is List && readBy.isNotEmpty)) {
    return 'seen';
  }
  if (data['delivered'] == true ||
      (deliveredTo is List && deliveredTo.isNotEmpty)) {
    return 'delivered';
  }
  return 'sent';
}
