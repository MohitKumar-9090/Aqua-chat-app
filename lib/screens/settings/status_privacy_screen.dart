import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../utils/logger.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../models/user_model.dart';
import '../../widgets/user_avatar.dart';

class StatusPrivacyScreen extends StatefulWidget {
  const StatusPrivacyScreen({super.key});

  @override
  State<StatusPrivacyScreen> createState() => _StatusPrivacyScreenState();
}

class _StatusPrivacyScreenState extends State<StatusPrivacyScreen> {
  String _privacyOption = 'everyone';
  List<String> _allowedUids = [];

  @override
  void initState() {
    super.initState();
    final user = Provider.of<AuthProvider>(context, listen: false).appUser;
    _privacyOption = user?.statusPrivacy ?? 'everyone';
    _allowedUids = List<String>.from(user?.statusPrivacyAllowedUids ?? []);
  }

  Future<void> _savePrivacySettings() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );
    final user = authProvider.appUser;

    if (user != null) {
      try {
        final updatedUser = AppUser(
          uid: user.uid,
          email: user.email,
          displayName: user.displayName,
          username: user.username,
          bio: user.bio,
          photoUrl: user.photoUrl,
          isOnline: user.isOnline,
          lastSeen: user.lastSeen,
          createdAt: user.createdAt,
          friendIds: user.friendIds,
          themeMode: user.themeMode,
          blockedUsers: user.blockedUsers,
          blockedBy: user.blockedBy,
          statusPrivacy: _privacyOption,
          statusPrivacyAllowedUids: _allowedUids,
        );

        await firestoreService.saveUserData(updatedUser);
        AppLogger.debug(
          "[StatusPrivacyScreen] Status privacy saved successfully for UID: ${user.uid}",
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Status privacy updated!'),
              backgroundColor: Colors.green,
            ),
          );
          Navigator.pop(context);
        }
      } catch (e) {
        AppLogger.error(
          "[StatusPrivacyScreen] Error saving status privacy: $e",
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final firestoreService = Provider.of<FirestoreService>(context);
    final user = authProvider.appUser;
    final connectionIds = user?.friendIds ?? [];

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Status Privacy',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              user?.email ?? 'loading...',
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
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(kDefaultPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Who can see your status updates?',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),

            RadioListTile<String>(
              title: const Text('Everyone'),
              subtitle: const Text(
                'Anyone who is connected or request is pending',
              ),
              value: 'everyone',
              groupValue: _privacyOption,
              onChanged: (val) => setState(() => _privacyOption = val!),
              activeColor: kPrimaryColor,
              contentPadding: EdgeInsets.zero,
            ),
            const Divider(),
            RadioListTile<String>(
              title: const Text('Connections Only'),
              subtitle: const Text(
                'Only connected contacts can see your status',
              ),
              value: 'contacts',
              groupValue: _privacyOption,
              onChanged: (val) => setState(() => _privacyOption = val!),
              activeColor: kPrimaryColor,
              contentPadding: EdgeInsets.zero,
            ),
            const Divider(),
            RadioListTile<String>(
              title: const Text('Selected Connections'),
              subtitle: const Text(
                'Only selected connected contacts can see your status',
              ),
              value: 'selected',
              groupValue: _privacyOption,
              onChanged: (val) => setState(() => _privacyOption = val!),
              activeColor: kPrimaryColor,
              contentPadding: EdgeInsets.zero,
            ),

            if (_privacyOption == 'selected') ...[
              const SizedBox(height: 30),
              const Text(
                'Select Connections:',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: kTextSecondaryColor,
                ),
              ),
              const SizedBox(height: 15),
              connectionIds.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'No connections found. Go to Discover to make some connections!',
                        style: TextStyle(
                          color: kTextSecondaryColor,
                          fontSize: 13,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: connectionIds.length,
                      itemBuilder: (context, index) {
                        final connectionId = connectionIds[index];
                        final isChecked = _allowedUids.contains(connectionId);

                        return FutureBuilder<AppUser?>(
                          future: firestoreService.getUserData(connectionId),
                          builder: (context, snapshot) {
                            if (snapshot.connectionState ==
                                ConnectionState.waiting) {
                              return const Center(
                                child: LinearProgressIndicator(),
                              );
                            }
                            final contact =
                                snapshot.data ??
                                AppUser(uid: connectionId, email: '');
                            final contactName =
                                contact.displayName ??
                                contact.username ??
                                'User';

                            return CheckboxListTile(
                              title: Text(
                                contactName,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                ),
                              ),
                              secondary: UserAvatar(
                                radius: 18,
                                imageUrl: contact.photoUrl,
                                name: contactName,
                              ),
                              value: isChecked,
                              activeColor: kPrimaryColor,
                              onChanged: (checked) {
                                setState(() {
                                  if (checked == true) {
                                    _allowedUids.add(connectionId);
                                  } else {
                                    _allowedUids.remove(connectionId);
                                  }
                                });
                              },
                              contentPadding: EdgeInsets.zero,
                            );
                          },
                        );
                      },
                    ),
            ],

            const SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
                backgroundColor: kPrimaryColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(kButtonRadius),
                ),
              ),
              onPressed: _savePrivacySettings,
              child: const Text(
                'Save Privacy Settings',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
