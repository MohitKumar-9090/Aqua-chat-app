import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../providers/auth_provider.dart';
import 'change_password_screen.dart';
import 'blocked_users_screen.dart';
import 'status_privacy_screen.dart';

class SecurityScreen extends StatelessWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = Provider.of<AuthProvider>(context).appUser;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Security',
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
            _buildSecurityTile(
              context,
              icon: Icons.vpn_key_outlined,
              title: 'Change Password',
              subtitle: 'Update your login password',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
              ),
            ),
            const SizedBox(height: 20),
            _buildSecurityTile(
              context,
              icon: Icons.group_outlined,
              title: 'Blocked Users',
              subtitle: 'Review and unblock contacts',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BlockedUsersScreen()),
              ),
            ),
            const SizedBox(height: 20),
            _buildSecurityTile(
              context,
              icon: Icons.shield_outlined,
              title: 'Status Privacy',
              subtitle: 'Control who sees your status',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StatusPrivacyScreen()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecurityTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(kDefaultRadius),
        border: Border.all(color: kPrimaryColor.withOpacity(0.1)),
        boxShadow: [
          BoxShadow(
            color: kPrimaryColor.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: kPrimaryColor.withOpacity(0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: kPrimaryColor),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary(context)),
        ),
        trailing: const Icon(Icons.chevron_right, color: kTextSecondaryColor),
        onTap: onTap,
      ),
    );
  }
}
