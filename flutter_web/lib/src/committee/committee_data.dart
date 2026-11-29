import 'package:intl/intl.dart';

import '../api/portal_api.dart';

class CommitteeAssignment {
  const CommitteeAssignment({
    required this.id,
    required this.applicationId,
    required this.applicant,
    required this.memberNumber,
    required this.loanType,
    required this.amount,
    required this.stage,
    required this.cycle,
    required this.state,
    required this.assignedAt,
    required this.dueAt,
    required this.responded,
    required this.assigned,
    required this.approved,
    required this.rejected,
    required this.total,
    required this.myDecision,
    required this.crecomApproved,
    required this.crecomConfirmationCount,
    required this.approvalReviewers,
    required this.signatoryRole,
    required this.committeeMemberNumber,
    required this.packetVersion,
  });

  final String id;
  final String applicationId;
  final String applicant;
  final String memberNumber;
  final String loanType;
  final double amount;
  final String stage;
  final int cycle;
  final String state;
  final String assignedAt;
  final String? dueAt;
  final int responded;
  final int assigned;
  final int? approved;
  final int? rejected;
  final int? total;
  final String? myDecision;
  final int? crecomApproved;
  final int? crecomConfirmationCount;
  final List<CommitteeApprovalEntry> approvalReviewers;
  final String? signatoryRole;
  final int? committeeMemberNumber;
  final int packetVersion;

  String get decisionLabel => switch (myDecision) {
    'approve' => 'Approved',
    'reject' => 'Rejected',
    _ => switch (state) {
      'assigned' => 'Pending Review',
      'decision_recorded' => 'Decision Submitted',
      'awaiting_clarification' => 'Clarification Requested',
      'recused' => 'Unable to Review',
      'reassigned' => 'Reassigned',
      'cancelled' => 'Closed',
      _ => 'Pending Review',
    },
  };

  String get approvalLabel {
    if (approved == null || rejected == null || total == null) {
      return 'Approval progress unavailable';
    }
    if (rejected! > 0) return 'Rejected · staff action needed';
    return '$approved of $total approved';
  }

  factory CommitteeAssignment.fromJson(dynamic value) {
    if (value is! Map)
      throw const FormatException('Invalid committee assignment.');
    final row = value;
    final progress = row['approvalProgress'] is Map
        ? row['approvalProgress'] as Map
        : const {};
    final confirmations = row['crecomConfirmations'] is List
        ? row['crecomConfirmations'] as List
        : const [];
    final reviewers = progress['reviewers'] is List
        ? (progress['reviewers'] as List)
              .whereType<Map>()
              .map(CommitteeApprovalEntry.fromJson)
              .toList(growable: false)
        : const <CommitteeApprovalEntry>[];
    final amount = _number(row['amount']);
    final assignedAt = row['assignedAt'];
    if (row['id'] is! String ||
        row['applicationId'] is! String ||
        row['applicant'] is! String ||
        row['memberNumber'] is! String ||
        row['loanType'] is! String ||
        amount == null ||
        !['CRECOM', 'BOD'].contains(row['stage']) ||
        row['state'] is! String ||
        assignedAt is! String ||
        DateTime.tryParse(assignedAt) == null) {
      throw const FormatException(
        'The committee service returned an incomplete assignment.',
      );
    }
    final dueAt = row['dueAt'];
    return CommitteeAssignment(
      id: row['id'] as String,
      applicationId: row['applicationId'] as String,
      applicant: row['applicant'] as String,
      memberNumber: row['memberNumber'] as String,
      loanType: row['loanType'] as String,
      amount: amount,
      stage: row['stage'] as String,
      cycle: _integer(row['cycle']) ?? 1,
      state: row['state'] as String,
      assignedAt: assignedAt,
      dueAt: dueAt is String ? dueAt : null,
      responded: _integer(row['responded']) ?? 0,
      assigned: _integer(row['assigned']) ?? 0,
      approved: _integer(progress['approved']),
      rejected: _integer(progress['rejected']),
      total: _integer(progress['total']),
      myDecision: row['myDecision'] is String
          ? row['myDecision'] as String
          : null,
      crecomApproved: _confirmationApprovals(confirmations),
      crecomConfirmationCount: confirmations.length,
      approvalReviewers: reviewers,
      signatoryRole: row['signatoryRole'] is String
          ? row['signatoryRole'] as String
          : null,
      committeeMemberNumber: _integer(row['committeeMemberNumber']),
      packetVersion: _integer(row['packetVersion']) ?? 1,
    );
  }
}

class CommitteeApprovalEntry {
  const CommitteeApprovalEntry({
    required this.id,
    required this.reviewer,
    required this.position,
    required this.memberNumber,
    required this.state,
    required this.decision,
    required this.decidedAt,
  });
  final String id, state;
  final String? reviewer, position, decision, decidedAt;
  final int? memberNumber;
  factory CommitteeApprovalEntry.fromJson(Map value) => CommitteeApprovalEntry(
    id: value['id']?.toString() ?? '',
    reviewer: value['reviewer'] is String ? value['reviewer'] as String : null,
    position: value['position'] is String ? value['position'] as String : null,
    memberNumber: _integer(value['memberNumber']),
    state: value['state']?.toString() ?? 'assigned',
    decision: value['decision'] is String ? value['decision'] as String : null,
    decidedAt: value['decidedAt'] is String
        ? value['decidedAt'] as String
        : null,
  );
}

class CommitteeDecision {
  const CommitteeDecision({
    required this.id,
    required this.assignmentId,
    required this.applicationId,
    required this.decision,
    required this.reason,
    required this.createdAt,
    required this.accessAvailable,
  });

  final String id;
  final String assignmentId;
  final String applicationId;
  final String decision;
  final String? reason;
  final String createdAt;
  final bool accessAvailable;

  factory CommitteeDecision.fromJson(dynamic value) {
    if (value is! Map)
      throw const FormatException('Invalid committee decision.');
    final row = value;
    final createdAt = row['createdAt'];
    if (row['id'] is! String ||
        row['assignmentId'] is! String ||
        row['applicationId'] is! String ||
        row['decision'] is! String ||
        createdAt is! String ||
        DateTime.tryParse(createdAt) == null) {
      throw const FormatException(
        'The committee service returned an incomplete decision.',
      );
    }
    return CommitteeDecision(
      id: row['id'] as String,
      assignmentId: row['assignmentId'] as String,
      applicationId: row['applicationId'] as String,
      decision: row['decision'] as String,
      reason: row['reason'] is String ? row['reason'] as String : null,
      createdAt: createdAt,
      accessAvailable: row['accessAvailable'] != false,
    );
  }
}

class CommitteeWorkspaceData {
  const CommitteeWorkspaceData({
    required this.assignments,
    required this.history,
    required this.assignedCount,
    required this.pendingCount,
    required this.waitingCount,
    required this.completedCount,
  });
  final List<CommitteeAssignment> assignments;
  final List<CommitteeDecision> history;
  final int assignedCount;
  final int pendingCount;
  final int waitingCount;
  final int completedCount;

  factory CommitteeWorkspaceData.fromJson(dynamic value) {
    if (value is! Map ||
        value['assignments'] is! List ||
        value['history'] is! List) {
      throw const FormatException(
        'The committee service returned incomplete workspace data.',
      );
    }
    final counts = value['counts'] is Map ? value['counts'] as Map : const {};
    return CommitteeWorkspaceData(
      assignments: (value['assignments'] as List)
          .map(CommitteeAssignment.fromJson)
          .toList(growable: false),
      history: (value['history'] as List)
          .map(CommitteeDecision.fromJson)
          .toList(growable: false),
      assignedCount: _integer(counts['assigned']) ?? 0,
      pendingCount: _integer(counts['pending']) ?? 0,
      waitingCount: _integer(counts['waiting']) ?? 0,
      completedCount: _integer(counts['completed']) ?? 0,
    );
  }
}

class CommitteePacketSummary {
  const CommitteePacketSummary({
    required this.assignment,
    required this.summary,
    required this.findings,
    required this.consentSummary,
    required this.documents,
    required this.crecomApprovals,
    required this.canRespond,
    required this.appRevision,
    required this.stateHash,
    required this.stale,
    required this.requiredApprovals,
    required this.reviewerTarget,
    required this.cycleStatus,
    required this.myDecision,
    required this.thread,
    required this.documentComments,
    required this.staffChecks,
  });
  final CommitteeAssignment assignment;
  final Map<String, dynamic> summary;
  final String findings;
  final String consentSummary;
  final List<Map<String, dynamic>> documents;
  final List<Map<String, dynamic>> crecomApprovals;
  final bool canRespond;
  final int appRevision, requiredApprovals, reviewerTarget;
  final String stateHash, cycleStatus;
  final bool stale;
  final Map<String, dynamic>? myDecision, staffChecks;
  final List<Map<String, dynamic>> thread, documentComments;

  factory CommitteePacketSummary.fromJson(dynamic value) {
    if (value is! Map || value['assignment'] is! Map) {
      throw const FormatException(
        'The assigned application packet is incomplete.',
      );
    }
    final assignment = CommitteeAssignment.fromJson(value['assignment']);
    final summary = value['summary'] is Map
        ? Map<String, dynamic>.from(value['summary'] as Map)
        : const <String, dynamic>{};
    final documents = value['documents'] is List
        ? (value['documents'] as List)
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList(growable: false)
        : const <Map<String, dynamic>>[];
    final approvals = value['crecomConfirmations'] is List
        ? (value['crecomConfirmations'] as List)
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList(growable: false)
        : const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> maps(String key) => value[key] is List
        ? (value[key] as List)
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList(growable: false)
        : const <Map<String, dynamic>>[];
    return CommitteePacketSummary(
      assignment: assignment,
      summary: summary,
      findings: value['findings'] is String ? value['findings'] as String : '',
      consentSummary: value['consentSummary'] is String
          ? value['consentSummary'] as String
          : '',
      documents: documents,
      crecomApprovals: approvals,
      canRespond: value['canRespond'] == true,
      appRevision: _integer(value['appRevision']) ?? 0,
      stateHash: value['stateHash']?.toString() ?? '',
      stale: value['stale'] == true,
      requiredApprovals: _integer(value['requiredApprovals']) ?? 0,
      reviewerTarget: _integer(value['reviewerTarget']) ?? 0,
      cycleStatus: value['cycleStatus']?.toString() ?? 'open',
      myDecision: value['myDecision'] is Map
          ? Map<String, dynamic>.from(value['myDecision'] as Map)
          : null,
      thread: maps('thread'),
      documentComments: maps('documentComments'),
      staffChecks: value['staffChecks'] is Map
          ? Map<String, dynamic>.from(value['staffChecks'] as Map)
          : null,
    );
  }
}

class CommitteeRepository {
  CommitteeRepository({PortalApi? api}) : _api = api ?? PortalApi();
  final PortalApi _api;

  Future<CommitteeWorkspaceData> load() async =>
      CommitteeWorkspaceData.fromJson(
        await _api.get('/api/committee?operation=workspace'),
      );

  Future<CommitteePacketSummary> loadPacket(
    String assignmentId,
  ) async => CommitteePacketSummary.fromJson(
    await _api.get(
      '/api/committee?operation=packet&assignmentId=${Uri.encodeComponent(assignmentId)}',
    ),
  );

  Future<List<Map<String, dynamic>>> loadEvidence(
    String assignmentId,
    String kind,
  ) async {
    final data = await _api.get(
      '/api/committee?operation=evidence&assignmentId=${Uri.encodeComponent(assignmentId)}&kind=${Uri.encodeComponent(kind)}',
    );
    if (data is! Map || data['records'] is! List)
      throw const FormatException('Recorded evidence is unavailable.');
    return (data['records'] as List)
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> loadFile(
    String assignmentId,
    Map<String, dynamic> document,
  ) async {
    final query = <String, String>{
      'operation': 'file',
      'assignmentId': assignmentId,
      'documentId': document['documentId']?.toString() ?? '',
    };
    if (document['versionId'] is String)
      query['versionId'] = document['versionId'] as String;
    final result = await _api.get(
      '/api/committee?${Uri(queryParameters: query).query}',
    );
    if (result is! Map)
      throw const FormatException('The assigned file link is unavailable.');
    return Map<String, dynamic>.from(result);
  }

  Future<void> saveComment({
    required String assignmentId,
    required String documentId,
    required String? versionId,
    required String comment,
    required String requestId,
  }) async {
    await _api.post(
      '/api/committee',
      body: {
        'operation': 'document_comment',
        'assignmentId': assignmentId,
        'documentId': documentId,
        'versionId': versionId,
        'comment': comment,
        'requestId': requestId,
      },
    );
  }

  Future<void> submitReview(Map<String, dynamic> body) async =>
      _api.post('/api/admin/reviews', body: body);
}

String committeeMoney(num value) => NumberFormat.currency(
  locale: 'en_PH',
  name: 'PHP',
  symbol: '₱',
  decimalDigits: 2,
).format(value);

String committeeDate(String value) => DateFormat(
  'MMM d, y · h:mm a',
  'en_PH',
).format(DateTime.parse(value).toUtc().add(const Duration(hours: 8)));

String _stageState(String value) => value.replaceAll('_', ' ');
double? _number(dynamic value) => value is num ? value.toDouble() : null;
int? _integer(dynamic value) => value is int
    ? value
    : value is num
    ? value.toInt()
    : null;

int? _confirmationApprovals(List<dynamic> confirmations) {
  if (confirmations.isEmpty) return null;
  return confirmations
      .whereType<Map>()
      .where((row) => row['decision'] == 'approve')
      .length;
}

String displayState(String value) => _stageState(value);
