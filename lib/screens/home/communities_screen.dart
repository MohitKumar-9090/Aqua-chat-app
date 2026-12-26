import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../utils/theme.dart';
import '../../utils/constants.dart';
import '../../widgets/user_avatar.dart';
import '../../models/user_model.dart';
import '../../models/chat_model.dart';
import '../../providers/auth_provider.dart';
import '../../services/chat_service.dart';
import '../../widgets/dialogs/new_community_dialog.dart';
import 'chat_detail_screen.dart';

class CommunitiesScreen extends StatefulWidget {
  const CommunitiesScreen({super.key});

  @override
  State<CommunitiesScreen> createState() => _CommunitiesScreenState();
}

class _CommunitiesScreenState extends State<CommunitiesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showCreateCommunitySheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const NewCommunityDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final chatService = Provider.of<ChatService>(context);
    final currentUser = authProvider.appUser;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (currentUser == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: const Text(
          'Communities',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: kPrimaryColor,
          labelColor: kPrimaryColor,
          unselectedLabelColor: isDark ? Colors.white60 : Colors.black54,
          tabs: const [
            Tab(text: 'My Communities'),
            Tab(text: 'Explore'),
          ],
        ),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: chatService.getCommunities(currentUser.uid),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final communities = snapshot.data ?? [];

          final myComm = communities.where((c) {
            final members = List<String>.from(c['memberIds'] ?? []);
            return members.contains(currentUser.uid);
          }).toList();

          final exploreComm = communities.where((c) {
            final members = List<String>.from(c['memberIds'] ?? []);
            return !members.contains(currentUser.uid) &&
                (c['name']?.toString().toLowerCase().contains(_searchQuery.toLowerCase()) ?? false);
          }).toList();

          return TabBarView(
            controller: _tabController,
            children: [
              // Tab 1: Joined Communities
              myComm.isEmpty
                  ? _buildEmptyState(
                      icon: Icons.groups_outlined,
                      title: 'No Communities Joined',
                      subtitle: 'Create a community or explore public ones under the Explore tab.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(kDefaultPadding),
                      itemCount: myComm.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 15),
                      itemBuilder: (context, index) {
                        final comm = myComm[index];
                        return _buildCommunityCard(comm, currentUser.uid);
                      },
                    ),

              // Tab 2: Explore Communities
              Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(kDefaultPadding),
                    child: TextField(
                      onChanged: (val) {
                        setState(() {
                          _searchQuery = val.trim();
                        });
                      },
                      decoration: const InputDecoration(
                        hintText: 'Search communities...',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ),
                  Expanded(
                    child: exploreComm.isEmpty
                        ? _buildEmptyState(
                            icon: Icons.search_off,
                            title: 'No Communities Found',
                            subtitle: 'Try adjusting your search keywords.',
                          )
                        : ListView.separated(
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: kDefaultPadding),
                            itemCount: exploreComm.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final comm = exploreComm[index];
                              return ListTile(
                                leading: UserAvatar(
                                  radius: 22,
                                  imageUrl: comm['iconUrl'],
                                  name: comm['name'] ?? 'Community',
                                ),
                                title: Text(
                                  comm['name'] ?? '',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  comm['description'] ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: kPrimaryColor,
                                    padding: const EdgeInsets.symmetric(horizontal: 16),
                                  ),
                                  onPressed: () async {
                                    await chatService.joinCommunity(comm['id'], currentUser.uid);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Joined ${comm['name']} Announcements!'),
                                      ),
                                    );
                                  },
                                  child: const Text(
                                    'Join',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: kPrimaryColor,
        onPressed: _showCreateCommunitySheet,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 80, color: kTextSecondaryColor.withOpacity(0.4)),
            const SizedBox(height: 15),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: kTextSecondaryColor, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommunityCard(Map<String, dynamic> comm, String uid) {
    final chatService = Provider.of<ChatService>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final groupIds = List<String>.from(comm['groupIds'] ?? []);
    final announcementChatId = comm['announcementChatId']?.toString() ?? '';

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Theme.of(context).cardColor : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? const Color(0x0FFFFFFF) : Colors.grey[200]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: UserAvatar(
              radius: 22,
              imageUrl: comm['iconUrl'],
              name: comm['name'] ?? 'Community',
            ),
            title: Text(
              comm['name'] ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(comm['description'] ?? ''),
            trailing: PopupMenuButton<String>(
              onSelected: (value) async {
                if (value == 'leave') {
                  await chatService.leaveCommunity(comm['id'], uid);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Left ${comm['name']}')),
                  );
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'leave',
                  child: Text('Leave Community', style: TextStyle(color: kErrorColor)),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Announcements Subgroup
          if (announcementChatId.isNotEmpty)
            StreamBuilder<DocumentSnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(announcementChatId).snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData || !snapshot.data!.exists) return const SizedBox.shrink();
                final chatData = snapshot.data!.data() as Map<String, dynamic>? ?? {};
                final chat = ChatModel.fromMap(chatData, snapshot.data!.id);

                return ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Colors.amber,
                    child: Icon(Icons.campaign, color: Colors.white),
                  ),
                  title: Text(chat.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(chat.lastMessage ?? 'No announcements yet.'),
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
                            displayName: chat.title,
                            photoUrl: comm['iconUrl'],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),

          // Linked Subgroups
          if (groupIds.isNotEmpty)
            ...groupIds.map((groupId) {
              return StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance.collection('chats').doc(groupId).snapshots(),
                builder: (context, snapshot) {
                  if (!snapshot.hasData || !snapshot.data!.exists) return const SizedBox.shrink();
                  final chatData = snapshot.data!.data() as Map<String, dynamic>? ?? {};
                  final chat = ChatModel.fromMap(chatData, snapshot.data!.id);

                  // Auto join subgroup if you are in the community
                  final isMember = chat.participantIds.contains(uid);

                  return RepaintBoundary(
                    child: ListTile(
                      leading: UserAvatar(
                        radius: 22,
                        imageUrl: chat.groupIcon,
                        name: chat.title,
                      ),
                      title: Text(chat.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(chat.lastMessage ?? 'Tap to chat'),
                      trailing: !isMember
                          ? TextButton(
                              onPressed: () async {
                                await chatService.joinGroupChat(chat.id, uid);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Joined ${chat.title}')),
                                );
                              },
                              child: const Text('Join'),
                            )
                          : null,
                      onTap: isMember
                          ? () {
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
                                      displayName: chat.title,
                                      photoUrl: chat.groupIcon,
                                    ),
                                  ),
                                ),
                              );
                            }
                          : null,
                    ),
                  );
                },
              );
            }).toList(),
        ],
      ),
    );
  }
}
