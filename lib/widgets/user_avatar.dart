import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../utils/constants.dart';

class UserAvatar extends StatelessWidget {
  final String? imageUrl;
  final double radius;
  final bool showStatus;
  final bool isOnline;
  final String? name;

  const UserAvatar({
    super.key,
    this.imageUrl,
    this.radius = 25,
    this.showStatus = false,
    this.isOnline = false,
    this.name,
  });

  @override
  Widget build(BuildContext context) {
    final size = radius * 2;
    final cacheSize = (size * 2.0).toInt();

    final bool hasValidImage =
        imageUrl != null &&
        imageUrl!.isNotEmpty &&
        imageUrl!.startsWith('http');

    Widget fallbackWidget() {
      return Container(
        color: kPrimaryColor.withOpacity(0.1),
        alignment: Alignment.center,
        child: Text(
          name != null && name!.isNotEmpty
              ? name![0].toUpperCase()
              : '?',
          style: TextStyle(
            color: kPrimaryColor,
            fontSize: radius * 0.8,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    return Stack(
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Theme.of(context).primaryColor.withOpacity(0.8)
                  : Theme.of(context).primaryColor.withOpacity(0.1),
              width: Theme.of(context).brightness == Brightness.dark ? 1.5 : 1,
            ),
            boxShadow: Theme.of(context).brightness == Brightness.dark
                ? [
                    BoxShadow(
                      color: Theme.of(context).primaryColor.withOpacity(0.2),
                      blurRadius: 6,
                      spreadRadius: 1,
                    )
                  ]
                : null,
          ),
          child: ClipOval(
            child: hasValidImage
                ? CachedNetworkImage(
                    imageUrl: imageUrl!,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    memCacheWidth: cacheSize,
                    memCacheHeight: cacheSize,
                    placeholder: (context, url) => Container(
                      color: Theme.of(context).primaryColor.withOpacity(0.1),
                      child: const Center(
                        child: SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            valueColor: AlwaysStoppedAnimation<Color>(kPrimaryColor),
                          ),
                        ),
                      ),
                    ),
                    errorWidget: (context, url, error) => fallbackWidget(),
                  )
                : fallbackWidget(),
          ),
        ),
        if (showStatus)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              height: radius * 0.6,
              width: radius * 0.6,
              decoration: BoxDecoration(
                color: isOnline
                    ? (Theme.of(context).brightness == Brightness.dark ? const Color(0xFF22C55E) : kSuccessColor)
                    : (Theme.of(context).brightness == Brightness.dark ? const Color(0xFF8B949E) : kTextSecondaryColor),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.surface,
                  width: 2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
