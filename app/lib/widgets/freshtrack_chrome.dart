import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import 'account_menu.dart';

/// The green rounded-square FreshTrack mark.
class FreshTrackLogo extends StatelessWidget {
  const FreshTrackLogo({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Ft.greenSoft,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.kitchen_outlined, size: size * 0.58, color: Ft.green),
    );
  }
}

/// Header shared by the signed-in screens: logo, "FreshTrack / FRIDGE",
/// a notification bell and the avatar, which opens the account menu.
///
/// [trailing] goes before the avatar (the sign-out button, for example).
class FreshTrackTopBar extends StatelessWidget {
  const FreshTrackTopBar({super.key, this.trailing, this.hasAlerts = false});

  final Widget? trailing;

  /// Shows the amber dot on the bell. Wire to real notifications in #19.
  final bool hasAlerts;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const FreshTrackLogo(),
        const SizedBox(width: 10),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FreshTrack',
                  style: TextStyle(
                    fontSize: 19,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    color: Ft.ink,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  'FRIDGE',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: Ft.muted,
                    letterSpacing: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        _Bell(hasAlerts: hasAlerts),
        if (trailing != null) trailing!,
        const SizedBox(width: 6),
        const AccountMenuButton(),
      ],
    );
  }
}

class _Bell extends StatelessWidget {
  const _Bell({required this.hasAlerts});

  final bool hasAlerts;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      height: 34,
      child: Stack(
        alignment: Alignment.center,
        children: [
          const Icon(Icons.notifications_none_rounded, size: 24, color: Ft.ink),
          if (hasAlerts)
            Positioned(
              right: 6,
              top: 6,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: Ft.amber,
                  shape: BoxShape.circle,
                  border: Border.all(color: Ft.scaffold, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Round avatar. Generic until household profiles exist (#5).
class FreshTrackAvatar extends StatelessWidget {
  const FreshTrackAvatar({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Ft.blueSoft,
        border: Border.all(color: Colors.white, width: 2),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.person, size: size * 0.55, color: Ft.muted),
    );
  }
}

/// Small rounded label, e.g. "1-2 Days Left" or "SYNC READY".
class FtPill extends StatelessWidget {
  const FtPill({
    super.key,
    required this.text,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final String text;
  final Color background;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: foreground),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
