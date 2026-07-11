import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../models/user_model.dart';
import '../../widgets/user_avatar.dart';

class BlockedUsersScreen extends StatelessWidget {
  const BlockedUsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final firestoreService = Provider.of<FirestoreService>(context);
    final user = authProvider.appUser;
    final blockedUids = user?.blockedUsers ?? [];

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Blocked Users',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              '${blockedUids.length} contacts blocked',
              style: const TextStyle(fontSize: 12, color: kTextSecondaryColor),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: blockedUids.isEmpty
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.block_flipped,
                    size: 60,
                    color: kTextSecondaryColor,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'No blocked contacts.',
                    style: TextStyle(color: kTextSecondaryColor),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(kDefaultPadding),
              itemCount: blockedUids.length,
              separatorBuilder: (_, __) => const Divider(),
              itemBuilder: (context, index) {
                final blockedUid = blockedUids[index];
                return FutureBuilder<AppUser?>(
                  future: firestoreService.getUserData(blockedUid),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: LinearProgressIndicator());
                    }
                    final blockedUser =
                        snapshot.data ??
                        AppUser(uid: blockedUid, email: 'loading...');
                    final displayName =
                        blockedUser.displayName ??
                        blockedUser.username ??
                        'User';

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: UserAvatar(
                        radius: 20,
                        imageUrl: blockedUser.photoUrl,
                        name: displayName,
                      ),
                      title: Text(
                        displayName,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        blockedUser.username != null
                            ? '@${blockedUser.username}'
                            : 'blocked contact',
                        style: const TextStyle(
                          color: kTextSecondaryColor,
                          fontSize: 12,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          AppLogger.debug(
                            "[BlockedUsersScreen] Unblocking UID: $blockedUid",
                          );
                          await firestoreService.setBlockStatus(
                            currentUid: user!.uid,
                            otherUid: blockedUid,
                            shouldBlock: false,
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Unblocked $displayName')),
                            );
                          }
                        },
                        child: const Text(
                          'UNBLOCK',
                          style: TextStyle(
                            color: kPrimaryColor,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}
