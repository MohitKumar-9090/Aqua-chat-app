import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_service.dart';
import '../../models/user_model.dart';

class ThemeScreen extends StatelessWidget {
  const ThemeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final user = authProvider.appUser;
    final currentTheme = user?.themeMode ?? 'light';

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Theme',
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
      body: Padding(
        padding: const EdgeInsets.all(kDefaultPadding),
        child: Column(
          children: [
            _buildThemeOption(
              context,
              'Light Mode',
              'light',
              Icons.wb_sunny_outlined,
              currentTheme,
              user,
            ),
            const SizedBox(height: 20),
            _buildThemeOption(
              context,
              'Dark Mode',
              'dark',
              Icons.dark_mode_outlined,
              currentTheme,
              user,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeOption(
    BuildContext context,
    String title,
    String value,
    IconData icon,
    String currentTheme,
    AppUser? user,
  ) {
    bool isSelected = currentTheme == value;
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );

    return GestureDetector(
      onTap: () async {
        if (user != null && currentTheme != value) {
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
            themeMode: value,
            blockedUsers: user.blockedUsers,
            blockedBy: user.blockedBy,
            statusPrivacy: user.statusPrivacy,
            statusPrivacyAllowedUids: user.statusPrivacyAllowedUids,
          );
          await firestoreService.saveUserData(updatedUser);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: isSelected
              ? (Theme.of(context).brightness == Brightness.dark
                  ? kPrimaryColor.withOpacity(0.15)
                  : kSecondaryColor.withOpacity(0.3))
              : Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(kDefaultRadius),
          border: Border.all(
            color: isSelected ? kPrimaryColor : kPrimaryColor.withOpacity(0.1),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: kPrimaryColor),
            const SizedBox(width: 20),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isSelected
                    ? kPrimaryColor
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const Spacer(),
            if (isSelected)
              const Icon(Icons.check_circle, color: kPrimaryColor),
          ],
        ),
      ),
    );
  }
}
