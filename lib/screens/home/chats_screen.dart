import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../widgets/user_avatar.dart';
import '../../providers/auth_provider.dart';
import '../../services/chat_service.dart';
import '../../services/status_service.dart';
import '../../services/notification_service.dart';
import '../../utils/logger.dart';
import '../../services/firestore_service.dart';
import '../../models/user_model.dart';
import '../../models/chat_model.dart';
import '../../models/status_model.dart';
import '../../widgets/dialogs/new_group_dialog.dart';
import '../../widgets/dialogs/new_status_dialog.dart';
import '../../widgets/dialogs/connection_requests_dialog.dart';
import '../settings/settings_screen.dart';
import 'chat_detail_screen.dart';
import 'status_viewer_screen.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen>
    with AutomaticKeepAliveClientMixin {
  final _stopwatch = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stopwatch.stop();
      AppLogger.debug("[PERF_PROFILE] Time taken to open ChatsScreen: ${_stopwatch.elapsedMilliseconds} ms");
    });
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final authProvider = Provider.of<AuthProvider>(context);
    final currentUser = authProvider.appUser;
    final chatService = Provider.of<ChatService>(context);
    final statusService = Provider.of<StatusService>(context);

    if (currentUser == null)
      return const Center(child: CircularProgressIndicator());

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Row(
          children: [
            GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
              child: UserAvatar(
                radius: 20,
                isOnline: true,
                showStatus: true,
                imageUrl: currentUser.photoUrl,
                name: currentUser.displayName,
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'AquaChat',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Text(
                  '@${currentUser.username ?? 'loading'}',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary(context).withOpacity(0.7),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_outlined),
            onPressed: () => showDialog(
              context: context,
              builder: (_) => const ConnectionRequestsDialog(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.group_outlined),
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => const NewGroupDialog(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () => authProvider.logout(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Horizontal Status Row
          StreamBuilder<List<StatusModel>>(
            stream: statusService.getStatuses(),
            builder: (context, snapshot) {
              final statuses = snapshot.data ?? [];
              return SizedBox(
                height: 100,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: kDefaultPadding,
                  ),
                  itemCount: statuses.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return GestureDetector(
                        onTap: () => showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: Colors.transparent,
                          builder: (_) => const NewStatusDialog(),
                        ),
                        child: _buildStatusItem(
                          'My status',
                          true,
                          currentUser.photoUrl,
                          currentUser.displayName,
                        ),
                      );
                    }
                    final status = statuses[index - 1];
                    return GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => StatusViewerScreen(
                            statuses: statuses,
                            initialIndex: index - 1,
                          ),
                        ),
                      ),
                      child: _buildStatusItem(
                        status.userName,
                        false,
                        status.userPhoto,
                        status.userName,
                      ),
                    );
                  },
                ),
              );
            },
          ),
          // Conversations List
          Expanded(
            child: StreamBuilder<List<ChatModel>>(
              stream: chatService.getChats(currentUser.uid),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(
                    child: Text(
                      'No conversations found',
                      style: TextStyle(color: kTextSecondaryColor),
                    ),
                  );
                }

                final rawChats = snapshot.data!;
                final Map<String, ChatModel> uniqueChats = {};
                for (final chat in rawChats) {
                  if (chat.type == 'direct') {
                    final otherUid = chat.participantIds.firstWhere(
                      (id) => id != currentUser.uid,
                      orElse: () => '',
                    );
                    if (otherUid.isNotEmpty) {
                      final existing = uniqueChats[otherUid];
                      if (existing == null) {
                        uniqueChats[otherUid] = chat;
                      } else {
                        final existingTime =
                            existing.lastMessageAt ??
                            DateTime.fromMillisecondsSinceEpoch(0);
                        final chatTime =
                            chat.lastMessageAt ??
                            DateTime.fromMillisecondsSinceEpoch(0);
                        if (chatTime.isAfter(existingTime)) {
                          uniqueChats[otherUid] = chat;
                        }
                      }
                    }
                  } else {
                    uniqueChats[chat.id] = chat;
                  }
                }
                final chats = uniqueChats.values.toList();
                chats.sort((a, b) {
                  final aTime =
                      a.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                  final bTime =
                      b.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                  return bTime.compareTo(aTime);
                });

                return ListView.separated(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  itemCount: chats.length,
                  separatorBuilder: (context, _) => Theme.of(context).brightness == Brightness.dark
                      ? const SizedBox(height: 4)
                      : const Divider(height: 1, indent: 80),
                  itemBuilder: (context, index) {
                    final chat = chats[index];

                    if (chat.type == 'group') {
                      return _GroupChatTile(
                        chat: chat,
                        currentUserUid: currentUser.uid,
                      );
                    }

                    final otherUid = chat.participantIds.firstWhere(
                      (id) => id != currentUser.uid,
                      orElse: () => '',
                    );

                    return _DirectChatTile(
                      chat: chat,
                      currentUserUid: currentUser.uid,
                      otherUid: otherUid,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusItem(
    String name,
    bool isMe,
    String? imageUrl,
    String? displayName,
  ) {
    return Padding(
      padding: const EdgeInsets.only(right: 20),
      child: Column(
        children: [
          Stack(
            children: [
              UserAvatar(
                radius: 30,
                imageUrl: imageUrl,
                name: displayName ?? name,
                showStatus: false,
              ),
              if (isMe)
                const Positioned(
                  bottom: 0,
                  right: 0,
                  child: CircleAvatar(
                    radius: 10,
                    backgroundColor: kPrimaryColor,
                    child: Icon(
                      Icons.add,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          SizedBox(
            width: 60,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupChatTile extends StatefulWidget {
  final ChatModel chat;
  final String currentUserUid;

  const _GroupChatTile({
    required this.chat,
    required this.currentUserUid,
  });

  @override
  State<_GroupChatTile> createState() => _GroupChatTileState();
}

class _GroupChatTileState extends State<_GroupChatTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final title = chat.title;
    final avatar = chat.groupIcon;
    final memberCount = chat.participantIds.length;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    final isActive = NotificationService.activeChatId == chat.id;

    final cardBgColor = isDark
        ? (isActive
            ? const Color(0x1F00C8FF)
            : (_isHovered ? const Color(0xFF161B22) : const Color(0xFF111827)))
        : (isActive
            ? kSecondaryColor
            : (_isHovered ? Colors.grey.shade50 : Colors.transparent));

    final borderRadius = BorderRadius.circular(16);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: isDark ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4) : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: isDark ? borderRadius : BorderRadius.zero,
          border: Border.all(
            color: isDark
                ? (isActive
                    ? const Color(0xFF00C8FF).withOpacity(0.3)
                    : (_isHovered
                        ? const Color(0xFF00C8FF).withOpacity(0.15)
                        : const Color(0x0FFFFFFF)))
                : Colors.transparent,
            width: 1,
          ),
          boxShadow: isDark
              ? [
                  BoxShadow(
                    color: isActive
                        ? const Color(0x2600C8FF)
                        : (_isHovered
                            ? const Color(0x1F00C8FF)
                            : Colors.transparent),
                    blurRadius: _isHovered ? 10 : 4,
                    offset: Offset(0, _isHovered ? 4 : 1),
                  )
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: isDark ? borderRadius : BorderRadius.zero,
          child: ListTile(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  settings: RouteSettings(name: 'chat_detail_${chat.id}'),
                  builder: (_) => ChatDetailScreen(
                    key: ValueKey('chat_${chat.id}'),
                    chatId: chat.id,
                    otherParticipant: AppUser(
                      uid: 'group_${chat.id}',
                      email: '',
                      displayName: title,
                      photoUrl: avatar,
                    ),
                  ),
                ),
              );
            },
            leading: UserAvatar(
              radius: 28,
              imageUrl: avatar,
              name: title,
              showStatus: false,
            ),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isDark ? const Color(0xFFFFFFFF) : kTextPrimaryColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '$memberCount members',
                  style: TextStyle(
                    color: isDark ? const Color(0xFF8B949E) : AppTheme.textSecondary(context),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            subtitle: Row(
              children: [
                Expanded(
                  child: Text(
                    chat.lastMessage ?? 'No messages yet',
                    style: TextStyle(
                      color: isDark ? const Color(0xFFC9D1D9) : AppTheme.textSecondary(context),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (chat.lastMessageAt != null)
                  Text(
                    DateFormat('HH:mm').format(chat.lastMessageAt!),
                    style: TextStyle(
                      color: isDark ? const Color(0xFF8B949E) : AppTheme.textSecondary(context),
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 5),
                _UnreadBadge(
                  chat: chat,
                  currentUserUid: widget.currentUserUid,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DirectChatTile extends StatefulWidget {
  final ChatModel chat;
  final String currentUserUid;
  final String otherUid;

  const _DirectChatTile({
    required this.chat,
    required this.currentUserUid,
    required this.otherUid,
  });

  @override
  State<_DirectChatTile> createState() => _DirectChatTileState();
}

class _DirectChatTileState extends State<_DirectChatTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final otherUid = widget.otherUid;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    final isActive = NotificationService.activeChatId == chat.id;

    final cardBgColor = isDark
        ? (isActive
            ? const Color(0x1F00C8FF)
            : (_isHovered ? const Color(0xFF161B22) : const Color(0xFF111827)))
        : (isActive
            ? kSecondaryColor
            : (_isHovered ? Colors.grey.shade50 : Colors.transparent));

    final borderRadius = BorderRadius.circular(16);

    return StreamBuilder<AppUser?>(
      stream: Provider.of<FirestoreService>(
        context,
        listen: false,
      ).getUserStream(otherUid),
      builder: (context, userSnapshot) {
        final otherUser = userSnapshot.data;
        final currentUserName = Provider.of<AuthProvider>(context, listen: false).appUser?.displayName ?? '';
        String title;
        if (otherUser != null && otherUser.displayName != null && otherUser.displayName!.trim().isNotEmpty) {
          title = otherUser.displayName!.trim();
        } else if (chat.title.trim().isNotEmpty && chat.title.trim() != currentUserName.trim()) {
          title = chat.title.trim();
        } else if (otherUid.isNotEmpty) {
          title = otherUid.length >= 6 ? 'User ${otherUid.substring(0, 6)}' : 'User $otherUid';
        } else {
          title = 'User';
        }
        final avatar = otherUser?.photoUrl;

        return MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: isDark ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4) : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: cardBgColor,
              borderRadius: isDark ? borderRadius : BorderRadius.zero,
              border: Border.all(
                color: isDark
                    ? (isActive
                        ? const Color(0xFF00C8FF).withOpacity(0.3)
                        : (_isHovered
                            ? const Color(0xFF00C8FF).withOpacity(0.15)
                            : const Color(0x0FFFFFFF)))
                    : Colors.transparent,
                width: 1,
              ),
              boxShadow: isDark
                  ? [
                      BoxShadow(
                        color: isActive
                            ? const Color(0x2600C8FF)
                            : (_isHovered
                                ? const Color(0x1F00C8FF)
                                : Colors.transparent),
                        blurRadius: _isHovered ? 10 : 4,
                        offset: Offset(0, _isHovered ? 4 : 1),
                      )
                    ]
                  : null,
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: isDark ? borderRadius : BorderRadius.zero,
              child: ListTile(
                onTap: () {
                  final canonicalChatId = ChatService.directChatId(
                    widget.currentUserUid,
                    otherUid,
                  );
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: RouteSettings(name: 'chat_detail_$canonicalChatId'),
                      builder: (_) => ChatDetailScreen(
                        key: ValueKey('chat_${canonicalChatId}_$otherUid'),
                        chatId: canonicalChatId,
                        otherParticipant:
                            otherUser ??
                            AppUser(
                              uid: otherUid,
                              email: '',
                              displayName: title,
                            ),
                      ),
                    ),
                  );
                },
                leading: UserAvatar(
                  radius: 28,
                  imageUrl: avatar,
                  name: title,
                  showStatus: true,
                  isOnline: otherUser?.isOnline ?? false,
                ),
                title: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: isDark ? const Color(0xFFFFFFFF) : kTextPrimaryColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (otherUser != null)
                      Text(
                        otherUser.isOnline
                            ? 'Online'
                            : (otherUser.lastSeen != null
                                  ? 'Last seen ${DateFormat('HH:mm').format(otherUser.lastSeen!)}'
                                  : 'Offline'),
                        style: TextStyle(
                          color: otherUser.isOnline
                              ? const Color(0xFF22C55E)
                              : (isDark ? const Color(0xFF8B949E) : AppTheme.textSecondary(context)),
                          fontSize: 11,
                          fontWeight: otherUser.isOnline
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                  ],
                ),
                subtitle: Row(
                  children: [
                    Expanded(
                      child: Text(
                        chat.lastMessage ?? 'No messages yet',
                        style: TextStyle(
                          color: isDark ? const Color(0xFFC9D1D9) : AppTheme.textSecondary(context),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (chat.lastMessageAt != null)
                      Text(
                        DateFormat(
                          'HH:mm',
                        ).format(chat.lastMessageAt!),
                        style: TextStyle(
                          color: isDark ? const Color(0xFF8B949E) : AppTheme.textSecondary(context),
                          fontSize: 12,
                        ),
                      ),
                    const SizedBox(height: 5),
                    _UnreadBadge(
                      chat: chat,
                      currentUserUid: widget.currentUserUid,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  final ChatModel chat;
  final String currentUserUid;

  const _UnreadBadge({
    required this.chat,
    required this.currentUserUid,
  });

  @override
  Widget build(BuildContext context) {
    final count = chat.unreadCounts[currentUserUid] ??
        chat.unreadCounts['$currentUserUid '] ??
        chat.unreadCounts[' $currentUserUid'] ??
        0;
    if (count == 0) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF00C8FF) : kPrimaryColor,
        borderRadius: BorderRadius.circular(10),
        boxShadow: isDark
            ? const [
                BoxShadow(
                  color: Color(0x3300C8FF),
                  blurRadius: 4,
                  spreadRadius: 1,
                )
              ]
            : null,
      ),
      constraints: const BoxConstraints(
        minWidth: 20,
        minHeight: 20,
      ),
      child: Text(
        '$count',
        style: TextStyle(
          color: isDark ? Colors.black : Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}
