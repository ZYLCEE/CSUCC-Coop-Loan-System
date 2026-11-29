import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/coop_theme.dart';
import 'dashboard_data.dart';

class _Loadable<T> {
  const _Loadable({this.value, this.error, this.loading = true});
  final T? value;
  final String? error;
  final bool loading;
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _repository = DashboardRepository();
  ReportingPeriod _period = ReportingPeriod.thisMonth;
  late ReportRange _range = reportRange(_period);
  _Loadable<List<DashboardLoan>> _loans = const _Loadable();
  _Loadable<int> _members = const _Loadable();
  _Loadable<double> _collections = const _Loadable();
  _Loadable<double?> _disbursement = const _Loadable();
  RealtimeChannel? _channel;
  Timer? _refreshTimer;
  Timer? _pollTimer;
  bool _connected = true;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _loadLoans();
    _loadMembers();
    _loadFinancials(_range);
    _subscribe();
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _scheduleRefresh();
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _pollTimer?.cancel();
    final channel = _channel;
    if (channel != null) Supabase.instance.client.removeChannel(channel);
    super.dispose();
  }

  void _subscribe() {
    final client = Supabase.instance.client;
    final channel = client.channel(
      'flutter-dashboard-${DateTime.now().microsecondsSinceEpoch}',
    );
    for (final table in const [
      'loan_applications',
      'members',
      'loan_payments',
      'application_verifications',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => _scheduleRefresh(),
      );
    }
    _channel = channel;
    channel.subscribe((status, [error]) {
      if (!mounted) return;
      setState(() => _connected = status == RealtimeSubscribeStatus.subscribed);
      if (status == RealtimeSubscribeStatus.subscribed) _scheduleRefresh();
    });
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _refreshAll(showProgress: false);
    });
  }

  Future<void> _refreshAll({bool showProgress = true}) async {
    if (_refreshing) return;
    if (showProgress && mounted) {
      setState(() => _refreshing = true);
    } else {
      _refreshing = true;
    }
    await Future.wait([
      _loadLoans(showProgress: showProgress),
      _loadMembers(showProgress: showProgress),
      _loadFinancials(_range, showProgress: showProgress),
    ]);
    if (mounted) {
      setState(() => _refreshing = false);
    } else {
      _refreshing = false;
    }
  }

  Future<void> _loadLoans({bool showProgress = true}) async {
    if (showProgress && mounted) setState(() => _loans = const _Loadable());
    try {
      final value = await _repository.loadLoans();
      if (mounted) {
        setState(() => _loans = _Loadable(value: value, loading: false));
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _loans = _Loadable(
            error: _errorMessage(
              error,
              'Unable to load loan records. Check your connection and retry.',
            ),
            loading: false,
          ),
        );
      }
    }
  }

  Future<void> _loadMembers({bool showProgress = true}) async {
    if (showProgress && mounted) setState(() => _members = const _Loadable());
    try {
      final value = await _repository.loadActiveMembers();
      if (mounted) {
        setState(() => _members = _Loadable(value: value, loading: false));
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _members = _Loadable(
            error: _errorMessage(
              error,
              'The secure account service could not load accounts.',
            ),
            loading: false,
          ),
        );
      }
    }
  }

  Future<void> _loadFinancials(
    ReportRange range, {
    bool showProgress = true,
  }) async {
    if (showProgress && mounted) {
      setState(() {
        _collections = const _Loadable();
        _disbursement = const _Loadable();
      });
    }
    await Future.wait([
      _loadCollections(range, showProgress: false),
      _loadDisbursement(range, showProgress: false),
    ]);
  }

  Future<void> _loadCollections(
    ReportRange range, {
    bool showProgress = true,
  }) async {
    if (showProgress && mounted) {
      setState(() => _collections = const _Loadable());
    }
    try {
      final value = await _repository.loadCollections(range);
      if (mounted && range == _range) {
        setState(() => _collections = _Loadable(value: value, loading: false));
      }
    } catch (error) {
      if (mounted && range == _range) {
        setState(
          () => _collections = _Loadable(
            error: _errorMessage(
              error,
              'Confirmed collections could not be loaded. Check your connection and retry.',
            ),
            loading: false,
          ),
        );
      }
    }
  }

  Future<void> _loadDisbursement(
    ReportRange range, {
    bool showProgress = true,
  }) async {
    if (showProgress && mounted) {
      setState(() => _disbursement = const _Loadable());
    }
    try {
      final value = await _repository.loadDisbursement(range);
      if (mounted && range == _range) {
        setState(() => _disbursement = _Loadable(value: value, loading: false));
      }
    } catch (error) {
      if (mounted && range == _range) {
        setState(
          () => _disbursement = _Loadable(
            error: _errorMessage(
              error,
              'Verified release totals could not be loaded. Check your connection and retry.',
            ),
            loading: false,
          ),
        );
      }
    }
  }

  void _selectPeriod(ReportingPeriod period) {
    if (period == _period) return;
    final range = reportRange(period);
    setState(() {
      _period = period;
      _range = range;
      _collections = const _Loadable();
      _disbursement = const _Loadable();
    });
    _loadFinancials(range, showProgress: false);
  }

  String _errorMessage(Object error, String fallback) =>
      error.toString().replaceFirst('Exception: ', '').trim().isEmpty
      ? fallback
      : error.toString().replaceFirst('Exception: ', '');

  @override
  Widget build(BuildContext context) {
    final summary = _loans.value == null
        ? null
        : summarizeLoans(_loans.value!, _range);
    final yearly = _period == ReportingPeriod.thisYear;
    final when = _period == ReportingPeriod.lastMonth
        ? 'last month'
        : yearly
        ? 'this year'
        : 'this month';
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 650;
        final metricColumns = constraints.maxWidth >= 1120
            ? 4
            : constraints.maxWidth >= 760
            ? 2
            : 1;
        return ListView(
          padding: EdgeInsets.all(narrow ? 16 : 24),
          children: [
            _PageHeading(
              connected: _connected,
              refreshing: _refreshing,
              period: _period,
              onPeriodChanged: _selectPeriod,
              onRefresh: () => _refreshAll(),
            ),
            if (!_connected)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: _InlineNotice(
                  'Live updates interrupted. Reconnecting. Data is checked automatically; you can retry any unavailable report.',
                  warning: true,
                ),
              ),
            const SizedBox(height: 20),
            GridView.count(
              crossAxisCount: metricColumns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: metricColumns == 1
                  ? 3.2
                  : metricColumns == 2
                  ? 2.2
                  : 1.22,
              children: [
                _MetricCard(
                  label: 'Pending Applications',
                  value: summary?.pending.toString() ?? '—',
                  subtitle: 'Awaiting initial staff review',
                  icon: Icons.schedule,
                  tint: const Color(0xFFFEF3C7),
                  iconColor: const Color(0xFF854D0E),
                  loading: _loans.loading,
                  error: _loans.error == null
                      ? null
                      : 'Application count unavailable',
                  onRetry: _loans.error == null ? null : _loadLoans,
                ),
                _MetricCard(
                  label: 'Active Members',
                  value: _members.value?.toString() ?? '—',
                  subtitle: 'Registered active members',
                  icon: Icons.group_outlined,
                  tint: const Color(0xFFDBEAFE),
                  iconColor: const Color(0xFF1E40AF),
                  loading: _members.loading,
                  error: _members.error == null
                      ? null
                      : 'Member count unavailable',
                  onRetry: _members.error == null ? null : _loadMembers,
                ),
                _MetricCard(
                  label: yearly
                      ? 'Year-to-Date Collections'
                      : 'Monthly Collections',
                  value: _collections.value == null
                      ? '—'
                      : formatPeso(_collections.value!),
                  subtitle: 'Payments collected $when',
                  icon: Icons.trending_up,
                  tint: const Color(0xFFDCFCE7),
                  iconColor: const Color(0xFF166534),
                  loading: _collections.loading,
                  error: _collections.error == null
                      ? null
                      : 'Confirmed collections unavailable',
                  onRetry: _collections.error == null
                      ? null
                      : () => _loadCollections(_range),
                ),
                _MetricCard(
                  label: yearly
                      ? 'Year-to-Date Net Disbursements'
                      : 'Monthly Net Disbursements',
                  value: _disbursement.value == null
                      ? '—'
                      : formatPeso(_disbursement.value!),
                  subtitle: 'Loans released $when',
                  icon: Icons.account_balance_wallet_outlined,
                  tint: const Color(0xFFF1F5F9),
                  iconColor: CoopColors.primary,
                  loading: _disbursement.loading,
                  error: _disbursement.error != null
                      ? 'Verified release totals unavailable'
                      : _disbursement.loading || _disbursement.value != null
                      ? null
                      : 'Release fee data incomplete',
                  onRetry: _disbursement.error == null
                      ? null
                      : () => _loadDisbursement(_range),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (constraints.maxWidth >= 920)
              SizedBox(
                height: 392,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 13,
                      child: _TrendCard(
                        trends: summary?.trends ?? const [],
                        loading: _loans.loading,
                        error: _loans.error,
                        range: _range,
                        approvalDatesMissing:
                            summary?.approvalDatesMissing ?? false,
                        onRetry: _loans.error == null ? null : _loadLoans,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 7,
                      child: _LoanTypeCard(
                        slices: summary?.loanTypes ?? const [],
                        total:
                            summary?.trends.fold<int>(
                              0,
                              (sum, item) => sum + item.submitted,
                            ) ??
                            0,
                        unavailable: summary?.loanTypesUnavailable ?? false,
                        loading: _loans.loading,
                        error: _loans.error,
                        range: _range,
                        onRetry: _loans.error == null ? null : _loadLoans,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              SizedBox(
                height: 360,
                child: _TrendCard(
                  trends: summary?.trends ?? const [],
                  loading: _loans.loading,
                  error: _loans.error,
                  range: _range,
                  approvalDatesMissing: summary?.approvalDatesMissing ?? false,
                  onRetry: _loans.error == null ? null : _loadLoans,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 360,
                child: _LoanTypeCard(
                  slices: summary?.loanTypes ?? const [],
                  total:
                      summary?.trends.fold<int>(
                        0,
                        (sum, item) => sum + item.submitted,
                      ) ??
                      0,
                  unavailable: summary?.loanTypesUnavailable ?? false,
                  loading: _loans.loading,
                  error: _loans.error,
                  range: _range,
                  onRetry: _loans.error == null ? null : _loadLoans,
                ),
              ),
            ],
            const SizedBox(height: 16),
            _RecentApplications(
              applications: summary?.recent ?? const [],
              loading: _loans.loading,
              error: _loans.error,
              onRetry: _loans.error == null ? null : _loadLoans,
            ),
            const SizedBox(height: 16),
          ],
        );
      },
    );
  }
}

class _PageHeading extends StatelessWidget {
  const _PageHeading({
    required this.connected,
    required this.refreshing,
    required this.period,
    required this.onPeriodChanged,
    required this.onRefresh,
  });
  final bool connected;
  final bool refreshing;
  final ReportingPeriod period;
  final ValueChanged<ReportingPeriod> onPeriodChanged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    runSpacing: 14,
    spacing: 14,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Dashboard', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.circle,
                size: 8,
                color: connected
                    ? const Color(0xFF16A34A)
                    : const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 6),
              Text(
                connected ? 'Live updates connected' : 'Checking for updates',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<ReportingPeriod>(
              initialValue: period,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.calendar_month_outlined, size: 19),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              items: ReportingPeriod.values
                  .map(
                    (value) => DropdownMenuItem(
                      value: value,
                      child: Text(value.label),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) onPeriodChanged(value);
              },
            ),
          ),
          OutlinedButton.icon(
            onPressed: refreshing ? null : onRefresh,
            icon: refreshing
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 18),
            label: const Text('Refresh'),
          ),
        ],
      ),
    ],
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.iconColor,
    required this.loading,
    this.error,
    this.onRetry,
  });
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final Color iconColor;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 1,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label.toUpperCase(),
                  style: const TextStyle(
                    color: CoopColors.secondaryInk,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .4,
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: iconColor, size: 19),
              ),
            ],
          ),
          const Spacer(),
          if (loading)
            const LinearProgressIndicator(minHeight: 3)
          else
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontSize: 25),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  error ?? subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: error == null
                        ? CoopColors.secondaryInk
                        : CoopColors.danger,
                    fontSize: 11,
                  ),
                ),
              ),
              if (error != null && onRetry != null)
                TextButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ],
      ),
    ),
  );
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.trends,
    required this.loading,
    required this.error,
    required this.range,
    required this.approvalDatesMissing,
    required this.onRetry,
  });
  final List<ApplicationTrend> trends;
  final bool loading;
  final String? error;
  final ReportRange range;
  final bool approvalDatesMissing;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final hasData = trends.any(
      (item) => item.submitted > 0 || (item.approved ?? 0) > 0,
    );
    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 17, 20, 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Monthly Loan Applications',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Monthly application activity · ${range.label}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                Wrap(
                  spacing: 14,
                  children: [
                    _LegendDot(
                      color: const Color(0xFF155D3B),
                      label: 'Applications',
                    ),
                    _LegendDot(
                      color: CoopColors.sunshine,
                      border: const Color(0xFF854D0E),
                      label:
                          'Approved${approvalDatesMissing ? ' (unavailable)' : ''}',
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? _EmptyPanel(
                    title: 'Unable to load application trends',
                    message: error!,
                    onRetry: onRetry,
                  )
                : !hasData
                ? _EmptyPanel(
                    title: 'No application activity for this period',
                    message:
                        'Choose a different reporting period to view application trends.',
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: _TrendBars(trends: trends, period: range.label),
                  ),
          ),
          if (!loading && error == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: CoopColors.border)),
              ),
              child: Text(
                'Submitted applications use the submission date; approved applications use the approval date.${approvalDatesMissing ? ' Approval totals are unavailable because some approved loans have no recorded approval date.' : ''}',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

class _TrendBars extends StatelessWidget {
  const _TrendBars({required this.trends, required this.period});
  final List<ApplicationTrend> trends;
  final String period;

  @override
  Widget build(BuildContext context) {
    final maxValue = trends.fold<int>(
      1,
      (max, item) =>
          math.max(max, math.max(item.submitted, item.approved ?? 0)),
    );
    return Semantics(
      label: 'Monthly submitted and approved application counts for $period',
      child: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(
                  width: 30,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '$maxValue',
                        style: const TextStyle(
                          fontSize: 10,
                          color: CoopColors.secondaryInk,
                        ),
                      ),
                      Text(
                        '${maxValue ~/ 2}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: CoopColors.secondaryInk,
                        ),
                      ),
                      const Text(
                        '0',
                        style: TextStyle(
                          fontSize: 10,
                          color: CoopColors.secondaryInk,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Divider(height: 1, color: CoopColors.border),
                          Divider(height: 1, color: CoopColors.border),
                          Divider(height: 1, color: CoopColors.border),
                        ],
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final item in trends)
                            Expanded(
                              child: Tooltip(
                                message:
                                    '${_monthTitle(item.month)}\nSubmitted: ${item.submitted}\nApproved: ${item.approved?.toString() ?? 'Unavailable'}',
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Expanded(
                                        child: Container(
                                          height: item.submitted == 0
                                              ? 1
                                              : 145 * item.submitted / maxValue,
                                          decoration: const BoxDecoration(
                                            color: Color(0xFF155D3B),
                                            borderRadius: BorderRadius.vertical(
                                              top: Radius.circular(4),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      Expanded(
                                        child: Container(
                                          height:
                                              item.approved == null ||
                                                  item.approved == 0
                                              ? 1
                                              : 145 * item.approved! / maxValue,
                                          decoration: BoxDecoration(
                                            color: item.approved == null
                                                ? Colors.transparent
                                                : CoopColors.sunshine,
                                            border: item.approved == null
                                                ? null
                                                : Border.all(
                                                    color: const Color(
                                                      0xFF854D0E,
                                                    ),
                                                  ),
                                            borderRadius:
                                                const BorderRadius.vertical(
                                                  top: Radius.circular(4),
                                                ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 40),
              for (final item in trends)
                Expanded(
                  child: Text(
                    item.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: const TextStyle(
                      fontSize: 10,
                      color: CoopColors.secondaryInk,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LoanTypeCard extends StatelessWidget {
  const _LoanTypeCard({
    required this.slices,
    required this.total,
    required this.unavailable,
    required this.loading,
    required this.error,
    required this.range,
    required this.onRetry,
  });
  final List<LoanTypeSlice> slices;
  final int total;
  final bool unavailable;
  final bool loading;
  final String? error;
  final ReportRange range;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final shown = slices.where((slice) => slice.count > 0).toList();
    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 17, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Loan Types',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Applications submitted · ${range.label}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null || unavailable
                ? _EmptyPanel(
                    title: 'Loan type distribution unavailable',
                    message:
                        error ??
                        'Some submitted applications are missing their loan type.',
                    onRetry: error == null ? null : onRetry,
                  )
                : total == 0 || shown.isEmpty
                ? const _EmptyPanel(
                    title: 'No loan types to display',
                    message:
                        'Loan types will appear here when submitted applications are available for this period.',
                  )
                : Column(
                    children: [
                      SizedBox(
                        width: 210,
                        height: 190,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CustomPaint(
                              size: const Size(170, 170),
                              painter: _DonutPainter(slices: shown),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$total',
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(fontSize: 24),
                                ),
                                const Text(
                                  'applications',
                                  style: TextStyle(
                                    color: CoopColors.secondaryInk,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          itemCount: shown.length,
                          itemBuilder: (context, index) {
                            final slice = shown[index];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Container(
                                    width: 9,
                                    height: 9,
                                    decoration: BoxDecoration(
                                      color: Color(slice.color),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      slice.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: CoopColors.secondaryInk,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${slice.count}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
          if (!loading && error == null && !unavailable)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: CoopColors.border)),
              ),
              child: Text(
                '$total applications · ${range.label}',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.slices});
  final List<LoanTypeSlice> slices;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(
      center: center,
      radius: math.min(size.width, size.height) / 2 - 4,
    );
    final background = Paint()
      ..color = const Color(0xFFF1F5F9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 22;
    canvas.drawCircle(center, rect.width / 2, background);
    final total = slices.fold<int>(0, (sum, item) => sum + item.count);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (final slice in slices) {
      final sweep = math.pi * 2 * slice.count / total;
      if (sweep > 0) {
        final paint = Paint()
          ..color = Color(slice.color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 22
          ..strokeCap = StrokeCap.butt;
        canvas.drawArc(
          rect,
          start,
          math.max(0, sweep - (slices.length > 1 ? .035 : 0)),
          false,
          paint,
        );
      }
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.slices != slices;
}

class _RecentApplications extends StatelessWidget {
  const _RecentApplications({
    required this.applications,
    required this.loading,
    required this.error,
    required this.onRetry,
  });
  final List<DashboardLoan> applications;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 1,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 17, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Recent Loan Applications',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'The five most recently submitted applications',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 26),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (error != null)
          _EmptyPanel(
            title: 'Unable to load recent applications',
            message: error!,
            onRetry: onRetry,
          )
        else if (applications.isEmpty)
          const _EmptyPanel(
            title: 'No loan applications found',
            message:
                'Recent loan applications will appear here once members submit their requests.',
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 44,
              dataRowMinHeight: 48,
              dataRowMaxHeight: 58,
              columns: const [
                DataColumn(label: Text('Application ID')),
                DataColumn(label: Text('Member')),
                DataColumn(label: Text('Loan type')),
                DataColumn(label: Text('Principal'), numeric: true),
                DataColumn(label: Text('Status')),
                DataColumn(label: Text('Submitted')),
                DataColumn(label: Text('')),
              ],
              rows: applications
                  .map(
                    (application) => DataRow(
                      cells: [
                        DataCell(
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130),
                            child: SelectableText(application.id, maxLines: 1),
                          ),
                        ),
                        DataCell(
                          Text(
                            application.member,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DataCell(
                          Text(
                            loanTypeLabel(application.type),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DataCell(Text(formatPeso(application.amount))),
                        DataCell(_StatusPill(status: application.status)),
                        DataCell(
                          Text(formatSubmissionDate(application.submittedAt)),
                        ),
                        DataCell(
                          IconButton(
                            tooltip: 'View details for ${application.id}',
                            onPressed: () => _showDetails(context, application),
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 19,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    ),
  );

  void _showDetails(BuildContext context, DashboardLoan loan) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Loan application'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DetailLine('Application ID', loan.id),
              _DetailLine('Member', loan.member),
              _DetailLine(
                'Member ID',
                loan.memberId.isEmpty ? 'Not recorded' : loan.memberId,
              ),
              _DetailLine('Loan type', loanTypeLabel(loan.type)),
              _DetailLine('Principal', formatPeso(loan.amount)),
              _DetailLine('Status', loan.status),
              _DetailLine('Submitted', formatSubmissionDate(loan.submittedAt)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 125,
          child: Text(
            label,
            style: const TextStyle(
              color: CoopColors.secondaryInk,
              fontSize: 12,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(value, style: const TextStyle(fontSize: 13)),
        ),
      ],
    ),
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final normalized = status.toLowerCase();
    final color =
        normalized == 'approved' ||
            normalized == 'released' ||
            normalized == 'completed'
        ? const Color(0xFF166534)
        : normalized == 'rejected' || normalized == 'overdue'
        ? CoopColors.danger
        : normalized == 'pending'
        ? const Color(0xFF854D0E)
        : CoopColors.secondaryInk;
    final fill =
        normalized == 'approved' ||
            normalized == 'released' ||
            normalized == 'completed'
        ? const Color(0xFFDCFCE7)
        : normalized == 'rejected' || normalized == 'overdue'
        ? const Color(0xFFFEE2E2)
        : normalized == 'pending'
        ? const Color(0xFFFEF3C7)
        : const Color(0xFFF1F5F9);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        status,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label, this.border});
  final Color color;
  final Color? border;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
          border: border == null ? null : Border.all(color: border!),
        ),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(fontSize: 11, color: CoopColors.secondaryInk),
      ),
    ],
  );
}

class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({required this.title, required this.message, this.onRetry});
  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: CoopColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: CoopColors.secondaryInk,
              fontSize: 12,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Retry'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice(this.message, {required this.warning});
  final String message;
  final bool warning;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: warning ? const Color(0xFFFFF8E1) : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: warning ? const Color(0xFFF1D27B) : CoopColors.border,
      ),
    ),
    child: Row(
      children: [
        Icon(
          warning ? Icons.wifi_off_outlined : Icons.info_outline,
          size: 17,
          color: const Color(0xFF854D0E),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 12, color: CoopColors.ink),
          ),
        ),
      ],
    ),
  );
}

String _monthTitle(String month) => DateFormat(
  'MMMM yyyy',
  'en_PH',
).format(DateTime.parse('$month-01T00:00:00Z'));
