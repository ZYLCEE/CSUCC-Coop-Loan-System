import 'package:flutter/material.dart';

import '../theme/coop_theme.dart';
import 'notification_actions_page.dart';
import 'notifications_page.dart';

class NotificationsWorkspacePage extends StatefulWidget {
  const NotificationsWorkspacePage({super.key, required this.role});
  final String role;

  @override
  State<NotificationsWorkspacePage> createState() =>
      _NotificationsWorkspacePageState();
}

class _NotificationsWorkspacePageState
    extends State<NotificationsWorkspacePage> {
  int _section = 0;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Material(
        color: Colors.white,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _tab(0, 'Activity inbox', Icons.notifications_active_outlined),
              _tab(1, 'Compose', Icons.send_outlined),
              _tab(2, 'Outgoing history', Icons.outbox_outlined),
            ],
          ),
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: switch (_section) {
          0 => ActivityInboxPage(role: widget.role),
          _ => NotificationActionsPage(
            showHistory: _section == 2,
            onSent: () => setState(() => _section = 2),
          ),
        },
      ),
    ],
  );

  Widget _tab(int index, String label, IconData icon) => TextButton.icon(
    onPressed: () => setState(() => _section = index),
    icon: Icon(
      icon,
      color: _section == index ? CoopColors.forest : CoopColors.secondaryInk,
    ),
    label: Text(
      label,
      style: TextStyle(
        color: _section == index ? CoopColors.forest : CoopColors.secondaryInk,
        fontWeight: _section == index ? FontWeight.w700 : FontWeight.normal,
      ),
    ),
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
  );
}
