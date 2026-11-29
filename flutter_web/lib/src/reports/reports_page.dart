import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:web/web.dart' as web;

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  final _api = PortalApi();
  late String _date = _manilaToday();
  String _resource = 'loans', _period = 'Yearly', _sort = 'Newest';
  int _page = 1, _pageSize = 10;
  List<Map<String, dynamic>>? _report;
  String? _error;
  bool _busy = false;
  String _rangeLabel = '';

  String _manilaToday() => DateFormat(
    'yyyy-MM-dd',
  ).format(DateTime.now().toUtc().add(const Duration(hours: 8)));

  Future<void> _generate() async {
    final selected = DateTime.tryParse(
      '$_date'
      'T00:00:00Z',
    );
    if (selected == null ||
        DateFormat('yyyy-MM-dd').format(selected.toUtc()) != _date) {
      setState(() => _error = 'Select a valid report date.');
      return;
    }
    var start = DateTime.utc(selected.year, selected.month, selected.day);
    if (_period == 'Yearly') start = DateTime.utc(start.year, 1, 1);
    if (_period == 'Monthly') start = DateTime.utc(start.year, start.month, 1);
    if (_period == 'Weekly')
      start = start.subtract(
        Duration(days: (start.weekday - DateTime.monday) % 7),
      );
    final end = _period == 'Yearly'
        ? DateTime.utc(start.year + 1)
        : _period == 'Monthly'
        ? DateTime.utc(start.year, start.month + 1)
        : start.add(Duration(days: _period == 'Weekly' ? 7 : 1));
    setState(() {
      _busy = true;
      _error = null;
      _report = null;
      _page = 1;
    });
    try {
      final value = await _api.get('/api/admin/resources?resource=$_resource');
      if (value is! List)
        throw const FormatException(
          'The report service returned invalid records.',
        );
      final dateField = _resource == 'loans'
          ? 'date_submitted'
          : _resource == 'payments'
          ? 'payment_date'
          : 'date_joined';
      final rows = value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) {
            final raw = row[dateField]?.toString() ?? '';
            final day = raw.length >= 10 ? raw.substring(0, 10) : '';
            return day.compareTo(DateFormat('yyyy-MM-dd').format(start)) >= 0 &&
                day.compareTo(DateFormat('yyyy-MM-dd').format(end)) < 0;
          })
          .toList();
      final endLabel = end.subtract(const Duration(days: 1));
      if (mounted)
        setState(() {
          _report = rows;
          _rangeLabel =
              '$_period · ${DateFormat('yyyy-MM-dd').format(start)} to ${DateFormat('yyyy-MM-dd').format(endLabel)}';
          _busy = false;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          _error = error.toString();
          _busy = false;
        });
    }
  }

  List<String> get _columns => switch (_resource) {
    'loans' => const [
      'application_id',
      'member_name',
      'loan_type',
      'amount',
      'status',
      'date_submitted',
    ],
    'members' => const [
      'member_id',
      'first_name',
      'last_name',
      'email',
      'membership_type',
      'status',
      'date_joined',
    ],
    _ => const [
      'loan_application_id',
      'receipt_number',
      'payment_date',
      'payment_amount',
      'principal_amount',
      'interest_amount',
      'penalty_amount',
      'fee_amount',
      'payment_method',
      'payment_status',
      'recorded_by_name',
      'reversal_reason',
      'notes',
    ],
  };

  List<Map<String, dynamic>> get _sorted {
    final rows = [...?_report];
    final field = _resource == 'payments'
        ? 'payment_date'
        : _resource == 'members'
        ? 'date_joined'
        : 'date_submitted';
    rows.sort((a, b) {
      final compare = (a[field]?.toString() ?? '').compareTo(
        b[field]?.toString() ?? '',
      );
      return _sort == 'Newest' ? -compare : compare;
    });
    return rows;
  }

  void _exportCsv() {
    final rows = _sorted;
    if (_report == null) return;
    final allColumns = rows.expand((row) => row.keys).toSet().toList();
    String cell(dynamic value) {
      var text = value == null
          ? ''
          : value is Map || value is List
          ? jsonEncode(value)
          : value.toString();
      if (RegExp(r'^[=+@\-\t\r]').hasMatch(text)) text = "'$text";
      return '"${text.replaceAll('"', '""')}"';
    }

    final lines = [
      allColumns.map(cell).join(','),
      ...rows.map((row) => allColumns.map((key) => cell(row[key])).join(',')),
    ];
    final blob = web.Blob(
      ['\uFEFF${lines.join('\r\n')}'.toJS].toJS,
      web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = '$_resource-$_date.csv';
    web.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    web.URL.revokeObjectURL(url);
  }

  void _print() {
    if (_report == null) return;
    final popup = web.window.open('about:blank', '_blank');
    if (popup == null) {
      setState(() => _error = 'Allow popups to print this report.');
      return;
    }
    String escape(dynamic value) => (value?.toString() ?? '—')
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
    final htmlRows = _sorted
        .map(
          (row) =>
              '<tr>${_columns.map((c) => '<td>${escape(row[c])}</td>').join()}</tr>',
        )
        .join();
    popup.document.write(
      '<html><head><title>${escape(_title)}</title><style>body{font:12px sans-serif}table{border-collapse:collapse;width:100%}td,th{border:1px solid #ccc;padding:5px;overflow-wrap:anywhere}@page{size:landscape}</style></head><body><h1>${escape(_title)}</h1><p>${escape(_rangeLabel)} · ${_report!.length} records</p><table><thead><tr>${_columns.map((c) => '<th>${escape(c.replaceAll('_', ' '))}</th>').join()}</tr></thead><tbody>$htmlRows</tbody></table></body></html>'
          .toJS,
    );
    popup.document.close();
    popup.focus();
    popup.print();
  }

  String get _title => _resource == 'loans'
      ? 'Loan Summary'
      : _resource == 'members'
      ? 'Membership Registry'
      : 'Recorded Payment History';
  int get _totalPages =>
      ((_report?.length ?? 0) / _pageSize).ceil().clamp(1, 1 << 30).toInt();
  List<Map<String, dynamic>> get _visible {
    final sorted = _sorted;
    final page = _page.clamp(1, _totalPages);
    final start = (page - 1) * _pageSize;
    return sorted.skip(start).take(_pageSize).toList();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Reports', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        initialValue: _resource,
                        decoration: const InputDecoration(
                          labelText: 'Report type',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'loans',
                            child: Text('Loan Summary'),
                          ),
                          DropdownMenuItem(
                            value: 'members',
                            child: Text('Membership Registry'),
                          ),
                          DropdownMenuItem(
                            value: 'payments',
                            child: Text('Recorded Payment History'),
                          ),
                        ],
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                _resource = v ?? 'loans';
                                _report = null;
                              }),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: _period,
                        decoration: const InputDecoration(
                          labelText: 'Reporting period',
                        ),
                        items: ['Daily', 'Weekly', 'Monthly', 'Yearly']
                            .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)),
                            )
                            .toList(),
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _period = v ?? 'Yearly'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              final d =
                                  DateTime.tryParse(
                                    '$_date'
                                    'T00:00:00Z',
                                  ) ??
                                  DateTime.now();
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: d,
                                firstDate: DateTime(2000),
                                lastDate: DateTime(2100),
                              );
                              if (picked != null)
                                setState(
                                  () => _date = DateFormat(
                                    'yyyy-MM-dd',
                                  ).format(picked),
                                );
                            },
                      icon: const Icon(Icons.calendar_month),
                      label: Text('Date: $_date'),
                    ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _generate,
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.assessment_outlined),
                      label: Text(_busy ? 'Generating…' : 'Generate Report'),
                    ),
                    OutlinedButton(
                      onPressed: _report == null || _busy ? null : _exportCsv,
                      child: const Text('Export CSV (Excel)'),
                    ),
                    OutlinedButton(
                      onPressed: _report == null || _busy ? null : _print,
                      child: const Text('Print / Save PDF'),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: CoopColors.danger),
                ),
              ),
            if (_report != null) ...[_reportContent()],
          ],
        ),
      ),
    ),
  );

  Widget _reportContent() {
    final rows = _sorted;
    final start = (_page - 1) * _pageSize;
    final amount = rows.fold<double>(
      0,
      (sum, row) => sum + _asDouble(row['amount']),
    );
    final netPayments = rows
        .where((row) => row['payment_status'] != 'reversed')
        .fold<double>(0, (sum, row) => sum + _asDouble(row['payment_amount']));
    final approved = rows
        .where(
          (row) => [
            'approved',
            'released',
            'completed',
            'overdue',
          ].contains(row['status']?.toString().toLowerCase()),
        )
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Text(_title, style: Theme.of(context).textTheme.titleLarge),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '$_rangeLabel · ${rows.length} records',
            style: const TextStyle(color: CoopColors.secondaryInk),
          ),
        ),
        if (_resource == 'loans')
          Text(
            'Requested principal: ${committeeMoney(amount)} · Approved / released / completed / overdue: $approved',
          ),
        if (_resource == 'payments')
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Net recorded payments: ${committeeMoney(netPayments)}. Reversed receipts remain visible and are excluded from this total. Amounts reflect staff-recorded receipts.',
            ),
          ),
        Card(
          child: SizedBox(
            width: double.infinity,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: _columns
                    .map(
                      (c) => DataColumn(
                        label: Text(c.replaceAll('_', ' ')),
                        numeric: const [
                          'amount',
                          'payment_amount',
                          'principal_amount',
                          'interest_amount',
                          'penalty_amount',
                          'fee_amount',
                        ].contains(c),
                      ),
                    )
                    .toList(),
                rows: _visible
                    .map(
                      (row) => DataRow(
                        cells: _columns
                            .map(
                              (c) => DataCell(
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 240,
                                  ),
                                  child: SelectableText(
                                    row[c]?.toString() ?? '—',
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'No records for the selected period. Choose a different date or reporting period.',
              ),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Showing ${rows.isEmpty ? 0 : start + 1}–${(start + _visible.length).clamp(0, rows.length)} of ${rows.length}',
            ),
            DropdownButton<int>(
              value: _pageSize,
              items: const [10, 25, 50, 100]
                  .map(
                    (n) => DropdownMenuItem(value: n, child: Text('$n / page')),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _pageSize = v ?? 10;
                _page = 1;
              }),
            ),
            DropdownButton<String>(
              value: _sort,
              items: const [
                DropdownMenuItem(value: 'Newest', child: Text('Newest')),
                DropdownMenuItem(value: 'Oldest', child: Text('Oldest')),
              ],
              onChanged: (v) => setState(() {
                _sort = v ?? 'Newest';
                _page = 1;
              }),
            ),
            IconButton(
              onPressed: _page > 1 ? () => setState(() => _page--) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('$_page / $_totalPages'),
            IconButton(
              onPressed: _page < _totalPages
                  ? () => setState(() => _page++)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  double _asDouble(dynamic value) => value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '') ?? 0;
}

String committeeMoney(num value) => NumberFormat.currency(
  locale: 'en_PH',
  name: 'PHP',
  symbol: '₱',
  decimalDigits: 2,
).format(value);
