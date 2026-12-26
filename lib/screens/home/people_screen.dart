import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';
import '../../services/firestore_service.dart';
import '../../models/user_model.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/dialogs/connection_requests_dialog.dart';
import '../../services/chat_service.dart';
import 'chat_detail_screen.dart';

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final Set<String> _showDisconnectUids = {};
  final Set<String> _loadingUids = {};
  final TextEditingController _searchController = TextEditingController();
  String _discoverSearchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final firestoreService = Provider.of<FirestoreService>(context);
    final currentUser = Provider.of<AuthProvider>(context).appUser;

    if (currentUser == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return StreamBuilder<AppUser?>(
      stream: firestoreService.getUserStream(currentUser.uid),
      builder: (context, userSnapshot) {
        final liveUser = userSnapshot.data ?? currentUser;

        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              flexibleSpace: AppTheme.appBarGlass(context),
              title: const Text('People'),
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Connections'),
                  Tab(text: 'Discover'),
                ],
                indicatorColor: kPrimaryColor,
                labelColor: kPrimaryColor,
                unselectedLabelColor: kTextSecondaryColor,
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.person_add_outlined),
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const ConnectionRequestsDialog(),
                  ),
                ),
              ],
            ),
            body: TabBarView(
              children: [
                _buildConnectionsTab(context, liveUser, firestoreService),
                _buildDiscoverTab(context, liveUser, firestoreService),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildConnectionsTab(
    BuildContext context,
    AppUser? currentUser,
    FirestoreService firestoreService,
  ) {
    if (currentUser == null) {
      return const Center(
        child: Text('No connections yet. Go to Discover to find people!'),
      );
    }

    final connectionIds = currentUser.friendIds;
    AppLogger.debug(
      "[PeopleScreen] Connections tab — live friendIds count: ${connectionIds.length}, ids: $connectionIds",
    );

    if (connectionIds.isEmpty) {
      return const Center(
        child: Text('No connections yet. Go to Discover to find people!'),
      );
    }

    return StreamBuilder<List<AppUser>>(
      stream: firestoreService.getConnections(connectionIds),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return const Center(child: Text('No connections found'));
        }

        final users = snapshot.data!;
        AppLogger.debug(
          "[PeopleScreen] Connections StreamBuilder — received ${users.length} connected users",
        );
        return ListView.builder(
          itemCount: users.length,
          itemBuilder: (context, index) => _buildPeopleCard(
            context,
            users[index],
            currentUser,
            firestoreService,
          ),
        );
      },
    );
  }

  Widget _buildDiscoverTab(
    BuildContext context,
    AppUser? currentUser,
    FirestoreService firestoreService,
  ) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(kDefaultPadding),
          child: TextField(
            controller: _searchController,
            onChanged: (val) {
              setState(() {
                _discoverSearchQuery = val.trim().toLowerCase();
              });
            },
            decoration: InputDecoration(
              hintText: 'Search by name or username...',
              prefixIcon: const Icon(Icons.search, color: kTextSecondaryColor),
              suffixIcon: _discoverSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, color: kTextSecondaryColor),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {
                          _discoverSearchQuery = '';
                        });
                      },
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: kPrimaryColor.withOpacity(0.15)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: kPrimaryColor.withOpacity(0.15)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: kPrimaryColor, width: 1.5),
              ),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surface,
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<AppUser>>(
            stream: firestoreService.users,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!snapshot.hasData || snapshot.data!.isEmpty) {
                return const Center(
                  child: Text(
                    'No users found',
                    style: TextStyle(color: kTextSecondaryColor),
                  ),
                );
              }

              // Filter out current user and already connected friends from the discover list
              var users = snapshot.data!
                  .where(
                    (u) =>
                        u.uid != currentUser?.uid &&
                        !(currentUser?.friendIds.contains(u.uid) ?? false),
                  )
                  .toList();

              // Filter by search query if present
              if (_discoverSearchQuery.isNotEmpty) {
                users = users.where((u) {
                  final name = (u.displayName ?? '').toLowerCase();
                  final username = (u.username ?? '').toLowerCase();
                  return name.contains(_discoverSearchQuery) ||
                      username.contains(_discoverSearchQuery);
                }).toList();
              }

              if (users.isEmpty) {
                return const Center(
                  child: Text(
                    'No users match search',
                    style: TextStyle(color: kTextSecondaryColor),
                  ),
                );
              }

              return ListView.builder(
                itemCount: users.length,
                itemBuilder: (context, index) {
                  final user = users[index];
                  return _buildPeopleCard(
                    context,
                    user,
                    currentUser,
                    firestoreService,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildPeopleCard(
    BuildContext context,
    AppUser user,
    AppUser? currentUser,
    FirestoreService firestoreService,
  ) {
    if (currentUser == null) return const SizedBox.shrink();

    return StreamBuilder<String?>(
      stream: firestoreService.getConnectionStatus(currentUser.uid, user.uid),
      builder: (context, statusSnapshot) {
        final status = statusSnapshot.data;
        final isBlocked =
            currentUser.blockedUsers.contains(user.uid) ||
            currentUser.blockedBy.contains(user.uid) ||
            user.blockedUsers.contains(currentUser.uid) ||
            user.blockedBy.contains(currentUser.uid);

        IconData actionIcon = Icons.person_add_outlined;
        String actionLabel = 'Connect';
        Color actionColor = kPrimaryColor;
        VoidCallback? actionTap;

        final isConnected = currentUser.friendIds.contains(user.uid) || status == 'connected';

        final isLoading = _loadingUids.contains(user.uid);

        if (isBlocked) {
          actionIcon = Icons.block;
          actionLabel = 'Blocked';
          actionColor = Colors.grey;
          actionTap = null;
        } else if (isLoading) {
          actionIcon = Icons.hourglass_empty;
          actionLabel = 'Processing...';
          actionColor = Colors.grey;
          actionTap = null;
        } else if (isConnected) {
          final showDisconnect = _showDisconnectUids.contains(user.uid);
          if (showDisconnect) {
            actionIcon = Icons.person_remove_outlined;
            actionLabel = 'Disconnect';
            actionColor = kErrorColor;
            actionTap = () async {
              AppLogger.debug(
                "[PeopleScreen] Disconnect requested for UID: ${user.uid}",
              );
              setState(() {
                _loadingUids.add(user.uid);
              });
              try {
                // Clean Session Teardown: Evict chat cache locally upon disconnection
                final ids = [currentUser.uid, user.uid]..sort();
                final chatId = 'direct_${ids[0]}_${ids[1]}';
                final chatService = Provider.of<ChatService>(context, listen: false);
                chatService.evictChatCache(chatId);

                await firestoreService.removeConnection(currentUser.uid, user.uid);
                setState(() {
                  _showDisconnectUids.remove(user.uid);
                });
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Connection removed')),
                  );
                }
              } catch (e) {
                AppLogger.error("[PeopleScreen] Error removing connection: $e");
              } finally {
                if (mounted) {
                  setState(() {
                    _loadingUids.remove(user.uid);
                  });
                }
              }
            };
          } else {
            actionIcon = Icons.check_circle_outline;
            actionLabel = 'Connected';
            actionColor = Colors.green;
            actionTap = () {
              setState(() {
                _showDisconnectUids.add(user.uid);
              });
            };
          }
        } else if (status == 'pending_sent') {
          actionIcon = Icons.hourglass_empty;
          actionLabel = 'Pending';
          actionColor = Colors.grey;
          actionTap = null;
        } else if (status == 'pending_received') {
          actionIcon = Icons.person_add_outlined;
          actionLabel = 'Accept';
          actionColor = Colors.green;
          actionTap = () async {
            AppLogger.debug(
              "[PeopleScreen] Accept request requested for UID: ${user.uid}",
            );
            setState(() {
              _loadingUids.add(user.uid);
            });
            try {
              final requests = await firestoreService
                  .getConnectionRequests(currentUser.uid)
                  .first;
              final matchingRequest = requests.firstWhere(
                (r) => r.senderId == user.uid,
              );
              await firestoreService.acceptConnectionRequest(matchingRequest);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Connection accepted!')),
                );
              }
            } catch (e) {
              AppLogger.error("[PeopleScreen] Error accepting connection: $e");
            } finally {
              if (mounted) {
                setState(() {
                  _loadingUids.remove(user.uid);
                });
              }
            }
          };
        } else {
          actionIcon = Icons.person_add_outlined;
          actionLabel = 'Connect';
          actionColor = kPrimaryColor;
          actionTap = () async {
            AppLogger.debug(
              "[PeopleScreen] Connect requested for UID: ${user.uid}",
            );
            setState(() {
              _loadingUids.add(user.uid);
            });
            try {
              await firestoreService.sendConnectionRequest(
                currentUser.uid,
                user.uid,
              );
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Request sent!')));
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Failed: ${e.toString().replaceAll('Exception: ', '')}',
                    ),
                  ),
                );
              }
            } finally {
              if (mounted) {
                setState(() {
                  _loadingUids.remove(user.uid);
                });
              }
            }
          };
        }

        return Container(
          margin: const EdgeInsets.symmetric(
            horizontal: kDefaultPadding,
            vertical: 8,
          ),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(kCardRadius),
            border: Border.all(color: kPrimaryColor.withOpacity(0.1)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  UserAvatar(
                    radius: 30,
                    imageUrl: user.photoUrl,
                    name: user.displayName,
                    showStatus: !isBlocked,
                    isOnline: !isBlocked && user.isOnline,
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.displayName ?? 'User',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '@${user.username ?? 'unknown'} - ${isBlocked ? 'Unavailable' : (user.isOnline ? 'Online' : (user.lastSeen != null ? 'Last seen ${DateFormat('HH:mm').format(user.lastSeen!)}' : 'Offline'))}',
                          style: TextStyle(
                            color: !isBlocked && user.isOnline
                                ? Colors.green
                                : kTextSecondaryColor,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          user.bio ?? 'Hey there! I am using AquaChat.',
                          style: const TextStyle(
                            color: kTextSecondaryColor,
                            fontSize: 12,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildActionButton(
                    actionIcon,
                    actionLabel,
                    actionColor,
                    onTap: actionTap,
                    isLoading: isLoading,
                  ),
                  _buildActionButton(
                    Icons.message_outlined,
                    'Message',
                    kPrimaryColor,
                    onTap: () async {
                      AppLogger.debug(
                        "[PeopleScreen] Message requested for UID: ${user.uid}",
                      );
                      final currentUid = Provider.of<AuthProvider>(context, listen: false).firebaseUser?.uid;
                      final canonicalChatId = currentUid != null
                          ? ChatService.directChatId(currentUid, user.uid)
                          : null;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          settings: RouteSettings(
                            name: canonicalChatId != null ? 'chat_detail_$canonicalChatId' : null,
                          ),
                          builder: (_) => ChatDetailScreen(
                            key: ValueKey('chat_${canonicalChatId ?? ''}_${user.uid}'),
                            chatId: canonicalChatId,
                            otherParticipant: user,
                          ),
                        ),
                      );
                    },
                  ),
                  _buildActionButton(
                    Icons.favorite_border,
                    'Follow',
                    Colors.pink.shade300,
                    onTap: () {
                      AppLogger.debug(
                        "[PeopleScreen] Follow requested for UID: ${user.uid}",
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActionButton(
    IconData icon,
    String label,
    Color color, {
    VoidCallback? onTap,
    bool isLoading = false,
  }) {
    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading) ...[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
              const SizedBox(width: 5),
            ] else ...[
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
