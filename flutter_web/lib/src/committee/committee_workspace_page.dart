import 'package:flutter/material.dart';
import 'package:url_launcher/link.dart';

import '../auth/portal_auth.dart';
import '../theme/coop_theme.dart';
import '../portal/profile_page.dart';
import '../portal/active_logs_page.dart';
import 'committee_data.dart';
import 'committee_packet_dialog.dart';

class CommitteeWorkspacePage extends StatefulWidget {
  const CommitteeWorkspacePage({required this.identity, super.key});
  final PortalIdentity identity;

  @override
  State<CommitteeWorkspacePage> createState() => _CommitteeWorkspacePageState();
}

class _CommitteeWorkspacePageState extends State<CommitteeWorkspacePage> {
  final _repository = CommitteeRepository();
  CommitteeWorkspaceData? _data;
  bool _loading = true;
  String? _error;
  int _section = 0;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _repository.load();
      if (mounted)
        setState(() {
          _data = result;
          _loading = false;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          _error = error.toString();
          _loading = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBod = widget.identity.role == 'bod_member';
    final path = isBod ? '/bod/dashboard' : '/crecom/dashboard';
    return Column(
      children: [
        Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var i = 0; i < 5; i++)
                  ChoiceChip(
                    label: Text(
                      [
                        'Dashboard',
                        'Assignments',
                        'History',
                        'My Profile',
                        'Active Logs',
                      ][i],
                    ),
                    selected: _section == i,
                    onSelected: (_) {
                      setState(() => _section = i);
                    },
                  ),
                Link(
                  uri: Uri.base.resolve(path),
                  target: LinkTarget.self,
                  builder: (context, followLink) => OutlinedButton.icon(
                    onPressed: followLink,
                    icon: const Icon(Icons.open_in_new, size: 17),
                    label: const Text('Existing portal'),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
        ),
        if (_error != null)
          MaterialBanner(
            content: Text(_error!),
            actions: [TextButton(onPressed: _load, child: const Text('Retry'))],
          ),
        Expanded(
          child: _loading && _data == null
              ? const Center(child: CircularProgressIndicator())
              : _data == null
              ? const SizedBox.shrink()
              : _content(_data!),
        ),
      ],
    );
  }

  Widget _content(CommitteeWorkspaceData data) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth > 900;
      if (_section == 3) return ProfilePage(identity: widget.identity);
      if (_section == 4) return ActiveLogsPage(identity: widget.identity);
      if (_section == 0) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.identity.label} workspace',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  _metric(
                    'Assigned',
                    data.assignedCount,
                    Icons.assignment_outlined,
                  ),
                  _metric(
                    'Needs my review',
                    data.pendingCount,
                    Icons.rate_review_outlined,
                  ),
                  _metric(
                    'Awaiting others',
                    data.waitingCount,
                    Icons.hourglass_empty,
                  ),
                  _metric(
                    'Completed reviews',
                    data.completedCount,
                    Icons.task_alt,
                  ),
                ],
              ),
              const SizedBox(height: 26),
              Text(
                'Recent assignments',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              _assignmentList(data.assignments.take(5).toList(), wide),
            ],
          ),
        );
      }
      if (_section == 1) {
        final rows = data.assignments
            .where(
              (a) => _matches(
                '${a.applicationId} ${a.applicant} ${a.memberNumber} ${a.loanType} ${a.state}',
              ),
            )
            .toList();
        return _listing('Assignments', rows, wide, isHistory: false);
      }
      final rows = data.history
          .where(
            (h) =>
                _matches('${h.applicationId} ${h.decision} ${h.reason ?? ''}'),
          )
          .toList();
      return _historyListing(rows);
    },
  );

  bool _matches(String text) =>
      text.toLowerCase().contains(_query.toLowerCase().trim());

  Widget _listing(
    String title,
    List<CommitteeAssignment> rows,
    bool wide, {
    required bool isHistory,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
        child: Text(title, style: Theme.of(context).textTheme.headlineMedium),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search application, applicant, member, or loan type',
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      const SizedBox(height: 12),
      Expanded(child: _assignmentList(rows, wide)),
    ],
  );

  Widget _historyListing(List<CommitteeDecision> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
        child: Text(
          'Review history',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search application, decision, or reason',
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: rows.isEmpty
              ? [_empty()]
              : rows
                    .map(
                      (row) => Card(
                        child: ListTile(
                          leading: const Icon(Icons.receipt_long),
                          title: Text(
                            'Application ${row.applicationId} · ${row.decision}',
                          ),
                          subtitle: Text(
                            '${row.reason?.isNotEmpty == true ? '${row.reason} · ' : ''}${committeeDate(row.createdAt)}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: row.accessAvailable
                              ? () => _openPacketId(row.assignmentId)
                              : null,
                        ),
                      ),
                    )
                    .toList(),
        ),
      ),
    ],
  );

  Widget _assignmentList(List<CommitteeAssignment> rows, bool wide) {
    if (rows.isEmpty) return _empty();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final a = rows[index];
        return Card(
          child: ListTile(
            isThreeLine: true,
            leading: CircleAvatar(
              backgroundColor: CoopColors.primary.withValues(alpha: .1),
              child: Icon(
                a.stage == 'BOD'
                    ? Icons.account_balance
                    : Icons.groups_outlined,
                color: CoopColors.primary,
              ),
            ),
            title: Text(
              '${a.applicant} · ${a.applicationId}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${a.loanType} · ${committeeMoney(a.amount)}\n${a.stage} · ${a.decisionLabel} · ${a.approvalLabel}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openPacket(a),
          ),
        );
      },
    );
  }

  Widget _metric(String label, int count, IconData icon) => SizedBox(
    width: 220,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(icon, color: CoopColors.primary, size: 26),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$count', style: Theme.of(context).textTheme.titleLarge),
                Text(label, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  Widget _empty() => const Center(
    child: Padding(
      padding: EdgeInsets.all(36),
      child: Text('No matching committee records.'),
    ),
  );

  Future<void> _openPacket(CommitteeAssignment assignment) async =>
      _openPacketId(assignment.id);
  Future<void> _openPacketId(String id) async {
    showDialog<void>(
      context: context,
      builder: (context) => CommitteePacketDialog(
        repository: _repository,
        assignmentId: id,
        onUpdated: _load,
      ),
    );
  }
}
