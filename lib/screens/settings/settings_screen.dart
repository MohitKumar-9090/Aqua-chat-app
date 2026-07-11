import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../widgets/user_avatar.dart';
import '../../providers/auth_provider.dart';
import 'account_screen.dart';
import 'profile_edit_screen.dart';
import 'theme_screen.dart';
import 'security_screen.dart';
import 'latest_update_screen.dart';
import '../../services/version_service.dart';
import '../main_navigation.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final user = authProvider.appUser;
    final isLoading = authProvider.isLoading;
    final versionService = Provider.of<VersionService>(context);

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: const Text('Settings'),
        leading: UserAvatar(
          radius: 18,
          imageUrl: user?.photoUrl,
          name: user?.displayName,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () {
              final route = ModalRoute.of(context);
              if (route != null && route.isCurrent) {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context);
                } else {
                  // Fallback: switch to Home/Chats tab if we are in IndexedStack
                  final mainNavState = context.findAncestorStateOfType<MainNavigationState>();
                  if (mainNavState != null) {
                    mainNavState.setSelectedIndex(0);
                  }
                }
              }
            },
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(kDefaultPadding),
              child: Column(
                children: [
                  UserAvatar(
                    radius: 40,
                    imageUrl: user?.photoUrl,
                    name: user?.displayName,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    user?.displayName ?? 'No Name Set',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    ),
                  ),
                  Text(
                    user?.email ?? 'No Email',
                    style: const TextStyle(color: kTextSecondaryColor),
                  ),
                  const SizedBox(height: 30),
                  _buildSettingTile(
                    context,
                    icon: Icons.shield_outlined,
                    title: 'Account',
                    subtitle: user?.email ?? 'email@example.com',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AccountScreen()),
                    ),
                  ),
                  _buildSettingTile(
                    context,
                    icon: Icons.person_outline,
                    title: 'Profile',
                    subtitle: user?.displayName ?? 'User Name',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ProfileEditScreen(),
                      ),
                    ),
                  ),
                  _buildSettingTile(
                    context,
                    icon: user?.themeMode == 'dark'
                        ? Icons.dark_mode_outlined
                        : Icons.wb_sunny_outlined,
                    title: 'Theme',
                    subtitle: user?.themeMode == 'dark' ? 'Dark mode' : 'Light mode',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ThemeScreen()),
                    ),
                  ),
                  _buildSettingTile(
                    context,
                    icon: Icons.lock_outline,
                    title: 'Security',
                    subtitle: 'Password, blocked users, status privacy',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SecurityScreen()),
                    ),
                  ),
                  _buildSettingTile(
                    context,
                    icon: Icons.system_update_rounded,
                    title: 'Latest Update',
                    subtitle: versionService.isUpdateAvailable
                        ? 'New Update Available (v${versionService.latestVersion})'
                        : 'Up to date (v${VersionService.currentVersion})',
                    hasBadge: versionService.isUpdateAvailable,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const LatestUpdateScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildSettingTile(
                    context,
                    icon: Icons.logout,
                    title: 'Sign Out',
                    subtitle: 'Log out from this device',
                    isDestructive: true,
                    onTap: () {
                      authProvider.logout();
                      Navigator.pop(context); // Close settings
                    },
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildSettingTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isDestructive = false,
    bool hasBadge = false,
  }) {
    Color color = isDestructive ? Colors.red : kPrimaryColor;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      leading: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: color),
      ),
      title: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.bold,
            color: isDestructive ? Colors.red : AppTheme.textPrimary(context),
            ),
          ),
          if (hasBadge) ...[
            const SizedBox(width: 8),
            Container(
              height: 8,
              width: 8,
              decoration: const BoxDecoration(
                color: Colors.red,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right, color: kTextSecondaryColor),
    );
  }
}
