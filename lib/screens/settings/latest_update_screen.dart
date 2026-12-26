import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/version_service.dart';
import '../../utils/constants.dart';
import '../../utils/theme.dart';
import '../../widgets/custom_button.dart';

class LatestUpdateScreen extends StatelessWidget {
  const LatestUpdateScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final versionService = Provider.of<VersionService>(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isUpdateAvailable = versionService.isUpdateAvailable;

    final unavailable = !versionService.isLoading && versionService.latestVersion.isEmpty;
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: AppTheme.appBarGlass(context),
        title: const Text('Latest Update'),
      ),
      body: versionService.isLoading
          ? const Center(child: CircularProgressIndicator())
          : unavailable ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [const Text('No verified update information is available. Check GitHub Releases for details.', textAlign: TextAlign.center), TextButton(onPressed: () async { final opened = await versionService.launchUpdateUrl(); if (!opened && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No browser could open GitHub Releases.'))); }, child: const Text('GitHub Releases'))]))) : SingleChildScrollView(
              padding: const EdgeInsets.all(kDefaultPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(height: 20),
                  // App Icon Container
                  Container(
                    height: 80,
                    width: 80,
                    decoration: BoxDecoration(
                      color: isUpdateAvailable
                          ? Colors.amber.withOpacity(0.1)
                          : kPrimaryColor.withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Icon(
                        isUpdateAvailable
                            ? Icons.update_rounded
                            : Icons.check_circle_outline,
                        color: isUpdateAvailable ? Colors.amber : kPrimaryColor,
                        size: 45,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    isUpdateAvailable
                        ? 'New Update Available!'
                        : "You're on the latest version!",
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isUpdateAvailable
                        ? 'A new version of AquaChat is ready to install.'
                        : 'No newer Android release is available.',
                    style: const TextStyle(
                      color: kTextSecondaryColor,
                      fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 30),
                  // Version details info card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withOpacity(0.08)
                            : Colors.grey.withOpacity(0.15),
                      ),
                      boxShadow: kDefaultShadow,
                    ),
                    child: Column(
                      children: [
                        _buildInfoRow(
                          'Current Version',
                          'v${VersionService.currentVersion}',
                        ),
                        const Divider(height: 24),
                        _buildInfoRow(
                          'Latest Version',
                          'v${versionService.latestVersion}',
                        ),
                        if (isUpdateAvailable) ...[
                          const Divider(height: 24),
                          _buildInfoRow('Update Size', versionService.apkSize),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Release Notes (only shown if update available or notes present)
                  if (isUpdateAvailable ||
                      versionService.releaseNotes.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withOpacity(0.08)
                              : Colors.grey.withOpacity(0.15),
                        ),
                        boxShadow: kDefaultShadow,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'What\'s New:',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: kPrimaryColor,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (versionService.releaseNotes.isEmpty)
                            const Text(
                              'See GitHub Releases for details.',
                              style: TextStyle(fontSize: 13),
                            )
                          else
                            ...versionService.releaseNotes.map(
                              (note) => Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      '• ',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: kPrimaryColor,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        note,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 40),
                  // Dynamic Action Button
                  if (isUpdateAvailable)
                    CustomButton(
                      text: 'Update Now',
                      icon: Icons.download_rounded,
                      onPressed: () async { final opened = await versionService.launchUpdateUrl(); if (!opened && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No browser could open GitHub Releases.'))); },
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: null, // Disabled when up to date
                      icon: const Icon(Icons.check),
                      label: const Text('Up to date'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 55),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(kButtonRadius),
                        ),
                        side: BorderSide(
                          color: isDark ? Colors.white24 : Colors.grey.shade300,
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: kTextSecondaryColor, fontSize: 14),
        ),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
      ],
    );
  }
}
