import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;
import 'package:url_launcher/link.dart';

import '../auth/portal_auth.dart';
import '../dashboard/dashboard_page.dart';
import '../committee/committee_workspace_page.dart';
import 'profile_page.dart';
import '../reports/reports_page.dart';
import 'active_logs_page.dart';
import 'documents_page.dart';
import 'settings_page.dart';
import 'member_directory_page.dart';
import 'notifications_workspace_page.dart';
import '../theme/coop_theme.dart';

class PortalHome extends StatefulWidget {
  const PortalHome({
    required this.identity,
    required this.onSignedOut,
    super.key,
  });
  final PortalIdentity identity;
  final VoidCallback onSignedOut;

  @override
  State<PortalHome> createState() => _PortalHomeState();
}

class _PortalHomeState extends State<PortalHome> {
  bool _signingOut = false;
  String? _error;
  int _adminSection = 0;

  Future<void> _signOut() async {
    setState(() {
      _signingOut = true;
      _error = null;
    });
    try {
      await PortalAuth().signOut();
      if (mounted) widget.onSignedOut();
    } catch (_) {
      if (mounted) {
        setState(() {
          _signingOut = false;
          _error = 'Could not end the tracked portal session. Please retry.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CoopColors.page,
    appBar: AppBar(
      backgroundColor: CoopColors.primary,
      foregroundColor: Colors.white,
      title: Row(
        children: [
          Image.asset('assets/images/csucc-logo.png', width: 32, height: 32),
          const SizedBox(width: 10),
          const Flexible(
            child: Text(
              'CSUCC ERMPC Management Portal',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      actions: [
        if (!['crecom_member', 'bod_member'].contains(widget.identity.role))
          Link(
            uri: Uri.base.resolve(
              widget.identity.role == 'super_admin'
                  ? '/super-admin/dashboard'
                  : '/admin/dashboard',
            ),
            target: LinkTarget.self,
            builder: (context, followLink) => IconButton(
              tooltip: 'Open the existing full portal',
              onPressed: followLink,
              icon: const Icon(Icons.open_in_new),
            ),
          ),
        if (MediaQuery.sizeOf(context).width >= 650)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: Text(
                '${widget.identity.name} · ${widget.identity.label}',
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextButton.icon(
            onPressed: _signingOut ? null : _signOut,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            icon: _signingOut
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.logout, size: 18),
            label: Text(_signingOut ? 'Signing out' : 'Sign out'),
          ),
        ),
      ],
    ),
    body:
        widget.identity.role == 'crecom_member' ||
            widget.identity.role == 'bod_member'
        ? CommitteeWorkspacePage(identity: widget.identity)
        : Column(
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: CoopColors.danger),
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 850;
                    final content = switch (_adminSection) {
                      0 => const DashboardPage(),
                      1 => ProfilePage(identity: widget.identity),
                      2 => const ReportsPage(),
                      3 => ActiveLogsPage(identity: widget.identity),
                      4 => const DocumentsPage(),
                      5 => const SettingsPage(),
                      6 => MemberDirectoryPage(
                        isSuperAdmin: widget.identity.role == 'super_admin',
                        openExisting: () {
                          final section = widget.identity.role == 'super_admin'
                              ? '/super-admin/all-accounts'
                              : '/admin/members';
                          web.window.location.href = Uri.base
                              .resolve(section)
                              .toString();
                        },
                      ),
                      _ => NotificationsWorkspacePage(
                        role: widget.identity.role,
                      ),
                    };
                    if (!wide) {
                      return Column(
                        children: [
                          Expanded(child: content),
                          NavigationBar(
                            selectedIndex: _adminSection,
                            labelBehavior: NavigationDestinationLabelBehavior
                                .onlyShowSelected,
                            onDestinationSelected: (index) =>
                                setState(() => _adminSection = index),
                            destinations: const [
                              NavigationDestination(
                                icon: Icon(Icons.dashboard_outlined),
                                selectedIcon: Icon(Icons.dashboard),
                                label: 'Dashboard',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.person_outline),
                                selectedIcon: Icon(Icons.person),
                                label: 'My Profile',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.bar_chart_outlined),
                                selectedIcon: Icon(Icons.bar_chart),
                                label: 'Reports',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.history),
                                selectedIcon: Icon(Icons.manage_history),
                                label: 'Active Logs',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.folder_outlined),
                                selectedIcon: Icon(Icons.folder),
                                label: 'Documents',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.settings_outlined),
                                selectedIcon: Icon(Icons.settings),
                                label: 'Settings',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.people_outline),
                                selectedIcon: Icon(Icons.people),
                                label: 'All Accounts',
                              ),
                              NavigationDestination(
                                icon: Icon(Icons.notifications_outlined),
                                selectedIcon: Icon(Icons.notifications),
                                label: 'Notifications',
                              ),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        NavigationRail(
                          selectedIndex: _adminSection,
                          onDestinationSelected: (index) =>
                              setState(() => _adminSection = index),
                          labelType: NavigationRailLabelType.all,
                          backgroundColor: Colors.white,
                          destinations: const [
                            NavigationRailDestination(
                              icon: Icon(Icons.dashboard_outlined),
                              selectedIcon: Icon(Icons.dashboard),
                              label: Text('Dashboard'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.person_outline),
                              selectedIcon: Icon(Icons.person),
                              label: Text('My Profile'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.bar_chart_outlined),
                              selectedIcon: Icon(Icons.bar_chart),
                              label: Text('Reports'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.history),
                              selectedIcon: Icon(Icons.manage_history),
                              label: Text('Active Logs'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.folder_outlined),
                              selectedIcon: Icon(Icons.folder),
                              label: Text('Documents'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.settings_outlined),
                              selectedIcon: Icon(Icons.settings),
                              label: Text('Settings'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.people_outline),
                              selectedIcon: Icon(Icons.people),
                              label: Text('All Accounts'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.notifications_outlined),
                              selectedIcon: Icon(Icons.notifications),
                              label: Text('Notifications'),
                            ),
                          ],
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: content),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
  );
}
