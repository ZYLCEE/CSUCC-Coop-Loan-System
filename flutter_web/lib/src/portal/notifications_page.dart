import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/coop_theme.dart';

class _ActivityNotification {
  const _ActivityNotification({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.read,
    required this.createdAt,
    required this.category,
    required this.actorName,
    required this.actorRole,
    required this.entityType,
    required this.entityKey,
  });
  final String id, title, message, type, createdAt, category;
  final String? actorName, actorRole, entityType, entityKey;
  final bool read;

  factory _ActivityNotification.fromRow(Map row, String userId) {
    final data = row['data'] is Map ? row['data'] as Map : const {};
    final created = row['created_at'];
    if (row['user_id'] != userId ||
        row['id'] is! String ||
        row['title'] is! String ||
        row['message'] is! String ||
        row['type'] is! String ||
        row['read'] is! bool ||
        created is! String ||
        DateTime.tryParse(created) == null) {
      throw const FormatException(
        'The notification service returned an unsupported record.',
      );
    }
    String? safe(String key) => data[key] is String
        ? (data[key] as String).substring(
            0,
            (data[key] as String).length.clamp(0, 200),
          )
        : null;
    return _ActivityNotification(
      id: row['id'],
      title: row['title'],
      message: row['message'],
      type: row['type'],
      read: row['read'],
      createdAt: created,
      category: row['activity_category'] is String
          ? row['activity_category']
          : 'other',
      actorName: safe('actorName'),
      actorRole: safe('actorRole'),
      entityType: safe('entityType'),
      entityKey: safe('entityKey'),
    );
  }
}

class ActivityInboxPage extends StatefulWidget {
  const ActivityInboxPage({super.key, required this.role});
  final String role;
  @override
  State<ActivityInboxPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<ActivityInboxPage> {
  final _client = Supabase.instance.client;
  final _search = TextEditingController();
  Timer? _poll;
  RealtimeChannel? _channel;
  List<_ActivityNotification> _rows = [];
  String _filter = 'all', _category = 'all', _sort = 'Newest', _draft = '';
  int _page = 0, _size = 10, _total = 0, _unread = 0;
  bool _loading = true, _busy = false;
  String? _error;

  String? get _userId => _client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _load();
    final userId = _userId;
    if (userId != null) {
      _channel = _client.channel('flutter-admin-inbox-$userId')
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (_) => _refreshQuietly(),
        )
        ..subscribe();
    }
    _poll = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _refreshQuietly(),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    final channel = _channel;
    if (channel != null) _client.removeChannel(channel);
    _search.dispose();
    super.dispose();
  }

  Future<void> _refreshQuietly() async {
    if (!mounted || _busy) return;
    await _load(showProgress: false);
  }

  Future<void> _load({bool showProgress = true}) async {
    final user = _client.auth.currentUser;
    if (user == null ||
        user.id.isEmpty ||
        !['admin', 'super_admin'].contains(user.appMetadata['role']) ||
        (user.appMetadata['account_status'] != null &&
            user.appMetadata['account_status'] != 'active')) {
      if (mounted)
        setState(() {
          _loading = false;
          _rows = [];
          _error =
              'Your administrator session is unavailable. Sign in again to view notifications.';
        });
      return;
    }
    if (mounted)
      setState(() {
        if (showProgress) _loading = true;
        _error = null;
      });
    try {
      var query = _client
          .from('notifications')
          .select(
            'id,user_id,title,message,type,read,created_at,data,activity_category',
          )
          .eq('user_id', user.id);
      if (_filter == 'unread') query = query.eq('read', false);
      if (_filter == 'read') query = query.eq('read', true);
      if (_category != 'all') query = query.eq('activity_category', _category);
      final search = _draft.trim().slice(0, 160);
      if (search.isNotEmpty) {
        final literal = search
            .replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')
            .replaceAll('"', '\\"');
        query = query.or('title.ilike."%$literal%",message.ilike."%$literal%"');
      }
      final ascending = _sort == 'Oldest';
      final response = await query
          .order('created_at', ascending: ascending)
          .order('id', ascending: ascending)
          .range(_page * _size, (_page + 1) * _size - 1)
          .count(CountOption.exact);
      final allUnread = await _client
          .from('notifications')
          .select('id')
          .eq('user_id', user.id)
          .eq('read', false)
          .count(CountOption.exact);
      final rows = response.data
          .map((row) => _ActivityNotification.fromRow(row, user.id))
          .toList();
      if (!mounted) return;
      final totalPages = (response.count / _size).ceil();
      if (totalPages > 0 && _page >= totalPages) {
        setState(() {
          _page = totalPages - 1;
        });
        return _load(showProgress: showProgress);
      }
      setState(() {
        _rows = rows;
        _total = response.count;
        _unread = allUnread.count;
        _loading = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _rows = [];
          _error = e.toString();
          _loading = false;
        });
    }
  }

  Future<void> _mark({String? id}) async {
    final userId = _userId;
    if (_busy || userId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (id != null) {
        final update = _client.from('notifications').update({'read': true});
        final updated = await update
            .eq('user_id', userId)
            .eq('id', id)
            .eq('read', false)
            .select('id,user_id,read');
        if (updated.isEmpty) {
          final current = await _client
              .from('notifications')
              .select('id,user_id,read')
              .eq('user_id', userId)
              .eq('id', id)
              .maybeSingle();
          if (current == null ||
              current['id'] != id ||
              current['user_id'] != userId ||
              current['read'] != true)
            throw Exception(
              'This notification could not be marked as read. Refresh and retry.',
            );
        }
      } else {
        final update = _client.from('notifications').update({'read': true});
        await update.eq('user_id', userId).eq('read', false);
        final remaining = await _client
            .from('notifications')
            .select('id')
            .eq('user_id', userId)
            .eq('read', false)
            .limit(1);
        if (remaining.isNotEmpty)
          throw Exception(
            'Your notifications could not be updated. Refresh and retry.',
          );
      }
      await _load(showProgress: false);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _href(_ActivityNotification n) {
    final prefix = widget.role == 'super_admin' ? '/super-admin' : '/admin';
    const destinations = {
      'application': 'loan-applications',
      'applications': 'loan-applications',
      'assignment': 'loan-applications',
      'active_loan': 'active-loans',
      'member': 'all-accounts',
      'accounts': 'all-accounts',
      'documents': 'documents',
      'announcements': 'announcements',
      'system': 'settings',
    };
    final path = destinations[n.entityType];
    if (path != null) {
      final key = n.entityKey;
      return '$prefix/$path${['application', 'applications', 'assignment'].contains(n.entityType) && key != null && RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(key) ? '?application=${Uri.encodeQueryComponent(key)}' : ''}';
    }
    if (['loan_submitted', 'loan_approval', 'loan_rejection'].contains(n.type))
      return '$prefix/loan-applications';
    if (n.type == 'payment_reminder') return '$prefix/active-loans';
    return null;
  }

  String _date(String value) {
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return 'Time unavailable';
    return '${date.day} ${_months[date.month - 1]} ${date.year}, ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Activity Notifications',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              '$_unread unread',
              style: const TextStyle(color: CoopColors.secondaryInk),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: _loading || _busy ? null : () => _load(),
              tooltip: 'Refresh notifications',
              icon: const Icon(Icons.refresh),
            ),
            TextButton.icon(
              onPressed: _busy || _unread == 0 ? null : () => _mark(),
              icon: const Icon(Icons.done_all),
              label: const Text('Mark all read'),
            ),
          ],
        ),
        const Text(
          'Account requests, loan applications, committee decisions, documents and payments. Updates automatically while this page is open.',
          style: TextStyle(color: CoopColors.secondaryInk),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 270,
              child: TextField(
                controller: _search,
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: 'Search activity',
                  prefixIcon: Icon(Icons.search),
                  counterText: '',
                ),
                onSubmitted: (_) {
                  setState(() {
                    _draft = _search.text;
                    _page = 0;
                  });
                  _load();
                },
              ),
            ),
            FilledButton.tonal(
              onPressed: () {
                setState(() {
                  _draft = _search.text;
                  _page = 0;
                });
                _load();
              },
              child: const Text('Search'),
            ),
            _dropdown(
              'Read status',
              _filter,
              const {'all': 'All activity', 'unread': 'Unread', 'read': 'Read'},
              (v) {
                setState(() {
                  _filter = v;
                  _page = 0;
                });
                _load();
              },
            ),
            _dropdown(
              'Category',
              _category,
              const {
                'all': 'All categories',
                'loans': 'Loan Applications',
                'accounts': 'Accounts',
                'approvals': 'Committee & Approvals',
                'documents': 'Documents',
                'payments': 'Payments',
                'announcements': 'Announcements',
                'system': 'System',
                'other': 'Other',
              },
              (v) {
                setState(() {
                  _category = v;
                  _page = 0;
                });
                _load();
              },
            ),
            _dropdown(
              'Sort',
              _sort,
              const {'Newest': 'Newest', 'Oldest': 'Oldest'},
              (v) {
                setState(() {
                  _sort = v;
                  _page = 0;
                });
                _load();
              },
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _error!,
              style: const TextStyle(color: CoopColors.danger),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: _loading
              ? const SizedBox()
              : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Activity notifications unavailable. Retry to check your inbox.',
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () => _load(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : _rows.isEmpty
              ? const Center(child: Text('No activity notifications found.'))
              : ListView.builder(
                  itemCount: _rows.length,
                  itemBuilder: (context, index) {
                    final row = _rows[index];
                    final href = _href(row);
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!row.read)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8, right: 8),
                                    child: Icon(
                                      Icons.circle,
                                      size: 8,
                                      color: CoopColors.forest,
                                    ),
                                  ),
                                Expanded(
                                  child: Text(
                                    row.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  _date(row.createdAt),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: CoopColors.secondaryInk,
                                  ),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                row.message,
                                style: const TextStyle(
                                  color: CoopColors.secondaryInk,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Chip(label: Text(row.category)),
                                if (row.actorName != null)
                                  Text(
                                    '${row.actorName}${row.actorRole == null ? '' : ' · ${row.actorRole!.replaceAll('_', ' ')}'}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: CoopColors.secondaryInk,
                                    ),
                                  ),
                                if (href != null)
                                  TextButton(
                                    onPressed: () => launchUrl(
                                      Uri.base.resolve(href),
                                      webOnlyWindowName: '_self',
                                    ),
                                    child: const Text('View'),
                                  ),
                                if (!row.read)
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _mark(id: row.id),
                                    child: const Text('Mark read'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (!_loading)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DropdownButton<int>(
                value: _size,
                items: const [10, 20, 50]
                    .map(
                      (v) =>
                          DropdownMenuItem(value: v, child: Text('$v / page')),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null)
                    setState(() {
                      _size = v;
                      _page = 0;
                    });
                  _load();
                },
              ),
              IconButton(
                onPressed: _page > 0
                    ? () {
                        setState(() => _page--);
                        _load();
                      }
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${_page + 1}/${(_total / _size).ceil().clamp(1, 999999)}'),
              IconButton(
                onPressed: (_page + 1) * _size < _total
                    ? () {
                        setState(() => _page++);
                        _load();
                      }
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              Text('$_total notifications'),
            ],
          ),
      ],
    ),
  );

  Widget _dropdown(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> changed,
  ) => SizedBox(
    width: 210,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: options.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (v) {
        if (v != null) changed(v);
      },
    ),
  );
}

extension on String {
  String slice(int start, int end) => substring(start, end.clamp(0, length));
}
