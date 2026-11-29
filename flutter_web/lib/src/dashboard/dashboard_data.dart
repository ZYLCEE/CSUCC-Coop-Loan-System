import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _loanColumns =
    'application_id,member_name,loan_type,amount,status,date_submitted,date_approved,date_released,created_at,members:members!loan_applications_member_id_fkey(member_id,first_name,last_name,membership_type),verification:application_verifications!application_verifications_application_id_fkey(application_id)';
const _pageSize = 500;
const _releasedStatuses = ['released', 'overdue', 'completed'];
const _approvedStatuses = {'Approved', 'Released', 'Completed', 'Overdue'};
const _releasedStatusSet = {'Released', 'Completed', 'Overdue'};
const _knownLoanTypes = [
  'Regular Loan',
  'Emergency Loan',
  'Multi-Purpose Loan',
  'Quick Loan',
  'Educational Loan',
  'Medical Loan',
  'Livelihood Loan',
  'Appliance Loan',
  'Birthday Loan',
  'Anniversary Loan',
  'Fiesta Loan',
  'Bonus Loan',
];
const _chartColors = [
  0xFF5B7C99,
  0xFFD5A21B,
  0xFF0F8B8D,
  0xFF7C6A9B,
  0xFF145B3C,
  0xFFC47439,
];

enum ReportingPeriod { thisMonth, lastMonth, thisYear }

extension ReportingPeriodLabel on ReportingPeriod {
  String get label => switch (this) {
    ReportingPeriod.thisMonth => 'This Month',
    ReportingPeriod.lastMonth => 'Last Month',
    ReportingPeriod.thisYear => 'This Year',
  };
}

class ReportRange {
  const ReportRange({
    required this.start,
    required this.end,
    required this.label,
    required this.period,
  });
  final String start;
  final String end;
  final String label;
  final ReportingPeriod period;
}

class DashboardLoan {
  const DashboardLoan({
    required this.id,
    required this.member,
    required this.memberId,
    required this.type,
    required this.amount,
    required this.status,
    required this.isInitialPending,
    required this.submittedAt,
    required this.approvedAt,
    required this.releasedAt,
    required this.createdAt,
  });

  final String id;
  final String member;
  final String memberId;
  final String type;
  final double amount;
  final String status;
  final bool isInitialPending;
  final String submittedAt;
  final String? approvedAt;
  final String? releasedAt;
  final DateTime createdAt;
}

class ApplicationTrend {
  const ApplicationTrend({
    required this.month,
    required this.label,
    required this.submitted,
    required this.approved,
  });
  final String month;
  final String label;
  final int submitted;
  final int? approved;
}

class LoanTypeSlice {
  const LoanTypeSlice({
    required this.name,
    required this.count,
    required this.percentage,
    required this.color,
  });
  final String name;
  final int count;
  final double percentage;
  final int color;
}

class DashboardSummary {
  const DashboardSummary({
    required this.pending,
    required this.approvalDatesMissing,
    required this.releaseDatesMissing,
    required this.trends,
    required this.recent,
    required this.loanTypes,
    required this.loanTypesUnavailable,
  });
  final int pending;
  final bool approvalDatesMissing;
  final bool releaseDatesMissing;
  final List<ApplicationTrend> trends;
  final List<DashboardLoan> recent;
  final List<LoanTypeSlice> loanTypes;
  final bool loanTypesUnavailable;

  bool get hasTrends =>
      trends.any((item) => item.submitted > 0 || (item.approved ?? 0) > 0);
}

ReportRange reportRange(ReportingPeriod period, [DateTime? now]) {
  final manila = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
  var year = manila.year;
  var month = manila.month;
  if (period == ReportingPeriod.lastMonth) {
    month -= 1;
    if (month == 0) {
      month = 12;
      year -= 1;
    }
  }
  final startMonth = period == ReportingPeriod.thisYear ? 1 : month;
  final first = DateTime.utc(year, startMonth);
  final endDate = DateTime.utc(year, month + 1);
  final monthName = DateFormat('MMMM yyyy', 'en_PH').format(first);
  return ReportRange(
    start: _ymd(first),
    end: _ymd(endDate),
    label: period == ReportingPeriod.thisYear
        ? '$year year to date'
        : monthName,
    period: period,
  );
}

String formatPeso(num amount) => NumberFormat.currency(
  locale: 'en_PH',
  name: 'PHP',
  symbol: '₱',
  decimalDigits: 2,
).format(amount);

String formatSubmissionDate(String value) => DateFormat(
  'MMM d, y',
  'en_PH',
).format(DateTime.parse('${value}T00:00:00Z'));

String loanTypeLabel(String value) {
  final normalized = _loanTypeKey(value);
  for (final known in _knownLoanTypes) {
    if (_loanTypeKey(known) == normalized ||
        (normalized == 'education' && known == 'Educational Loan')) {
      return known;
    }
  }
  final label = value.trim();
  if (label.isEmpty) return 'Not recorded';
  if (label == 'Not recorded' ||
      RegExp(r'\bloans?$', caseSensitive: false).hasMatch(label)) {
    return label;
  }
  return '$label Loan';
}

String _loanTypeKey(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[-\s]+'), ' ')
    .replaceAll(RegExp(r' loans?$'), '');

class DashboardRepository {
  DashboardRepository({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;

  Future<List<DashboardLoan>> loadLoans() async {
    final loans = <String, DashboardLoan>{};
    int? expectedCount;
    var offset = 0;
    do {
      final response = await _client
          .from('loan_applications')
          .select(_loanColumns)
          .order('date_submitted', ascending: false)
          .order('created_at', ascending: false)
          .order('application_id')
          .range(offset, offset + _pageSize - 1)
          .count(CountOption.exact);
      final rows = response.data;
      final count = response.count;
      if (expectedCount != null && expectedCount != count) {
        throw Exception(
          'Loan records changed while loading. Please retry for an updated report.',
        );
      }
      expectedCount = count;
      for (final row in rows) {
        final loan = _parseLoan(row);
        if (loans.containsKey(loan.id)) {
          throw Exception(
            'Loan records changed while loading. Please retry for an updated report.',
          );
        }
        loans[loan.id] = loan;
      }
      offset += rows.length;
      if (rows.isEmpty && offset < expectedCount) {
        throw Exception('Some loan records could not be loaded. Please retry.');
      }
    } while (offset < expectedCount);
    return loans.values.toList(growable: false);
  }

  Future<int> loadActiveMembers() async {
    final session = _client.auth.currentSession;
    if (session == null) throw Exception('Sign in again to load accounts.');
    final response = await _client.functions.invoke(
      'list-admin-accounts',
      body: const {},
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
    );
    final data = response.data;
    if (data is! Map || data['success'] != true || data['accounts'] is! List) {
      throw Exception(
        'The secure account service returned an invalid response.',
      );
    }
    final ids = <String>{};
    for (final value in data['accounts'] as List) {
      if (value is! Map) {
        throw Exception('The account service returned an unsupported format.');
      }
      if (value['role'] == 'Member' &&
          value['status'] == 'Active' &&
          value['profileLinked'] == true &&
          value['authUserId'] is String) {
        ids.add(value['authUserId'] as String);
      }
    }
    return ids.length;
  }

  Future<double> loadCollections(ReportRange range) async {
    final seen = <String>{};
    int? expectedCount;
    var offset = 0;
    var totalCents = 0;
    do {
      final response = await _client
          .from('loan_payments')
          .select('id,payment_amount')
          .eq('payment_status', 'posted')
          .gte('payment_date', range.start)
          .lt('payment_date', range.end)
          .order('payment_date')
          .order('id')
          .range(offset, offset + _pageSize - 1)
          .count(CountOption.exact);
      final rows = response.data;
      final count = response.count;
      if (expectedCount != null && expectedCount != count) {
        throw Exception(
          'Payments changed while loading. Please retry for an updated total.',
        );
      }
      expectedCount = count;
      for (final value in rows) {
        if (value['id'] is! String || !(seen.add(value['id'] as String))) {
          throw Exception(
            'Payments changed while loading. Please retry for an updated total.',
          );
        }
        totalCents += _cents(value['payment_amount'], 'A posted payment');
        if (!totalCents.isSafeInteger) {
          throw Exception(
            'The collections total is outside the supported reporting range.',
          );
        }
      }
      offset += rows.length;
      if (rows.isEmpty && offset < expectedCount) {
        throw Exception(
          'Some posted payments could not be loaded. Please retry.',
        );
      }
    } while (offset < expectedCount);
    return totalCents / 100;
  }

  Future<double?> loadDisbursement(ReportRange range) async {
    final seen = <String>{};
    int? expectedCount;
    var offset = 0;
    var totalCents = 0;
    var incompleteHistory = false;
    do {
      final response = await _client
          .from('loan_applications')
          .select(
            'application_id,status,amount,date_released,processing_fee_amount_at_release,service_fee_amount_at_release,loan_insurance_premium_at_release',
          )
          .inFilter('status', _releasedStatuses)
          .order('application_id')
          .range(offset, offset + _pageSize - 1)
          .count(CountOption.exact);
      final rows = response.data;
      final count = response.count;
      if (expectedCount != null && expectedCount != count) {
        throw Exception(
          'Release records changed while loading. Please retry for an updated total.',
        );
      }
      expectedCount = count;
      for (final value in rows) {
        if (value['application_id'] is! String ||
            !(seen.add(value['application_id'] as String))) {
          throw Exception(
            'Release records changed while loading. Please retry for an updated total.',
          );
        }
        final releasedAt = value['date_released'];
        if (releasedAt == null) {
          incompleteHistory = true;
          continue;
        }
        _strictDate(releasedAt);
        if ((releasedAt as String).compareTo(range.start) < 0 ||
            releasedAt.compareTo(range.end) >= 0) {
          continue;
        }
        final processing = value['processing_fee_amount_at_release'];
        final service = value['service_fee_amount_at_release'];
        final insurance = value['loan_insurance_premium_at_release'];
        if (processing == null || service == null || insurance == null) {
          incompleteHistory = true;
          continue;
        }
        final net =
            _cents(value['amount'], 'A released loan') -
            _cents(processing, 'A processing fee') -
            _cents(service, 'A retention fee') -
            _cents(insurance, 'The LPPI premium');
        if (net < 0) {
          throw Exception(
            'A release fee exceeds its recorded principal. Reporting is unavailable.',
          );
        }
        totalCents += net;
        if (!totalCents.isSafeInteger) {
          throw Exception(
            'The net disbursement total is outside the supported reporting range.',
          );
        }
      }
      offset += rows.length;
      if (rows.isEmpty && offset < expectedCount) {
        throw Exception(
          'Some release records could not be loaded. Please retry.',
        );
      }
    } while (offset < expectedCount);
    return incompleteHistory ? null : totalCents / 100;
  }
}

DashboardLoan _parseLoan(dynamic value) {
  if (value is! Map) {
    throw Exception('Loan records have an unsupported format. Please retry.');
  }
  final row = value;
  final statusValue = (row['status'] is String ? row['status'] as String : '')
      .toLowerCase()
      .replaceAll('_', ' ');
  final status = switch (statusValue) {
    'pending' || 'under review' => 'Pending',
    'returned' => 'Returned',
    'approved' => 'Approved',
    'rejected' => 'Rejected',
    'released' => 'Released',
    'completed' => 'Completed',
    'overdue' => 'Overdue',
    _ => null,
  };
  final amount = _amount(row['amount']);
  final createdAt = row['created_at'];
  if (row['application_id'] is! String ||
      (row['application_id'] as String).isEmpty ||
      row['member_name'] is! String ||
      row['loan_type'] is! String ||
      status == null ||
      amount == null ||
      amount < 0 ||
      (amount * 100).round().abs() > 9007199254740991 ||
      createdAt is! String ||
      DateTime.tryParse(createdAt) == null) {
    throw Exception(
      'Loan records have an unsupported format. Reporting is unavailable.',
    );
  }
  final related = row['members'];
  final member = related is List
      ? (related.isNotEmpty && related.first is Map
            ? related.first as Map
            : null)
      : related is Map
      ? related
      : null;
  final names = member == null
      ? <String>[]
      : [member['first_name'], member['last_name']]
            .whereType<String>()
            .map((part) => part.trim())
            .where((part) => part.isNotEmpty)
            .toList();
  final verification = row['verification'];
  final hasVerification = verification is List
      ? verification.isNotEmpty
      : verification != null;
  return DashboardLoan(
    id: row['application_id'] as String,
    member: names.isEmpty ? row['member_name'] as String : names.join(' '),
    memberId: member?['member_id'] is String
        ? member!['member_id'] as String
        : '',
    type: row['loan_type'] as String,
    amount: amount,
    status: status,
    isInitialPending: statusValue == 'pending' && !hasVerification,
    submittedAt: _strictDate(row['date_submitted']),
    approvedAt: row['date_approved'] == null
        ? null
        : _strictDate(row['date_approved']),
    releasedAt: row['date_released'] == null
        ? null
        : _strictDate(row['date_released']),
    createdAt: DateTime.parse(createdAt),
  );
}

DashboardSummary summarizeLoans(List<DashboardLoan> source, ReportRange range) {
  final unique = <String, DashboardLoan>{};
  for (final loan in source) {
    unique[loan.id] = loan;
  }
  final loans = unique.values.toList();
  final approvalDatesMissing = loans.any(
    (loan) =>
        _approvedStatuses.contains(loan.status) && loan.approvedAt == null,
  );
  final releaseDatesMissing = loans.any(
    (loan) =>
        _releasedStatusSet.contains(loan.status) && loan.releasedAt == null,
  );
  final months = <ApplicationTrend>[];
  var cursor = DateTime.utc(
    int.parse(range.start.substring(0, 4)),
    int.parse(range.start.substring(5, 7)),
  );
  final end = DateTime.utc(
    int.parse(range.end.substring(0, 4)),
    int.parse(range.end.substring(5, 7)),
  );
  while (cursor.isBefore(end)) {
    months.add(
      ApplicationTrend(
        month: DateFormat('yyyy-MM').format(cursor),
        label: DateFormat('MMM', 'en_PH').format(cursor),
        submitted: 0,
        approved: approvalDatesMissing ? null : 0,
      ),
    );
    cursor = DateTime.utc(cursor.year, cursor.month + 1);
  }
  final buckets = {for (final trend in months) trend.month: trend};
  var pending = 0;
  for (final loan in loans) {
    if (loan.isInitialPending) pending++;
    if (_within(loan.submittedAt, range)) {
      final key = loan.submittedAt.substring(0, 7);
      final current = buckets[key];
      if (current != null) {
        buckets[key] = ApplicationTrend(
          month: current.month,
          label: current.label,
          submitted: current.submitted + 1,
          approved: current.approved,
        );
      }
    }
    if (loan.approvedAt != null && _within(loan.approvedAt!, range)) {
      final key = loan.approvedAt!.substring(0, 7);
      final current = buckets[key];
      if (current != null && current.approved != null) {
        buckets[key] = ApplicationTrend(
          month: current.month,
          label: current.label,
          submitted: current.submitted,
          approved: current.approved! + 1,
        );
      }
    }
  }
  final filtered = loans
      .where((loan) => _within(loan.submittedAt, range))
      .toList();
  final counts = <String, int>{};
  for (final loan in filtered) {
    if (loan.type.trim().isEmpty) continue;
    final name = loanTypeLabel(loan.type);
    counts[name] = (counts[name] ?? 0) + 1;
  }
  final categories = [
    ..._knownLoanTypes,
    ...counts.keys.where((name) => !_knownLoanTypes.contains(name)).toList()
      ..sort(),
  ]..sort((a, b) => a.compareTo(b));
  final types = categories.map((name) {
    var hash = 0;
    for (final rune in name.toLowerCase().runes) {
      hash = (hash * 31 + rune) & 0xFFFFFFFF;
    }
    final color = _chartColors[hash % _chartColors.length];
    final count = counts[name] ?? 0;
    return LoanTypeSlice(
      name: name,
      count: count,
      percentage: filtered.isEmpty ? 0 : count / filtered.length * 100,
      color: color,
    );
  }).toList();
  final sortedRecent = [...loans]
    ..sort((a, b) {
      final submission = b.submittedAt.compareTo(a.submittedAt);
      if (submission != 0) return submission;
      final created = b.createdAt.compareTo(a.createdAt);
      if (created != 0) return created;
      return b.id.compareTo(a.id);
    });
  return DashboardSummary(
    pending: pending,
    approvalDatesMissing: approvalDatesMissing,
    releaseDatesMissing: releaseDatesMissing,
    trends: buckets.values.toList(),
    recent: sortedRecent.take(5).toList(),
    loanTypes: types,
    loanTypesUnavailable: filtered.any((loan) => loan.type.trim().isEmpty),
  );
}

String _strictDate(dynamic value) {
  if (value is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      DateTime.tryParse(value) == null ||
      _ymd(DateTime.parse(value)) != value) {
    throw Exception(
      'A loan record has an invalid date. Reporting is unavailable.',
    );
  }
  return value;
}

int _cents(dynamic value, String label) {
  final amount = _amount(value);
  if (amount == null || amount < 0) {
    throw Exception('$label has an invalid amount.');
  }
  final cents = (amount * 100).round();
  if (cents > 9007199254740991) {
    throw Exception('$label is outside the supported reporting range.');
  }
  return cents;
}

double? _amount(dynamic value) {
  if (value is num && value.isFinite) return value.toDouble();
  if (value is String && RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(value)) {
    return double.tryParse(value);
  }
  return null;
}

bool _within(String date, ReportRange range) =>
    date.compareTo(range.start) >= 0 && date.compareTo(range.end) < 0;
String _ymd(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

extension _SafeInteger on int {
  bool get isSafeInteger => abs() <= 9007199254740991;
}
