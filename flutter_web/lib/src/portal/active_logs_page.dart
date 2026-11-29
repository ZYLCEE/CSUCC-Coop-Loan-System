import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api/portal_api.dart';
import '../auth/portal_auth.dart';
import '../theme/coop_theme.dart';

class _LogRow {
  const _LogRow(
    this.id,
    this.accountNumber,
    this.name,
    this.role,
    this.action,
    this.browser,
    this.os,
    this.timeIn,
    this.timeOut,
    this.state,
    this.ip,
    this.details,
  );
  final String id, name, role, action, state, details;
  final String? accountNumber, browser, os, timeIn, timeOut, ip;
  factory _LogRow.fromJson(dynamic value) {
    if (value is! Map ||
        value['id'] is! String ||
        value['name'] is! String ||
        value['role'] is! String ||
        value['action'] is! String ||
        value['details'] is! String)
      throw const FormatException(
        'The active log service returned an incomplete record.',
      );
    String? opt(String key) =>
        value[key] is String ? value[key] as String : null;
    return _LogRow(
      value['id'],
      opt('accountNumber'),
      value['name'],
      value['role'],
      value['action'],
      opt('browser'),
      opt('os'),
      opt('timeIn'),
      opt('timeOut'),
      opt('sessionState') ?? 'activity',
      opt('ipAddress'),
      value['details'],
    );
  }
}

class _LogPageData {
  const _LogPageData(this.rows, this.total, this.page, this.pageSize);
  final List<_LogRow> rows;
  final int total, page, pageSize;
  factory _LogPageData.fromJson(dynamic value) {
    if (value is! Map ||
        value['rows'] is! List ||
        value['total'] is! num ||
        value['page'] is! num ||
        value['pageSize'] is! num)
      throw const FormatException(
        'The active log service returned incomplete results.',
      );
    return _LogPageData(
      (value['rows'] as List).map(_LogRow.fromJson).toList(growable: false),
      (value['total'] as num).toInt(),
      (value['page'] as num).toInt(),
      (value['pageSize'] as num).toInt(),
    );
  }
}

class ActiveLogsPage extends StatefulWidget {
  const ActiveLogsPage({required this.identity, super.key});
  final PortalIdentity identity;
  @override
  State<ActiveLogsPage> createState() => _ActiveLogsPageState();
}

class _ActiveLogsPageState extends State<ActiveLogsPage>
    with WidgetsBindingObserver {
  final _api = PortalApi();
  Timer? _debounce, _poll;
  String _search = '', _debounced = '', _role = '', _from = '', _to = '';
  int _page = 1, _pageSize = 10;
  _LogPageData? _data;
  String? _error;
  bool _loading = true, _live = false;
  int _requestId = 0;

  bool get _ownOnly => !['admin', 'super_admin'].contains(widget.identity.role);
  bool get _invalidRange =>
      _from.isNotEmpty && _to.isNotEmpty && _from.compareTo(_to) > 0;
  int get _totalPages =>
      ((_data?.total ?? 0) / _pageSize).ceil().clamp(1, 1 << 30).toInt();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _load(quiet: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(quiet: true);
  }

  void _searchChanged(String value) {
    _search = value;
    _page = 1;
    _requestId++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        setState(() => _debounced = _search);
        _load();
      }
    });
    setState(() {});
  }

  Future<void> _load({bool quiet = false}) async {
    final requestId = ++_requestId;
    if (_invalidRange) {
      if (mounted)
        setState(() {
          _error = 'From Date must be on or before To Date.';
          _loading = false;
        });
      return;
    }
    if (!quiet && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final params = <String, String>{
      'search': _debounced,
      'role': _ownOnly ? '' : _role,
      'from': _from,
      'to': _to,
      'page': '$_page',
      'pageSize': '$_pageSize',
    };
    try {
      final uri = Uri(path: '/api/active-logs', queryParameters: params);
      final data = _LogPageData.fromJson(await _api.get(uri.toString()));
      if (mounted && requestId == _requestId) {
        setState(() {
          _data = data;
          _error = null;
          _loading = false;
          _live = true;
        });
      }
    } catch (error) {
      if (mounted && requestId == _requestId) {
        setState(() {
          _error = error.toString();
          _loading = false;
          _live = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 20, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active Logs',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _live
                        ? 'Auto-refreshing · Updated every 15 seconds'
                        : 'Activity and session history',
                    style: const TextStyle(
                      color: CoopColors.secondaryInk,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : () => _load(),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: constraints.maxWidth > 700 ? 250 : constraints.maxWidth,
                child: TextField(
                  maxLength: 160,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Search',
                    hintText: 'Name, user, action',
                  ),
                  onChanged: _searchChanged,
                ),
              ),
              if (!_ownOnly)
                SizedBox(
                  width: 190,
                  child: DropdownButtonFormField<String>(
                    initialValue: _role,
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All Roles'),
                      ),
                      ..._roles
                          .where(
                            (e) =>
                                widget.identity.role == 'super_admin' ||
                                e.$1 != 'super_admin',
                          )
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.$1,
                              child: Text(e.$2),
                            ),
                          ),
                    ],
                    onChanged: (v) {
                      setState(() {
                        _role = v ?? '';
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
              _dateButton('From Date', _from, (v) {
                _from = v;
                _page = 1;
              }),
              _dateButton('To Date', _to, (v) {
                _to = v;
                _page = 1;
              }),
            ],
          ),
        ),
      ),
      if (_ownOnly)
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 12, 24, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Only activity performed by your own account is shown.',
              style: TextStyle(color: CoopColors.secondaryInk),
            ),
          ),
        ),
      if (_error != null)
        MaterialBanner(
          content: Text(_error!),
          actions: [
            TextButton(onPressed: () => _load(), child: const Text('Retry')),
          ],
        ),
      if (_invalidRange)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'Choose a valid date range.',
            style: TextStyle(color: CoopColors.danger),
          ),
        ),
      Expanded(
        child: _data == null && _loading
            ? const Center(child: CircularProgressIndicator())
            : _table(),
      ),
      if (_data != null) _pager(),
    ],
  );

  Widget _dateButton(
    String label,
    String value,
    ValueChanged<String> changed,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      OutlinedButton.icon(
        onPressed: () async {
          final initial =
              DateTime.tryParse(
                '${value.isEmpty ? DateFormat('yyyy-MM-dd').format(DateTime.now().toUtc().add(const Duration(hours: 8))) : value}T00:00:00Z',
              ) ??
              DateTime.now();
          final selected = await showDatePicker(
            context: context,
            initialDate: initial,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
          );
          if (selected != null) {
            final result = DateFormat('yyyy-MM-dd').format(selected);
            setState(() {
              changed(result);
            });
            _load();
          }
        },
        icon: const Icon(Icons.calendar_month, size: 17),
        label: Text('$label: ${value.isEmpty ? 'Any' : value}'),
      ),
      if (value.isNotEmpty)
        IconButton(
          tooltip: 'Clear $label',
          onPressed: () {
            setState(() {
              changed('');
              _page = 1;
            });
            _load();
          },
          icon: const Icon(Icons.close, size: 18),
        ),
    ],
  );

  Widget _table() {
    final rows = _data?.rows ?? const <_LogRow>[];
    if (_data == null && _error != null) {
      return Center(child: Text(_error!, textAlign: TextAlign.center));
    }
    if (rows.isEmpty) {
      return const Center(child: Text('No activity logs found.'));
    }
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            'ID Number',
            'Name',
            'Role',
            'Action',
            'Browser / OS',
            'Time In',
            'Time Out',
            'IP Address',
            'Details',
          ].map((name) => DataColumn(label: Text(name))).toList(),
          rows: rows
              .map(
                (row) => DataRow(
                  cells: [
                    DataCell(
                      Text(
                        _accountNumber(row.accountNumber),
                        style: const TextStyle(
                          color: CoopColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    DataCell(Text(row.name)),
                    DataCell(_roleBadge(row.role)),
                    DataCell(_actionBadge(row.action)),
                    DataCell(
                      Text(
                        row.browser != null || row.os != null
                            ? '${row.browser ?? '—'} / ${row.os ?? '—'}'
                            : '—',
                      ),
                    ),
                    DataCell(Text(_date(row.timeIn))),
                    DataCell(
                      Text(
                        row.state == 'active' ? 'Active' : _date(row.timeOut),
                      ),
                    ),
                    DataCell(Text(row.ip ?? '—')),
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text(row.details),
                      ),
                    ),
                  ],
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Widget _pager() {
    final data = _data!;
    final current = data.page.clamp(1, _totalPages);
    final start = data.total == 0 ? 0 : (current - 1) * _pageSize + 1;
    final end = (current * _pageSize).clamp(0, data.total);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
      child: Wrap(
        spacing: 10,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Showing $start–$end of ${data.total} entries'),
          DropdownButton<int>(
            value: _pageSize,
            items: const [10, 25, 50]
                .map(
                  (size) => DropdownMenuItem(
                    value: size,
                    child: Text('$size / page'),
                  ),
                )
                .toList(),
            onChanged: (v) {
              setState(() {
                _pageSize = v ?? 10;
                _page = 1;
              });
              _load();
            },
          ),
          IconButton(
            onPressed: current > 1
                ? () {
                    setState(() => _page = current - 1);
                    _load();
                  }
                : null,
            icon: const Icon(Icons.chevron_left),
          ),
          Text('$current / $_totalPages'),
          IconButton(
            onPressed: current < _totalPages
                ? () {
                    setState(() => _page = current + 1);
                    _load();
                  }
                : null,
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  Widget _roleBadge(String role) => Chip(
    label: Text(_roleLabels[role] ?? role),
    visualDensity: VisualDensity.compact,
    side: BorderSide.none,
    backgroundColor: const Color(0xFFE8F1ED),
  );
  Widget _actionBadge(String action) {
    final tone =
        RegExp(
              r'reject|delete|block|reverse',
              caseSensitive: false,
            ).hasMatch(action) &&
            !action.toLowerCase().contains('unblock')
        ? CoopColors.danger
        : RegExp(
            r'login|approv|verif|create|release|record payment',
            caseSensitive: false,
          ).hasMatch(action)
        ? CoopColors.primary
        : CoopColors.secondaryInk;
    return Chip(
      label: Text(action, style: TextStyle(color: tone)),
      visualDensity: VisualDensity.compact,
      side: BorderSide.none,
      backgroundColor: tone.withValues(alpha: .1),
    );
  }

  String _date(String? value) {
    if (value == null || DateTime.tryParse(value) == null) return '—';
    return DateFormat(
      'MMM d, y · h:mm a',
      'en_PH',
    ).format(DateTime.parse(value).toUtc().add(const Duration(hours: 8)));
  }

  String _accountNumber(String? value) {
    final id = value?.trim() ?? '';
    if (id.isEmpty) return '—';
    return RegExp(
          r'^(?:CSUCC-)?\d{4}-\d{4,}$',
          caseSensitive: false,
        ).hasMatch(id)
        ? 'CSUCC-${id.replaceFirst(RegExp(r'^CSUCC-', caseSensitive: false), '')}'
        : id;
  }

  static const _roles = [
    ('super_admin', 'Super Admin'),
    ('admin', 'Admin'),
    ('member', 'Member'),
    ('crecom_member', 'CRECOM'),
    ('bod_member', 'BOD'),
  ];
  static const _roleLabels = {
    'super_admin': 'Super Admin',
    'admin': 'Admin',
    'member': 'Member',
    'crecom_member': 'CRECOM',
    'bod_member': 'BOD',
  };
}
