import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:url_launcher/link.dart';

import '../theme/coop_theme.dart';
import 'committee_data.dart';

class CommitteePacketDialog extends StatefulWidget {
  const CommitteePacketDialog({
    required this.repository,
    required this.assignmentId,
    this.onUpdated,
    super.key,
  });
  final CommitteeRepository repository;
  final String assignmentId;
  final Future<void> Function()? onUpdated;
  @override
  State<CommitteePacketDialog> createState() => _CommitteePacketDialogState();
}

class _CommitteePacketDialogState extends State<CommitteePacketDialog> {
  late Future<CommitteePacketSummary> _future;
  int _tab = 0;
  String? _notice;
  @override
  void initState() {
    super.initState();
    _future = widget.repository.loadPacket(widget.assignmentId);
  }

  void _refresh() => setState(() {
    _notice = null;
    _future = widget.repository.loadPacket(widget.assignmentId);
  });

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900, maxHeight: 850),
      child: FutureBuilder<CommitteePacketSummary>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return _shell(context, 'Assigned application', [
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'The assigned packet could not be loaded. Refresh and retry.',
                ),
              ),
              TextButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ]);
          if (!snapshot.hasData)
            return _shell(context, 'Assigned application', const [
              SizedBox(
                height: 260,
                child: Center(child: CircularProgressIndicator()),
              ),
            ]);
          final packet = snapshot.data!;
          return _shell(context, 'Application ${packet.assignment.applicationId}', [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
              child: Text(
                '${packet.assignment.applicant} · ${packet.assignment.stage} review',
                style: const TextStyle(color: CoopColors.secondaryInk),
              ),
            ),
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Text(
                  _notice!,
                  style: const TextStyle(color: CoopColors.primary),
                ),
              ),
            if (packet.stale)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text(
                  'The application or requirements changed. Decisions are paused until staff re-verify the updated application and assign it for review.',
                  style: TextStyle(color: CoopColors.danger),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (var i = 0; i < 4; i++)
                    ChoiceChip(
                      label: Text(
                        [
                          'Loan Details',
                          'Requirements',
                          'Committee Approvals',
                          'My Decision',
                        ][i],
                      ),
                      selected: _tab == i,
                      onSelected: (_) {
                        setState(() => _tab = i);
                      },
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  _details(packet),
                  _requirements(packet),
                  _approvals(packet),
                  _decision(packet),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Text(
                    '${packet.assignment.approved ?? 0} of ${packet.assignment.total ?? 0} approvals',
                    style: const TextStyle(color: CoopColors.secondaryInk),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh, size: 17),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ),
          ]);
        },
      ),
    ),
  );

  Widget _shell(BuildContext context, String title, List<Widget> children) =>
      Column(
        children: [
          ListTile(
            title: Text(title, style: Theme.of(context).textTheme.titleLarge),
            trailing: IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          const Divider(height: 1),
          ...children,
        ],
      );

  Widget _details(CommitteePacketSummary packet) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      _card('Application summary', [
        _detail('Borrower', packet.assignment.applicant),
        _detail('Member ID', packet.assignment.memberNumber),
        _detail('Application', packet.assignment.applicationId),
        _detail('Loan type', packet.assignment.loanType),
        _detail('Loan amount', committeeMoney(packet.assignment.amount)),
        _detail(
          'Loan term',
          packet.summary['tenureMonths'] == null
              ? 'Not recorded'
              : '${packet.summary['tenureMonths']} months',
        ),
        _detail(
          'My approval position',
          _position(packet.assignment.signatoryRole, packet.assignment.committeeMemberNumber),
        ),
        _detail('Assigned on', committeeDate(packet.assignment.assignedAt)),
        if (packet.assignment.dueAt != null)
          _detail('Review due', committeeDate(packet.assignment.dueAt!)),
      ]),
      if (packet.summary['purpose'] is String &&
          (packet.summary['purpose'] as String).isNotEmpty)
        _card('Loan purpose', [
          SelectableText(packet.summary['purpose'] as String),
        ]),
      if (packet.findings.isNotEmpty)
        _card('Staff verification notes', [SelectableText(packet.findings)]),
      _card('Staff verification checklist', [_staffChecks(packet.staffChecks)]),
      if (packet.myDecision != null)
        _card('My recorded decision', [_recordedDecision(packet.myDecision!)]),
    ],
  );

  Widget _requirements(CommitteePacketSummary packet) {
    final counts = {
      'borrower': _evidenceCount(packet.consentSummary, 'Borrower consent'),
      'co_maker': _evidenceCount(packet.consentSummary, 'co-maker consent'),
      'witness': _evidenceCount(packet.consentSummary, 'witness attestations'),
    };
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _card(
          'Required documents',
          packet.documents.isEmpty
              ? [const Text('No documents are assigned to this packet.')]
              : [
                  for (final document in packet.documents)
                    _documentCard(packet, document),
                ],
        ),
        _card('Consent and witness evidence', [
          if (packet.stale)
            const Text(
              'Packet needs re-verification.',
              style: TextStyle(color: CoopColors.danger),
            ),
          for (final entry in const [
            ('borrower', 'Borrower consent', 'Accepted'),
            ('co_maker', 'Co-maker consent', 'Approved'),
            ('witness', 'Witness names', 'Names recorded'),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entry.$2),
              subtitle: Text(
                counts[entry.$1] == 0
                    ? 'Not recorded'
                    : '${entry.$3} · ${counts[entry.$1]} record(s)',
              ),
              trailing: TextButton(
                onPressed: counts[entry.$1] == 0
                    ? null
                    : () => _showEvidence(packet, entry.$1),
                child: const Text('View evidence'),
              ),
            ),
        ]),
      ],
    );
  }

  Widget _approvals(CommitteePacketSummary packet) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      if (packet.assignment.stage == 'BOD')
        _card(
          'CRECOM confirmations · ${packet.crecomApprovals.length} of 3',
          packet.crecomApprovals.isEmpty
              ? [
                  const Text(
                    'The authenticated review service has not returned CRECOM confirmations for this packet.',
                  ),
                ]
              : [
                  for (final row in packet.crecomApprovals)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(row['reviewer']?.toString() ?? 'Reviewer'),
                      subtitle: Text(
                        '${_position(row['signatoryRole']?.toString(), row['committeeMemberNumber'] is num ? (row['committeeMemberNumber'] as num).toInt() : null)} · ${row['decision'] ?? 'Decision not recorded'}',
                      ),
                      trailing: Text(
                        row['createdAt'] is String
                            ? committeeDate(row['createdAt'] as String)
                            : '—',
                      ),
                    ),
                ],
        ),
      _card(
        '${packet.assignment.stage} approval progress',
        packet.assignment.approvalReviewers.isEmpty
            ? [
                const Text(
                  'Approval progress is unavailable. Refresh to retry.',
                ),
              ]
            : [
                for (final reviewer in packet.assignment.approvalReviewers)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      reviewer.reviewer ?? 'Awaiting reviewer decision',
                    ),
                    subtitle: Text(
                      '${reviewer.position ?? 'Position not recorded'}${reviewer.memberNumber == null ? '' : ' · Member ${reviewer.memberNumber}'}',
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(reviewer.decision == 'approve' ? 'Approved' : reviewer.decision == 'reject' ? 'Rejected' : reviewer.state.replaceAll('_', ' ')),
                        if (reviewer.decidedAt != null) Text(committeeDate(reviewer.decidedAt!), style: const TextStyle(fontSize: 11, color: CoopColors.secondaryInk)),
                      ],
                    ),
                  ),
              ],
      ),
      _card('Committee sequence', [
        Text(
          packet.assignment.stage == 'CRECOM'
              ? 'All three CRECOM reviewers must approve before BOD review. BOD chairperson review remains required for every loan.'
              : 'The BOD chairperson reviews after all three CRECOM approvals. The Super Admin records the final decision afterward.',
        ),
      ]),
    ],
  );

  Widget _decision(CommitteePacketSummary packet) {
    final confirmed = _crecomReady(packet.crecomApprovals);
    final reviewOpen =
        packet.cycleStatus == 'open' &&
        [
          'assigned',
          'awaiting_clarification',
        ].contains(packet.assignment.state) &&
        packet.myDecision == null;
    final canDecide =
        packet.canRespond &&
        !packet.stale &&
        (packet.assignment.stage != 'BOD' || confirmed);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (packet.assignment.stage == 'BOD' &&
            !confirmed &&
            packet.myDecision == null)
          _card('BOD review is waiting', [
            const Text(
              'A BOD decision is paused until all three CRECOM reviewers have recorded valid approvals for this application version.',
            ),
          ]),
        if (packet.myDecision != null)
          _card('My recorded decision', [
            _recordedDecision(packet.myDecision!),
          ]),
        if (packet.myDecision == null && reviewOpen)
          _card('Submit my decision', [
            const Text(
              'Review the application details and requirements before confirming a response with your account password.',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: canDecide
                      ? () => _showDecision(packet, 'approve')
                      : null,
                  icon: const Icon(Icons.check),
                  label: const Text('Approve application'),
                ),
                FilledButton.icon(
                  onPressed: canDecide
                      ? () => _showDecision(packet, 'reject')
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: CoopColors.danger,
                  ),
                  icon: const Icon(Icons.close),
                  label: const Text('Reject application'),
                ),
                OutlinedButton.icon(
                  onPressed: canDecide
                      ? () => _showDecision(packet, 'clarify')
                      : null,
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Request clarification'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showDecision(packet, 'recuse'),
                  icon: const Icon(Icons.person_off_outlined),
                  label: const Text('Unable to review'),
                ),
              ],
            ),
          ]),
        if (!reviewOpen && packet.myDecision == null)
          _card('Review unavailable', [
            Text(
              '${packet.assignment.decisionLabel}. No decision is available to submit for the current assignment state.',
            ),
          ]),
        if (packet.thread.isNotEmpty)
          _card('My clarification history', [
            for (final item in packet.thread)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${(item['action'] ?? 'Review event').toString().replaceAll('_', ' ')} · ${item['actor'] ?? ''}',
                ),
                subtitle: Text(
                  '${item['reason'] ?? ''}\n${item['createdAt'] is String ? committeeDate(item['createdAt'] as String) : ''}',
                ),
              ),
          ]),
      ],
    );
  }

  Widget _documentCard(
    CommitteePacketSummary packet,
    Map<String, dynamic> document,
  ) {
    final comments = packet.documentComments
        .where(
          (comment) =>
              comment['documentId'] == document['documentId'] &&
              comment['versionId'] == document['versionId'],
        )
        .toList();
    return _DocumentComments(
      repository: widget.repository,
      assignmentId: widget.assignmentId,
      document: document,
      comments: comments,
      onSaved: _refresh,
    );
  }

  Future<void> _showEvidence(CommitteePacketSummary packet, String kind) =>
      showDialog<void>(
        context: context,
        builder: (_) => _EvidenceDialog(
          repository: widget.repository,
          assignmentId: widget.assignmentId,
          kind: kind,
          staffChecks: packet.staffChecks,
        ),
      );
  Future<void> _showDecision(
    CommitteePacketSummary packet,
    String operation,
  ) async {
    final recorded = await showDialog<bool>(
      context: context,
      builder: (_) => _CommitteeDecisionDialog(
        repository: widget.repository,
        packet: packet,
        operation: operation,
      ),
    );
    if (recorded == true && mounted) {
      setState(() {
        _notice = 'Your response was recorded.';
        _future = widget.repository.loadPacket(widget.assignmentId);
      });
      await widget.onUpdated?.call();
    }
  }

  Widget _recordedDecision(Map<String, dynamic> decision) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '${decision['decision'] == 'approve' ? 'Approved' : 'Rejected'} · ${decision['reviewer'] ?? 'Confirmed reviewer'}',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      if (decision['createdAt'] is String)
        Text(committeeDate(decision['createdAt'] as String)),
      if (decision['reason'] is String &&
          (decision['reason'] as String).isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(decision['reason'] as String),
        ),
      SelectableText(
        'Reference: ${decision['id'] ?? 'Not recorded'}${decision['method'] == 'account_password' ? ' · Confirmed with account password' : ''}',
      ),
      const Text('Your confirmed decision cannot be edited.'),
    ],
  );
  Widget _staffChecks(Map<String, dynamic>? checks) {
    final values = checks?['checks'] is Map
        ? checks!['checks'] as Map
        : const {};
    final verified = checks?['verified'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          verified
              ? 'Verified by admin'
              : checks?['updateRequired'] == true
              ? 'Database update required'
              : 'Verification unavailable',
          style: TextStyle(
            color: verified ? CoopColors.primary : CoopColors.danger,
            fontWeight: FontWeight.w700,
          ),
        ),
        for (final item in const [
          ('identity', 'Identity checked'),
          ('eligibility', 'Eligibility and affordability checked'),
          ('terms', 'Loan terms checked'),
        ])
          Row(
            children: [
              Icon(
                verified && values[item.$1] == true
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(item.$2),
            ],
          ),
        if (checks?['verifiedByName'] is String)
          Text('Verified by ${checks!['verifiedByName']} · ${_position(checks['verifiedByRole']?.toString(), null)} · ${checks['verifiedAt'] is String ? committeeDate(checks['verifiedAt'] as String) : ''}'),
      ],
    );
  }

  String _position(String? role, int? number) => switch (role) {
    'crecom_member' => 'CRECOM Member${number == null ? '' : ' $number'}',
    'crecom_chairperson' => 'CRECOM Chairperson',
    'bod_chairperson' => 'BOD Chairperson',
    'admin' => 'Administrator',
    'super_admin' => 'Super Administrator',
    _ => 'Position not recorded',
  };

  int _evidenceCount(String summary, String label) {
    final match = RegExp(
      '${RegExp.escape(label)}:\\s*(\\d+)',
      caseSensitive: false,
    ).firstMatch(summary);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  bool _crecomReady(List<Map<String, dynamic>> rows) {
    final approvals = rows
        .where((row) => row['decision'] == 'approve')
        .toList();
    final members = approvals
        .where((row) => row['signatoryRole'] == 'crecom_member')
        .toList();
    return rows.length == 3 &&
        approvals.length == 3 &&
        members.length == 2 &&
        members.map((row) => row['committeeMemberNumber']).toSet().length ==
            2 &&
        members.every((row) => [1, 2].contains(row['committeeMemberNumber'])) &&
        approvals
                .where((row) => row['signatoryRole'] == 'crecom_chairperson')
                .length ==
            1;
  }

  Widget _card(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 170,
          child: Text(
            label,
            style: const TextStyle(color: CoopColors.secondaryInk),
          ),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );
}

class _EvidenceDialog extends StatefulWidget {
  const _EvidenceDialog({
    required this.repository,
    required this.assignmentId,
    required this.kind,
    required this.staffChecks,
  });
  final CommitteeRepository repository;
  final String assignmentId, kind;
  final Map<String, dynamic>? staffChecks;
  @override
  State<_EvidenceDialog> createState() => _EvidenceDialogState();
}

class _EvidenceDialogState extends State<_EvidenceDialog> {
  late Future<List<Map<String, dynamic>>> _future = widget.repository
      .loadEvidence(widget.assignmentId, widget.kind);
  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 700),
      child: Column(
        children: [
          ListTile(
            title: Text(
              {
                    'borrower': 'Borrower consent',
                    'co_maker': 'Co-maker consent',
                    'witness': 'Witness names',
                  }[widget.kind] ??
                  'Recorded evidence',
            ),
            trailing: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Consent evidence could not be loaded.'),
                        TextButton(
                          onPressed: () => setState(
                            () => _future = widget.repository.loadEvidence(
                              widget.assignmentId,
                              widget.kind,
                            ),
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                if (!snapshot.hasData)
                  return const Center(child: CircularProgressIndicator());
                final records = snapshot.data!;
                final visible = widget.kind == 'witness'
                    ? _uniqueWitnesses(records).take(2).toList()
                    : records;
                if (visible.isEmpty)
                  return const Center(
                    child: Text(
                      'No evidence records found for this assigned packet.',
                    ),
                  );
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (var i = 0; i < visible.length; i++)
                      _evidenceCard(visible[i], i),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
  List<Map<String, dynamic>> _uniqueWitnesses(
    List<Map<String, dynamic>> records,
  ) {
    final seen = <String>{};
    return records.where((record) {
      final name = (record['subject_name'] ?? record['subject_reference'] ?? '')
          .toString()
          .trim();
      return name.isNotEmpty && seen.add(name.toLowerCase());
    }).toList();
  }

  Widget _evidenceCard(Map<String, dynamic> record, int index) {
    final name =
        (record['subject_name'] ??
                record['subject_reference'] ??
                'Name not recorded')
            .toString();
    if (widget.kind == 'witness')
      return Card(
        child: ListTile(
          title: Text('Witness ${index + 1}'),
          subtitle: SelectableText(name),
        ),
      );
    final entries = record.entries
        .where(
          (entry) => entry.value != null && entry.value.toString().isNotEmpty,
        )
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (final entry in entries)
              if (entry.key != 'terms_text')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text('${_label(entry.key)}: ${entry.value}'),
                ),
            if (record['terms_text'] is String)
              ExpansionTile(
                title: const Text('View accepted terms'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(record['terms_text'] as String),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _label(String key) => key
      .replaceAll('_', ' ')
      .replaceFirstMapped(RegExp(r'^.'), (m) => m[0]!.toUpperCase());
}

class _DocumentComments extends StatefulWidget {
  const _DocumentComments({
    required this.repository,
    required this.assignmentId,
    required this.document,
    required this.comments,
    required this.onSaved,
  });
  final CommitteeRepository repository;
  final String assignmentId;
  final Map<String, dynamic> document;
  final List<Map<String, dynamic>> comments;
  final VoidCallback onSaved;
  @override
  State<_DocumentComments> createState() => _DocumentCommentsState();
}

class _DocumentCommentsState extends State<_DocumentComments> {
  final _controller = TextEditingController();
  bool _editing = false, _busy = false;
  String? _error, _notice;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final comment = _controller.text.trim();
    if (comment.isEmpty || comment.length > 2000 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.repository.saveComment(
        assignmentId: widget.assignmentId,
        documentId: widget.document['documentId'].toString(),
        versionId: widget.document['versionId'] is String
            ? widget.document['versionId'] as String
            : null,
        comment: comment,
        requestId: _uuid(),
      );
      _controller.clear();
      _editing = false;
      _notice = 'Comment saved.';
      widget.onSaved();
    } catch (error) {
      _error = error.toString();
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    final docName = doc['name']?.toString() ?? 'Assigned document';
    final kind =
        doc['kind']?.toString().replaceAll('_', ' ') ?? 'Required document';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            kind,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(docName),
          trailing: Wrap(
            children: [
              TextButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _FileDialog(
                    repository: widget.repository,
                    assignmentId: widget.assignmentId,
                    document: doc,
                  ),
                ),
                icon: const Icon(Icons.open_in_new, size: 17),
                label: const Text('View document'),
              ),
              IconButton(
                tooltip: 'Add comment',
                onPressed: () => setState(() => _editing = !_editing),
                icon: const Icon(Icons.comment_outlined),
              ),
            ],
          ),
        ),
        for (final comment in widget.comments)
          ListTile(
            contentPadding: const EdgeInsets.only(left: 8),
            dense: true,
            title: SelectableText(comment['comment']?.toString() ?? ''),
            subtitle: Text(
              '${comment['reviewer'] ?? 'Reviewer'} · ${comment['createdAt'] is String ? committeeDate(comment['createdAt'] as String) : ''}',
            ),
          ),
        if (_notice != null)
          Text(_notice!, style: const TextStyle(color: CoopColors.primary)),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: CoopColors.danger)),
        if (_editing)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'Add a note about this document…',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save'),
              ),
            ],
          ),
      ],
    );
  }
}

class _FileDialog extends StatefulWidget {
  const _FileDialog({
    required this.repository,
    required this.assignmentId,
    required this.document,
  });
  final CommitteeRepository repository;
  final String assignmentId;
  final Map<String, dynamic> document;
  @override
  State<_FileDialog> createState() => _FileDialogState();
}

class _FileDialogState extends State<_FileDialog> {
  late Future<Map<String, dynamic>> _future = widget.repository.loadFile(
    widget.assignmentId,
    widget.document,
  );
  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520, maxHeight: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              widget.document['name']?.toString() ?? 'Assigned document',
            ),
            trailing: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<Map<String, dynamic>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return Center(
                    child: Text(
                      'Assigned file could not be opened. ${snapshot.error}',
                    ),
                  );
                if (!snapshot.hasData)
                  return const Center(child: CircularProgressIndicator());
                final link = snapshot.data!;
                final uri = Uri.tryParse(link['url']?.toString() ?? '');
                if (uri == null || !uri.hasScheme)
                  return const Center(child: Text('The file link is invalid.'));
                return Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(link['name']?.toString() ?? 'Assigned document'),
                      const SizedBox(height: 12),
                      Link(
                        uri: uri,
                        target: LinkTarget.blank,
                        builder: (context, followLink) => FilledButton.icon(
                          onPressed: followLink,
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Open original'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'This private link expires after a short time. Refresh the packet if it expires.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: CoopColors.secondaryInk),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
}

class _CommitteeDecisionDialog extends StatefulWidget {
  const _CommitteeDecisionDialog({
    required this.repository,
    required this.packet,
    required this.operation,
  });
  final CommitteeRepository repository;
  final CommitteePacketSummary packet;
  final String operation;
  @override
  State<_CommitteeDecisionDialog> createState() =>
      _CommitteeDecisionDialogState();
}

class _CommitteeDecisionDialogState extends State<_CommitteeDecisionDialog> {
  final _reason = TextEditingController(), _password = TextEditingController();
  bool _confirmed = false, _busy = false;
  String? _error, _requestKey;
  String _requestId = _uuid();
  bool get _decision => ['approve', 'reject'].contains(widget.operation);
  @override
  void dispose() {
    _reason.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reason.text.trim(), password = _password.text;
    if (widget.operation != 'approve' && reason.isEmpty) {
      setState(
        () => _error = widget.operation == 'clarify'
            ? 'Enter the clarification needed.'
            : 'Enter a specific reason.',
      );
      return;
    }
    if (reason.length > 2000) {
      setState(() => _error = 'Enter a reason of up to 2,000 characters.');
      return;
    }
    if (_decision && !_confirmed) {
      setState(() => _error = 'Confirm your decision for this application.');
      return;
    }
    if (password.isEmpty || password.length > 1024) {
      setState(() => _error = 'Enter your account password.');
      return;
    }
    final input = <String, dynamic>{
      'operation': widget.operation,
      'applicationId': widget.packet.assignment.applicationId,
      'revision': widget.packet.appRevision,
      'stateHash': widget.packet.stateHash,
      'payload': {
        'assignmentId': widget.packet.assignment.id,
        'reason': reason,
        if (_decision) 'confirmed': true,
      },
    };
    final key = jsonEncode(input);
    if (_requestKey != key) {
      _requestKey = key;
      _requestId = _uuid();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.submitReview({
        ...input,
        'requestId': _requestId,
        'password': password,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted)
        setState(() {
          _error = error.toString();
          _password.clear();
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final packet = widget.packet;
    final title =
        {
          'approve': 'Confirm my approval',
          'reject': 'Confirm my rejection',
          'clarify': 'Request clarification',
          'recuse': 'Unable to review',
        }[widget.operation] ??
        'Confirm review response';
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${packet.assignment.applicant} · ${packet.assignment.applicationId}',
              ),
              trailing: IconButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.all(20),
                shrinkWrap: true,
                children: [
                  Text(
                    '${packet.assignment.stage} review · ${packet.assignment.signatoryRole ?? 'Position not recorded'}${packet.assignment.committeeMemberNumber == null ? '' : ' ${packet.assignment.committeeMemberNumber}'}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  if (widget.operation != 'approve')
                    TextField(
                      controller: _reason,
                      maxLength: 2000,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: widget.operation == 'clarify'
                            ? 'Clarification needed'
                            : widget.operation == 'reject'
                            ? 'Reason shown to the member'
                            : 'Reason',
                      ),
                    ),
                  if (_decision) ...[
                    const Text(
                      'Your decision will be recorded with your reviewer account, approval position, application version and timestamp. It cannot be edited after confirmation.',
                      style: TextStyle(color: CoopColors.secondaryInk),
                    ),
                    CheckboxListTile(
                      value: _confirmed,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _confirmed = v == true),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        'I reviewed this application and its requirements and confirm my ${widget.operation == 'approve' ? 'approval' : 'rejection'} for this application.',
                      ),
                    ),
                  ] else
                    Text(
                      widget.operation == 'clarify'
                          ? 'Your review pauses until staff answer. Changes to documents or terms require staff to verify the application again.'
                          : 'Your reason stays in history. Staff must assign an eligible replacement holding the same position before the panel can finish.',
                      style: const TextStyle(color: CoopColors.secondaryInk),
                    ),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    maxLength: 1024,
                    decoration: const InputDecoration(
                      labelText: 'Your account password',
                    ),
                  ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: const TextStyle(color: CoopColors.danger),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _busy
                          ? 'Recording…'
                          : _decision
                          ? 'Record my decision'
                          : 'Confirm request',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _uuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
