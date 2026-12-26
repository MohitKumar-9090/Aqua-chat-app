import 'package:qr/qr.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'saved_messages_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../services/chat_service.dart';
import '../../services/cloudinary_service.dart';
import '../../models/user_model.dart';
import '../../models/chat_model.dart';
import 'chat_detail_screen.dart';

class GroupInfoScreen extends StatefulWidget {
  final String chatId;

  const GroupInfoScreen({super.key, required this.chatId});

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _isUpdatingIcon = false;
  String _addMemberSearch = '';

  Future<void> _updateGroupIcon(ChatModel chat) async {
    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 500,
        maxHeight: 500,
        imageQuality: 85,
      );
      if (image == null) return;

      setState(() => _isUpdatingIcon = true);

      final cloudinary = Provider.of<CloudinaryService>(context, listen: false);
      AppLogger.debug(
        "[GroupInfoScreen] Uploading new group icon to Cloudinary...",
      );
      final url = await cloudinary.uploadFile(
        File(image.path),
        resourceType: 'image',
      );

      if (url != null) {
        await FirebaseFirestore.instance
            .collection('chats')
            .doc(widget.chatId)
            .update({'avatarUrl': url, 'groupIcon': url});
        AppLogger.debug("[GroupInfoScreen] Group icon updated successfully");
      }
    } catch (e) {
      AppLogger.error("[GroupInfoScreen] Error updating group icon: $e");
    } finally {
      setState(() => _isUpdatingIcon = false);
    }
  }

  Future<void> _editGroupNameAndDesc(ChatModel chat) async {
    final nameController = TextEditingController(text: chat.title);
    final descController = TextEditingController(text: chat.description);

    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Group Details'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Group Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descController,
              maxLength: 200,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final desc = descController.text.trim();
              if (name.isEmpty) return;

              Navigator.pop(context);
              await FirebaseFirestore.instance
                  .collection('chats')
                  .doc(widget.chatId)
                  .update({'name': name, 'title': name, 'description': desc});
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleAdmin(
    ChatModel chat,
    String userUid,
    bool makeAdmin,
  ) async {
    final List<String> admins = List<String>.from(chat.admins);
    if (makeAdmin) {
      admins.add(userUid);
    } else {
      admins.remove(userUid);
    }

    await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .update({'adminIds': admins, 'admins': admins});
  }

  Future<void> _removeMember(ChatModel chat, String userUid) async {
    final List<String> participants = List<String>.from(chat.participantIds);
    final List<String> admins = List<String>.from(chat.admins);

    participants.remove(userUid);
    admins.remove(userUid);

    await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .update({
          'participantIds': participants,
          'participants': participants,
          'adminIds': admins,
          'admins': admins,
        });
  }

  Future<void> _addMember(ChatModel chat, String userUid) async {
    final List<String> participants = List<String>.from(chat.participantIds);
    if (participants.contains(userUid)) return;

    participants.add(userUid);

    await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .update({
          'participantIds': participants,
          'participants': participants,
          'unreadCounts.$userUid': 0,
        });
  }

  void _showAddMemberDialog(ChatModel chat, FirestoreService firestoreService) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          final authProvider = Provider.of<AuthProvider>(
            context,
            listen: false,
          );
          return Container(
            padding: EdgeInsets.only(
              left: kDefaultPadding,
              right: kDefaultPadding,
              top: kDefaultPadding,
              bottom:
                  MediaQuery.of(context).viewInsets.bottom + kDefaultPadding,
            ),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(30),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Add Member',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: (val) {
                    setModalState(() {
                      _addMemberSearch = val.trim().toLowerCase();
                    });
                  },
                  decoration: const InputDecoration(
                    hintText: 'Search connections...',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 15),
                SizedBox(
                  height: 250,
                  child: StreamBuilder<List<AppUser>>(
                    stream: firestoreService.getConnections(
                      authProvider.appUser?.friendIds ?? [],
                    ),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }

                      final connections = snapshot.data ?? [];
                      // Filter out users already in the group
                      final available = connections.where((user) {
                        return !chat.participantIds.contains(user.uid) &&
                            ((user.displayName ?? '').toLowerCase().contains(
                                  _addMemberSearch,
                                ) ||
                                user.email.toLowerCase().contains(
                                  _addMemberSearch,
                                ));
                      }).toList();

                      if (available.isEmpty) {
                        return const Center(
                          child: Text('No connections available to add'),
                        );
                      }

                      return ListView.builder(
                        itemCount: available.length,
                        itemBuilder: (context, index) {
                          final user = available[index];
                          return ListTile(
                            leading: UserAvatar(
                              radius: 18,
                              imageUrl: user.photoUrl,
                              name: user.displayName,
                            ),
                            title: Text(
                              user.displayName ?? 'User',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            trailing: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: kPrimaryColor,
                              ),
                              onPressed: () async {
                                Navigator.pop(context);
                                await _addMember(chat, user.uid);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Added ${user.displayName ?? 'user'}',
                                    ),
                                  ),
                                );
                              },
                              child: const Text(
                                'Add',
                                style: TextStyle(color: Colors.white),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showInviteLinkAndQRCode(ChatModel chat) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final invite = FirebaseFirestore.instance.collection('groupInvites').doc();
    try {
      await invite.set({
        'chatId': chat.id,
        'name': chat.title,
        'createdBy': uid,
        'expiresAt': Timestamp.fromDate(
          DateTime.now().add(const Duration(hours: 24)),
        ),
      });
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not create the invitation.')),
        );
      return;
    }
    if (!mounted) return;
    final url = 'https://aqua-chat-client.vercel.app/#join=${invite.id}';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Invite to group'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size.square(210),
                painter: _InviteQr(url),
              ),
              const SizedBox(height: 12),
              const Text(
                'Anyone with this link can join in the next 24 hours and read group history.',
              ),
              const SizedBox(height: 12),
              SelectableText(url, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Copy link'),
          ),
        ],
      ),
    );
  }

  void _showMemberActionSheet(
    ChatModel chat,
    AppUser member,
    String currentUid,
  ) {
    final isMe = member.uid == currentUid;
    final isMemberAdmin = chat.admins.contains(member.uid);
    final isSelfAdmin = chat.admins.contains(currentUid);
    final isCreator = chat.creatorId == member.uid;

    if (isMe) return; // Can't perform actions on self from this menu

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            if (isSelfAdmin && !isCreator) ...[
              ListTile(
                leading: Icon(
                  isMemberAdmin
                      ? Icons.admin_panel_settings_outlined
                      : Icons.admin_panel_settings,
                  color: kPrimaryColor,
                ),
                title: Text(
                  isMemberAdmin ? 'Dismiss as Admin' : 'Make Group Admin',
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await _toggleAdmin(chat, member.uid, !isMemberAdmin);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        isMemberAdmin
                            ? 'Dismissed admin rights'
                            : 'Promoted to Admin',
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.remove_circle_outline,
                  color: kErrorColor,
                ),
                title: const Text(
                  'Remove from Group',
                  style: TextStyle(color: kErrorColor),
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await _removeMember(chat, member.uid);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Removed ${member.displayName ?? 'member'} from group',
                      ),
                    ),
                  );
                },
              ),
            ],
            ListTile(
              leading: const Icon(Icons.message_outlined),
              title: Text('Message ${member.displayName ?? 'User'}'),
              onTap: () async {
                Navigator.pop(context);
                Navigator.pop(context); // Close Info Screen too
                final chatService = Provider.of<ChatService>(
                  context,
                  listen: false,
                );
                final directChatId = await chatService.getOrCreateDirectChat(
                  currentUid,
                  member.uid,
                  member.displayName ?? 'User',
                );
                if (mounted) {
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      settings: RouteSettings(
                        name: 'chat_detail_$directChatId',
                      ),
                      builder: (_) => ChatDetailScreen(
                        key: ValueKey('chat_${directChatId}_${member.uid}'),
                        chatId: directChatId,
                        otherParticipant: member,
                      ),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final firestoreService = Provider.of<FirestoreService>(context);
    final currentUid = authProvider.appUser?.uid ?? '';

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .snapshots(),
      builder: (context, chatSnapshot) {
        if (!chatSnapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final chatData =
            chatSnapshot.data!.data() as Map<String, dynamic>? ?? {};
        final chatModel = ChatModel.fromMap(chatData, chatSnapshot.data!.id);

        final title = chatModel.title;
        final description = chatModel.description ?? 'No group description';
        final iconUrl = chatModel.groupIcon;
        final isSelfAdmin = chatModel.admins.contains(currentUid);

        return Scaffold(
          appBar: AppBar(
            flexibleSpace: AppTheme.appBarGlass(context),
            title: const Text('Group Info'),
            actions: [
              if (isSelfAdmin)
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editGroupNameAndDesc(chatModel),
                ),
            ],
          ),
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Group Info Header Card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 30,
                    horizontal: 20,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.02),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: isSelfAdmin
                            ? () => _updateGroupIcon(chatModel)
                            : null,
                        child: Stack(
                          children: _isUpdatingIcon
                              ? [
                                  CircleAvatar(
                                    radius: 50,
                                    backgroundColor:
                                        Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? const Color(0xFF161B22)
                                        : Colors.grey[200],
                                    child: const CircularProgressIndicator(),
                                  ),
                                ]
                              : [
                                  UserAvatar(
                                    radius: 50,
                                    imageUrl: iconUrl,
                                    name: chatModel.title,
                                  ),
                                  if (isSelfAdmin)
                                    const Positioned(
                                      bottom: 0,
                                      right: 0,
                                      child: CircleAvatar(
                                        radius: 16,
                                        backgroundColor: kPrimaryColor,
                                        child: Icon(
                                          Icons.camera_alt,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                ],
                        ),
                      ),
                      const SizedBox(height: 15),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Group • ${chatModel.participantIds.length} members',
                        style: const TextStyle(
                          color: kTextSecondaryColor,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 15),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          description,
                          style: const TextStyle(
                            fontSize: 14,
                            fontStyle: FontStyle.italic,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 15),

                // Group history
                Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.star_outline,
                          color: Colors.amber,
                        ),
                        title: const Text('Starred Messages'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                SavedMessagesScreen(chatId: widget.chatId),
                          ),
                        ),
                      ),
                      const Divider(height: 1, indent: 60),
                      ListTile(
                        leading: const Icon(
                          Icons.image_outlined,
                          color: Colors.blue,
                        ),
                        title: const Text('Media, Links, and Docs'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SavedMessagesScreen(
                              chatId: widget.chatId,
                              media: true,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 15),

                // Admin Controls & Settings Lock Card
                if (isSelfAdmin) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kDefaultPadding,
                    ),
                    child: Text(
                      'Admin Controls'.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: kPrimaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    color: Theme.of(context).colorScheme.surface,
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: const Text(
                            'Only Admins Can Send Messages',
                            style: TextStyle(fontSize: 14),
                          ),
                          value: chatModel.messagesRestricted,
                          activeColor: kPrimaryColor,
                          onChanged: (val) async {
                            await FirebaseFirestore.instance
                                .collection('chats')
                                .doc(widget.chatId)
                                .update({'messagesRestricted': val});
                          },
                        ),
                        const Divider(height: 1, indent: 20),
                        SwitchListTile(
                          title: const Text(
                            'Only Admins Can Edit Info',
                            style: TextStyle(fontSize: 14),
                          ),
                          value: chatModel.settingsLocked,
                          activeColor: kPrimaryColor,
                          onChanged: (val) async {
                            await FirebaseFirestore.instance
                                .collection('chats')
                                .doc(widget.chatId)
                                .update({'settingsLocked': val});
                          },
                        ),
                        const Divider(height: 1, indent: 20),
                        SwitchListTile(
                          title: const Text(
                            'Join Approval Required',
                            style: TextStyle(fontSize: 14),
                          ),
                          value: chatModel.joinApprovalRequired,
                          activeColor: kPrimaryColor,
                          onChanged: (val) async {
                            await FirebaseFirestore.instance
                                .collection('chats')
                                .doc(widget.chatId)
                                .update({'joinApprovalRequired': val});
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 15),
                ],

                // Members List Card
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kDefaultPadding,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${chatModel.participantIds.length} Members'
                            .toUpperCase(),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: kTextSecondaryColor,
                        ),
                      ),
                      if (isSelfAdmin)
                        TextButton.icon(
                          icon: const Icon(Icons.person_add_outlined, size: 16),
                          label: const Text('Add'),
                          onPressed: () =>
                              _showAddMemberDialog(chatModel, firestoreService),
                        ),
                    ],
                  ),
                ),
                Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    children: [
                      if (isSelfAdmin)
                        ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: kPrimaryColor,
                            child: Icon(Icons.link, color: Colors.white),
                          ),
                          title: const Text(
                            'Invite via Link / QR Code',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: kPrimaryColor,
                            ),
                          ),
                          onTap: () => _showInviteLinkAndQRCode(chatModel),
                        ),
                      const Divider(height: 1, indent: 60),
                      StreamBuilder<List<AppUser>>(
                        stream: firestoreService.getConnections(
                          chatModel.participantIds,
                        ),
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Padding(
                              padding: EdgeInsets.all(20.0),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }

                          final members = snapshot.data ?? [];
                          // Sort so creator/admins are at top
                          members.sort((a, b) {
                            final aAdmin = chatModel.admins.contains(a.uid);
                            final bAdmin = chatModel.admins.contains(b.uid);
                            if (aAdmin && !bAdmin) return -1;
                            if (!aAdmin && bAdmin) return 1;
                            return 0;
                          });

                          return ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: members.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1, indent: 70),
                            itemBuilder: (context, index) {
                              final member = members[index];
                              final isMemberAdmin = chatModel.admins.contains(
                                member.uid,
                              );
                              final isCreator =
                                  chatModel.creatorId == member.uid;

                              return ListTile(
                                onTap: () => _showMemberActionSheet(
                                  chatModel,
                                  member,
                                  currentUid,
                                ),
                                leading: UserAvatar(
                                  radius: 20,
                                  imageUrl: member.photoUrl,
                                  name: member.displayName,
                                  showStatus: true,
                                  isOnline: member.isOnline,
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        member.uid == currentUid
                                            ? 'You'
                                            : (member.displayName ?? 'User'),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (isCreator)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.green[50],
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: const Text(
                                          'Creator',
                                          style: TextStyle(
                                            color: Colors.green,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      )
                                    else if (isMemberAdmin)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.blue[50],
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: const Text(
                                          'Admin',
                                          style: TextStyle(
                                            color: Colors.blue,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                subtitle: Text(
                                  member.isOnline ? 'Online' : 'Offline',
                                  style: TextStyle(
                                    color: member.isOnline
                                        ? Colors.green
                                        : kTextSecondaryColor,
                                    fontSize: 12,
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: ListTile(
                    leading: Icon(
                      chatModel.participantIds.contains(currentUid)
                          ? Icons.exit_to_app
                          : Icons.add_circle_outline,
                      color: chatModel.participantIds.contains(currentUid)
                          ? kErrorColor
                          : kPrimaryColor,
                    ),
                    title: Text(
                      chatModel.participantIds.contains(currentUid)
                          ? 'Exit Group'
                          : 'Join Group',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: chatModel.participantIds.contains(currentUid)
                            ? kErrorColor
                            : kPrimaryColor,
                      ),
                    ),
                    onTap: () async {
                      final chatService = Provider.of<ChatService>(
                        context,
                        listen: false,
                      );
                      if (chatModel.participantIds.contains(currentUid)) {
                        showDialog(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Exit Group?'),
                            content: const Text(
                              'Are you sure you want to leave this group chat?',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  Navigator.pop(context);
                                  await chatService.leaveGroupChat(
                                    widget.chatId,
                                    currentUid,
                                  );
                                  if (mounted) {
                                    Navigator.pop(context);
                                    Navigator.pop(context);
                                  }
                                },
                                child: const Text(
                                  'Exit',
                                  style: TextStyle(color: kErrorColor),
                                ),
                              ),
                            ],
                          ),
                        );
                      } else {
                        await chatService.joinGroupChat(
                          widget.chatId,
                          currentUid,
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Joined Group Chat!')),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(height: 30),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _InviteQr extends CustomPainter {
  final String value;
  _InviteQr(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final code = QrImage(
      QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final unit = size.shortestSide / (code.moduleCount + 8);
    final paint = Paint()
      ..isAntiAlias = false
      ..color = Colors.white;
    canvas.drawRect(Offset.zero & size, paint);
    paint.color = Colors.black;
    for (int y = 0; y < code.moduleCount; y++) {
      for (int x = 0; x < code.moduleCount; x++) {
        if (code.isDark(y, x))
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit),
            paint,
          );
      }
    }
  }

  @override
  bool shouldRepaint(_InviteQr oldDelegate) => oldDelegate.value != value;
}
