import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/message_model.dart';

DocumentReference<Map<String, dynamic>> _preferences(String chatId) {
  final uid = FirebaseAuth.instance.currentUser!.uid;
  return FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('preferences')
      .doc(chatId);
}

Future<bool> toggleStar(String chatId, String messageId) async {
  final ref = _preferences(chatId);
  return FirebaseFirestore.instance.runTransaction((tx) async {
    final ids = (await tx.get(ref)).data()?['starred'] as List? ?? [];
    final remove = ids.contains(messageId);
    tx.set(ref, {
      'starred': remove
          ? FieldValue.arrayRemove([messageId])
          : FieldValue.arrayUnion([messageId]),
    }, SetOptions(merge: true));
    return !remove;
  });
}

class SavedMessagesScreen extends StatefulWidget {
  const SavedMessagesScreen({
    super.key,
    required this.chatId,
    this.media = false,
  });
  final String chatId;
  final bool media;

  @override
  State<SavedMessagesScreen> createState() => _SavedMessagesState();
}

class _SavedMessagesState extends State<SavedMessagesScreen> {
  final _items = <MessageModel>[];
  DocumentSnapshot? _cursor;
  bool _more = true;
  bool _busy = false;
  bool _failed = false;
  List<String>? _stars;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_more || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final uid = FirebaseAuth.instance.currentUser!.uid;
      final messages = FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .collection('messages');
      final List<DocumentSnapshot<Map<String, dynamic>>> docs;
      if (widget.media) {
        var query = messages.orderBy('createdAt', descending: true).limit(50);
        if (_cursor != null) query = query.startAfterDocument(_cursor!);
        docs = (await query.get()).docs;
        if (docs.isNotEmpty) _cursor = docs.last;
        _more = docs.length == 50;
      } else {
        _stars ??= List<String>.from(
          (await _preferences(widget.chatId).get()).data()?['starred'] ?? [],
        ).reversed.toList();
        final page = _stars!.skip(_offset).take(25).toList();
        docs = page.isEmpty
            ? []
            : (await messages.where(FieldPath.documentId, whereIn: page).get())
                  .docs;
        _offset += page.length;
        _more = _offset < _stars!.length;
      }
      for (final doc in docs) {
        if (!doc.exists) continue;
        final item = MessageModel.fromMap(doc.data()!, doc.id);
        if (!item.isExportable || !item.isVisibleTo(uid)) continue;
        if (widget.media && _link(item) == null) continue;
        _items.add(item);
      }
      _items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  Uri? _link(MessageModel item) {
    final value = item.mediaUrl?.isNotEmpty == true
        ? item.mediaUrl
        : RegExp(r'https://[^\s]+').firstMatch(item.body)?.group(0);
    final uri = Uri.tryParse(value ?? '');
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? uri
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.media ? 'Media, links and documents' : 'Starred messages',
        ),
      ),
      body: ListView.builder(
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == _items.length) {
            if (_busy) return const Center(child: CircularProgressIndicator());
            if (_more || _failed)
              return TextButton(
                onPressed: _load,
                child: Text(
                  _failed ? 'Unable to load. Retry' : 'Load older messages',
                ),
              );
            if (_items.isEmpty)
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No messages to show')),
              );
            return const SizedBox.shrink();
          }
          final item = _items[index];
          final url = _link(item);
          return ListTile(
            title: Text(item.senderName),
            subtitle: SelectableText(
              item.body.isNotEmpty
                  ? item.body
                  : (item.fileName?.isNotEmpty == true
                        ? item.fileName!
                        : item.type),
            ),
            leading: url == null
                ? null
                : IconButton(
                    tooltip: 'Open link',
                    icon: const Icon(Icons.open_in_new),
                    onPressed: () async {
                      try {
                        if (await launchUrl(
                          url,
                          mode: LaunchMode.externalApplication,
                        ))
                          return;
                      } catch (_) {}
                      if (context.mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Could not open link.')),
                        );
                    },
                  ),
            trailing: widget.media
                ? null
                : IconButton(
                    tooltip: 'Remove star',
                    icon: const Icon(Icons.star, color: Colors.amber),
                    onPressed: () async {
                      try {
                        await _preferences(widget.chatId).update({
                          'starred': FieldValue.arrayRemove([item.id]),
                        });
                        if (mounted) setState(() => _items.remove(item));
                      } catch (_) {
                        if (context.mounted)
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Could not remove star.'),
                            ),
                          );
                      }
                    },
                  ),
          );
        },
      ),
    );
  }
}
