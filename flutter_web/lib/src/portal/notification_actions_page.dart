import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';

class _MemberRecipient {
  const _MemberRecipient(this.id, this.name, this.email);
  final String id, name, email;
}

class _OutgoingMessage {
  const _OutgoingMessage({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.recipient,
    required this.count,
    required this.status,
    required this.createdAt,
    required this.scheduledAt,
  });
  final String id, title, message, type, recipient, status, createdAt;
  final int count;
  final String? scheduledAt;

  factory _OutgoingMessage.parse(Map row) {
    if (row['user_id'] != null ||
        row['id'] is! String ||
        row['title'] is! String ||
        row['message'] is! String ||
        row['type'] is! String ||
        row['recipient_summary'] is! String ||
        row['recipient_count'] is! num ||
        !(row['recipient_count'] as num).isFinite ||
        (row['recipient_count'] as num) < 0 ||
        (row['recipient_count'] as num) > 9007199254740991 ||
        (row['recipient_count'] as num).toInt() != row['recipient_count'] ||
        !['sent', 'scheduled', 'failed'].contains(row['status']) ||
        row['created_at'] is! String ||
        DateTime.tryParse(row['created_at']) == null ||
        (row['scheduled_at'] != null &&
            (row['scheduled_at'] is! String ||
                DateTime.tryParse(row['scheduled_at']) == null))) {
      throw const FormatException(
        'Outgoing history has an unsupported format. Delivery status cannot be confirmed.',
      );
    }
    return _OutgoingMessage(
      id: row['id'],
      title: row['title'],
      message: row['message'],
      type: row['type'],
      recipient: row['recipient_summary'],
      count: (row['recipient_count'] as num).toInt(),
      status: row['status'],
      createdAt: row['created_at'],
      scheduledAt: row['scheduled_at'] as String?,
    );
  }
}

class NotificationActionsPage extends StatefulWidget {
  const NotificationActionsPage({
    super.key,
    required this.showHistory,
    required this.onSent,
  });
  final bool showHistory;
  final VoidCallback onSent;
  @override
  State<NotificationActionsPage> createState() =>
      _NotificationActionsPageState();
}

class _NotificationActionsPageState extends State<NotificationActionsPage> {
  final _api = PortalApi();
  final _title = TextEditingController(),
      _message = TextEditingController(),
      _memberSearch = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _client = Supabase.instance.client;
  List<_MemberRecipient> _members = [];
  List<_OutgoingMessage> _outgoing = [];
  _MemberRecipient? _selected;
  String _sendTo = 'allMembers',
      _type = 'Information',
      _status = 'all',
      _sort = 'Newest',
      _search = '';
  String _error = '', _serviceError = '';
  bool _loadingMembers = true,
      _loadingService = true,
      _loadingOutbox = true,
      _busy = false;
  bool _serviceEnabled = false;
  int _page = 0, _size = 10, _total = 0;

  bool get _canSend {
    final user = _client.auth.currentUser;
    if (user == null ||
        (user.appMetadata['account_status'] != null &&
            user.appMetadata['account_status'] != 'active'))
      return false;
    if (user.appMetadata['role'] == 'super_admin') return true;
    final p = user.appMetadata['admin_privileges'];
    return p is List && p.contains('notifications.send');
  }

  @override
  void initState() {
    super.initState();
    if (widget.showHistory) {
      _loadOutbox();
    } else {
      _loadService();
      _loadMembers();
    }
  }

  @override
  void didUpdateWidget(covariant NotificationActionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showHistory != oldWidget.showHistory) {
      if (widget.showHistory)
        _loadOutbox();
      else {
        _loadService();
        _loadMembers();
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    _memberSearch.dispose();
    super.dispose();
  }

  Future<void> _loadService() async {
    if (!_canSend) {
      setState(() {
        _serviceError =
            'Member notification privileges are required to compose and view outgoing messages.';
        _loadingService = false;
        _serviceEnabled = false;
      });
      return;
    }
    setState(() {
      _loadingService = true;
      _serviceError = '';
    });
    try {
      final result = await _api.get('/api/admin/notifications');
      if (result is! Map || result['delivery_enabled'] != true)
        throw Exception(
          'Notification delivery is unavailable. Refresh and retry.',
        );
      if (mounted)
        setState(() {
          _serviceEnabled = true;
          _loadingService = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _serviceEnabled = false;
          _serviceError = e.toString();
          _loadingService = false;
        });
    }
  }

  Future<void> _loadMembers() async {
    if (!_canSend) {
      if (mounted) setState(() => _loadingMembers = false);
      return;
    }
    setState(() {
      _loadingMembers = true;
      _error = '';
    });
    try {
      var session = _client.auth.currentSession;
      if (session == null)
        throw Exception('Sign in again to load member recipients.');
      FunctionResponse response;
      try {
        response = await _client.functions.invoke(
          'list-admin-accounts',
          body: <String, dynamic>{},
          headers: {'Authorization': 'Bearer ${session.accessToken}'},
        );
      } on FunctionException catch (e) {
        if (e.status != 401) rethrow;
        final refreshed = await _client.auth.refreshSession();
        session = refreshed.session;
        if (session == null) rethrow;
        response = await _client.functions.invoke(
          'list-admin-accounts',
          body: <String, dynamic>{},
          headers: {'Authorization': 'Bearer ${session.accessToken}'},
        );
      }
      final data = response.data;
      if (data is! Map || data['success'] != true || data['accounts'] is! List)
        throw const FormatException(
          'The secure account service returned an invalid recipient list.',
        );
      final members = <_MemberRecipient>[];
      for (final value in data['accounts'] as List) {
        if (value is! Map) continue;
        if (value['role'] != 'Member' ||
            value['status'] != 'Active' ||
            value['profileLinked'] != true ||
            value['authUserId'] is! String ||
            (value['authUserId'] as String).isEmpty ||
            value['idNumber'] is! String ||
            value['fullName'] is! String)
          continue;
        members.add(
          _MemberRecipient(
            value['idNumber'],
            value['fullName'],
            value['email']?.toString() ?? '',
          ),
        );
      }
      if (mounted)
        setState(() {
          _members = members;
          _loadingMembers = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e is FunctionException
              ? (e.details?.toString() ??
                    'Member recipients could not be loaded. Retry.')
              : e.toString();
          _loadingMembers = false;
        });
    }
  }

  Future<void> _loadOutbox() async {
    final user = _client.auth.currentUser;
    if (!_canSend || user == null) {
      setState(() {
        _error = 'Outgoing history requires member notification privileges.';
        _loadingOutbox = false;
        _outgoing = [];
      });
      return;
    }
    setState(() {
      _loadingOutbox = true;
      _error = '';
    });
    try {
      var query = _client
          .from('notifications')
          .select(
            'id,user_id,title,message,type,send_to,recipient_summary,recipient_count,status,created_at,scheduled_at',
          )
          .isFilter('user_id', null)
          .not('send_to', 'is', null);
      if (_status != 'all') query = query.eq('status', _status);
      if (_search.isNotEmpty) {
        final escaped = _search
            .trim()
            .substring(0, _search.trim().length.clamp(0, 160))
            .replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
        query = query.ilike('title', '%$escaped%');
      }
      final ascending = _sort == 'Oldest';
      final response = await query
          .order('created_at', ascending: ascending)
          .order('id', ascending: ascending)
          .range(_page * _size, (_page + 1) * _size - 1)
          .count(CountOption.exact);
      final values = response.data
          .map((row) => _OutgoingMessage.parse(row))
          .toList();
      if (!mounted) return;
      final lastPage = ((response.count + _size - 1) ~/ _size - 1).clamp(
        0,
        999999,
      );
      if (_page > lastPage) {
        setState(() => _page = lastPage);
        return _loadOutbox();
      }
      setState(() {
        _outgoing = values;
        _total = response.count;
        _loadingOutbox = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _outgoing = [];
          _error = e.toString();
          _loadingOutbox = false;
        });
    }
  }

  List<_MemberRecipient> get _matchingMembers {
    final q = _memberSearch.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _members
        .where((m) => '${m.name} ${m.email} ${m.id}'.toLowerCase().contains(q))
        .take(5)
        .toList();
  }

  Future<void> _submit() async {
    if (_busy ||
        !_serviceEnabled ||
        _loadingMembers ||
        _members.isEmpty ||
        !(_form.currentState?.validate() ?? false))
      return;
    if (_sendTo == 'specificMember' && _selected == null) {
      setState(() => _error = 'Choose an active member recipient.');
      return;
    }
    final member = _sendTo == 'specificMember' ? _selected : null;
    final recipientCount = member == null ? _members.length : 1;
    final recipientSummary = member == null
        ? '$recipientCount members'
        : '1 member';
    final payload = <String, dynamic>{
      'title': _title.text.trim(),
      'message': _message.text.trim(),
      'type': _type,
      'sendTo': _sendTo,
      'recipientSummary': recipientSummary,
      'recipientCount': recipientCount,
      'scheduledAt': null,
      'memberId': member?.id,
      'memberName': member?.name,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    final action = 'send-notification', target = member?.id ?? _sendTo;
    final password = TextEditingController();
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final verified = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Verify your identity'),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: password,
              obscureText: true,
              autofocus: true,
              maxLength: 1024,
              decoration: const InputDecoration(labelText: 'Your password'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Verify'),
            ),
          ],
        ),
      );
      if (verified != true || !mounted) return;
      if (password.text.isEmpty || password.text.length > 1024)
        throw Exception('Enter your account password to continue.');
      final response = await _api.post(
        '/api/admin/notifications',
        body: {
          'mode': 'verify',
          'action': action,
          'target': target,
          'payload': payload,
          'password': password.text,
        },
      );
      if (response is! Map ||
          response['grant'] is! String ||
          (response['grant'] as String).isEmpty)
        throw Exception(
          'The notification service did not issue a verification grant.',
        );
      final grant = response['grant'] as String;
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm member notification'),
          content: Text(
            'Send “${payload['title']}” as ${payload['type']} to $recipientSummary${member == null ? '' : ' (${member.name})'}? The delivery service will report the actual recipient count.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Send now'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await _api.post(
        '/api/admin/notifications',
        body: {
          'mode': 'execute',
          'action': action,
          'target': target,
          'payload': payload,
          'grant': grant,
        },
      );
      if (result is! Map || result['success'] != true)
        throw Exception(
          'The notification service did not confirm delivery. Check outgoing history before retrying.',
        );
      final details = result['result'] is Map
          ? result['result'] as Map
          : const {};
      final message = details['message'] is String
          ? details['message'] as String
          : 'Notification request completed. Check outgoing history for delivery confirmation.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result['warning'] is String
                  ? '${result['warning']} $message'
                  : message,
            ),
          ),
        );
        _title.clear();
        _message.clear();
        _selected = null;
        _memberSearch.clear();
        widget.onSent();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      password.clear();
      password.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(18),
    child: widget.showHistory ? _history() : _composer(),
  );

  Widget _composer() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Compose Member Notification',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 4),
      const Text(
        'Send a message to the member application. Delivery requires notification privileges and your account password.',
        style: TextStyle(color: CoopColors.secondaryInk),
      ),
      if (_loadingService || _loadingMembers) const LinearProgressIndicator(),
      if (_serviceError.isNotEmpty) _errorPanel(_serviceError, _loadService),
      if (_error.isNotEmpty) _errorPanel(_error, _loadMembers),
      if (!_canSend)
        const Expanded(
          child: Center(
            child: Text(
              'Your Super Admin must enable member notification privileges for your account.',
            ),
          ),
        )
      else
        Expanded(
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.only(top: 16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: _sendTo,
                          decoration: const InputDecoration(
                            labelText: 'Recipients',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'allMembers',
                              child: Text('All active members'),
                            ),
                            DropdownMenuItem(
                              value: 'specificMember',
                              child: Text('Specific member'),
                            ),
                          ],
                          onChanged: _busy
                              ? null
                              : (v) {
                                  if (v != null)
                                    setState(() {
                                      _sendTo = v;
                                      _selected = null;
                                      _memberSearch.clear();
                                      _error = '';
                                    });
                                },
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _loadingMembers
                                ? 'Loading recipients…'
                                : _error.isNotEmpty
                                ? 'Recipient count unavailable'
                                : '${_sendTo == 'specificMember' ? (_selected == null ? 0 : 1) : _members.length} recipient${_sendTo == 'specificMember' && _selected != null || _sendTo == 'allMembers' && _members.length == 1 ? '' : 's'}',
                            style: const TextStyle(
                              color: CoopColors.secondaryInk,
                            ),
                          ),
                        ),
                        if (_sendTo == 'specificMember') ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _memberSearch,
                            enabled: !_busy,
                            decoration: const InputDecoration(
                              labelText: 'Find a member',
                              prefixIcon: Icon(Icons.search),
                              hintText: 'Name, email or member ID',
                            ),
                            onChanged: (_) => setState(() => _error = ''),
                          ),
                          if (_selected != null)
                            ListTile(
                              title: Text(_selected!.name),
                              subtitle: Text(_selected!.id),
                              trailing: IconButton(
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                        _selected = null;
                                        _memberSearch.clear();
                                        _error = '';
                                      }),
                                icon: const Icon(Icons.close),
                              ),
                            ),
                          if (_selected == null &&
                              _memberSearch.text.isNotEmpty)
                            ..._matchingMembers.map(
                              (m) => ListTile(
                                dense: true,
                                title: Text(m.name),
                                subtitle: Text(m.id),
                                onTap: _busy
                                    ? null
                                    : () => setState(() {
                                        _selected = m;
                                        _memberSearch.text = m.name;
                                        _error = '';
                                      }),
                              ),
                            ),
                          if (_selected == null)
                            FormField<String>(
                              validator: (_) => _selected == null
                                  ? 'Choose an active member.'
                                  : null,
                              builder: (state) => state.hasError
                                  ? Text(
                                      state.errorText!,
                                      style: const TextStyle(
                                        color: CoopColors.danger,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                        ],
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: _type,
                          decoration: const InputDecoration(
                            labelText: 'Notification type',
                          ),
                          items:
                              const [
                                    'Information',
                                    'Reminder',
                                    'Approval',
                                    'Rejection',
                                    'Maintenance',
                                    'Emergency',
                                  ]
                                  .map(
                                    (v) => DropdownMenuItem(
                                      value: v,
                                      child: Text(v),
                                    ),
                                  )
                                  .toList(),
                          onChanged: _busy
                              ? null
                              : (v) => setState(() {
                                  if (v != null) _type = v;
                                }),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _title,
                          enabled: !_busy,
                          maxLength: 200,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Title *',
                          ),
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Enter a notification title.'
                              : v.trim().length > 200
                              ? 'Title must be 200 characters or fewer.'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _message,
                          enabled: !_busy,
                          maxLength: 10000,
                          minLines: 4,
                          maxLines: 8,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Message *',
                            alignLabelWithHint: true,
                          ),
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Enter a notification message.'
                              : v.trim().length > 10000
                              ? 'Message must be 10,000 characters or fewer.'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Send Now · Scheduling is currently unavailable from the notification service.',
                          style: TextStyle(color: CoopColors.secondaryInk),
                        ),
                        if (_error.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _error,
                              style: const TextStyle(color: CoopColors.danger),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed:
                                _busy ||
                                    !_serviceEnabled ||
                                    _loadingMembers ||
                                    _members.isEmpty
                                ? null
                                : _submit,
                            icon: _busy
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.send),
                            label: Text(
                              _busy ? 'Awaiting confirmation…' : 'Send now',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Mobile App Preview',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Chip(label: Text(_type)),
                        Text(
                          _title.text.isEmpty
                              ? 'Notification title'
                              : _title.text,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _message.text.isEmpty
                              ? 'Your member message preview appears here.'
                              : _message.text,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'To: ${_sendTo == 'specificMember' ? (_selected?.name ?? 'Choose a member') : 'All active members'}',
                          style: const TextStyle(
                            color: CoopColors.secondaryInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );

  Widget _history() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Outgoing Notification History',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: _loadingOutbox ? null : _loadOutbox,
            tooltip: 'Refresh outgoing history',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      const Text(
        'Messages sent to members. Delivery statuses are recorded by the notification service.',
        style: TextStyle(color: CoopColors.secondaryInk),
      ),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          _select(
            'Status',
            _status,
            const {
              'all': 'All',
              'sent': 'Sent',
              'scheduled': 'Scheduled',
              'failed': 'Failed',
            },
            (v) {
              setState(() {
                _status = v;
                _page = 0;
              });
              _loadOutbox();
            },
          ),
          _select(
            'Sort',
            _sort,
            const {'Newest': 'Newest', 'Oldest': 'Oldest'},
            (v) {
              setState(() {
                _sort = v;
                _page = 0;
              });
              _loadOutbox();
            },
          ),
          SizedBox(
            width: 230,
            child: TextField(
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: 'Search outgoing titles',
                counterText: '',
                prefixIcon: Icon(Icons.search),
              ),
              onSubmitted: (v) {
                setState(() {
                  _search = v.trim().substring(
                    0,
                    v.trim().length.clamp(0, 160),
                  );
                  _page = 0;
                });
                _loadOutbox();
              },
            ),
          ),
          FilledButton.tonal(
            onPressed: _loadOutbox,
            child: const Text('Search'),
          ),
        ],
      ),
      if (_error.isNotEmpty) _errorPanel(_error, _loadOutbox),
      if (_loadingOutbox) const LinearProgressIndicator(),
      Expanded(
        child: _loadingOutbox
            ? const SizedBox()
            : _error.isNotEmpty
            ? Center(
                child: FilledButton.tonal(
                  onPressed: _loadOutbox,
                  child: const Text('Retry outgoing history'),
                ),
              )
            : _outgoing.isEmpty
            ? const Center(child: Text('No outgoing notifications found.'))
            : ListView(
                children: _outgoing
                    .map(
                      (n) => Card(
                        child: ListTile(
                          title: Text(n.title),
                          subtitle: Text(
                            '${n.message}\n${n.recipient} · ${n.count} recipients · ${n.type}\nCreated ${_date(n.createdAt)}${n.scheduledAt == null ? ' · Send Now' : ' · Scheduled ${_date(n.scheduledAt!)}'}',
                          ),
                          isThreeLine: true,
                          trailing: Chip(label: Text(n.status.toUpperCase())),
                        ),
                      ),
                    )
                    .toList(),
              ),
      ),
      if (!_loadingOutbox)
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            DropdownButton<int>(
              value: _size,
              items: const [10, 20, 50]
                  .map(
                    (v) => DropdownMenuItem(value: v, child: Text('$v / page')),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _size = v);
                _loadOutbox();
              },
            ),
            IconButton(
              onPressed: _page > 0
                  ? () {
                      setState(() => _page--);
                      _loadOutbox();
                    }
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${_page + 1}/${(_total / _size).ceil().clamp(1, 999999)}'),
            IconButton(
              onPressed: (_page + 1) * _size < _total
                  ? () {
                      setState(() => _page++);
                      _loadOutbox();
                    }
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
            Text('$_total messages'),
          ],
        ),
    ],
  );

  Widget _select(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> onChange,
  ) => SizedBox(
    width: 190,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: options.entries
          .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
          .toList(),
      onChanged: (v) {
        if (v != null) onChange(v);
      },
    ),
  );
  Widget _errorPanel(String error, VoidCallback retry) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(error, style: const TextStyle(color: CoopColors.danger)),
        ),
        TextButton(onPressed: retry, child: const Text('Retry')),
      ],
    ),
  );
  String _date(String value) {
    final d = DateTime.tryParse(value)?.toLocal();
    return d == null
        ? 'Time unavailable'
        : '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
