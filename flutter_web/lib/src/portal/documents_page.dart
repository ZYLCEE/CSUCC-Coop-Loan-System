import 'dart:js_interop';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;
import 'package:url_launcher/url_launcher.dart';

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';

@JS('documentTypeCheckReady')
external JSPromise<JSAny?> get _documentTypeCheckReady;

@JS('documentTypeCheck')
external JSPromise<JSString> Function(JSString url, JSString kind)
get _documentTypeCheck;

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({super.key});

  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  final _api = PortalApi();
  List<dynamic> _applications = [];
  bool _busy = true;
  bool _canReview = false;
  bool _canUpload = false;
  bool _canDelete = false;
  bool _sharedTab = false;
  String? _error;
  Map<String, dynamic>? _selected;
  Map<String, dynamic>? _selectedShared;
  List<dynamic> _shared = [];
  final Map<String, String> _uploadRequests = {};
  final Map<String, Map<String, dynamic>> _typeSuggestions = {};
  final Set<String> _checkingTypes = {};

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _api.get('/api/admin/documents?operation=workspace');
      if (result is! Map || result['applications'] is! List)
        throw const FormatException(
          'The document workspace response is incomplete.',
        );
      if (!mounted) return;
      setState(() {
        _applications = result['applications'] as List;
        _canReview = (result['capabilities'] as Map?)?['canReview'] == true;
        _shared = result['shared'] as List? ?? [];
        final user = Supabase.instance.client.auth.currentUser;
        final role = user?.appMetadata['role']?.toString();
        final privileges =
            (user?.appMetadata['admin_privileges'] as List? ?? [])
                .map((v) => v.toString())
                .toSet();
        _canUpload =
            role == 'super_admin' || privileges.contains('documents.upload');
        _canDelete =
            role == 'super_admin' || privileges.contains('documents.delete');
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: _selectedShared != null
        ? _sharedDetail(_selectedShared!)
        : _selected == null
        ? _list()
        : _detail(_selected!),
  );

  Widget _list() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Member Documents'),
                  selected: !_sharedTab,
                  onSelected: (_) => setState(() => _sharedTab = false),
                ),
                ChoiceChip(
                  label: const Text('Shared Documents'),
                  selected: _sharedTab,
                  onSelected: (_) => setState(() => _sharedTab = true),
                ),
              ],
            ),
          ),
          if (_sharedTab && _canUpload)
            IconButton(
              onPressed: _uploadShared,
              icon: const Icon(Icons.upload_file),
              tooltip: 'Upload shared document',
            ),
          IconButton(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh documents',
          ),
        ],
      ),
      if (_error != null) _message(_error!),
      if (_busy) const LinearProgressIndicator(),
      if (_sharedTab)
        Expanded(child: _sharedList())
      else
        Expanded(
          child: _applications.isEmpty && !_busy
              ? const Center(
                  child: Text('No member applications are available.'),
                )
              : ListView.builder(
                  itemCount: _applications.length,
                  itemBuilder: (context, index) {
                    final app = Map<String, dynamic>.from(
                      _applications[index] as Map,
                    );
                    final docs = (app['documents'] as List? ?? [])
                        .whereType<Map>()
                        .toList();
                    final required = (app['requiredKinds'] as List? ?? [])
                        .cast<String>();
                    final missing = required
                        .where((kind) => !docs.any((d) => d['kind'] == kind))
                        .toList();
                    final verified = docs
                        .where((d) => _latestReview(d)['status'] == 'verified')
                        .length;
                    return Card(
                      child: ListTile(
                        title: Text(
                          app['memberName']?.toString() ??
                              'Member not recorded',
                        ),
                        subtitle: Text(
                          '${app['memberNumber'] ?? 'ID not recorded'} · ${app['loanType'] ?? 'Loan'} · ${app['applicationId'] ?? ''}\n${required.isEmpty ? 'Requirements unavailable' : '${required.length - missing.length} of ${required.length} required files uploaded'} · $verified verified',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => setState(() => _selected = app),
                      ),
                    );
                  },
                ),
        ),
    ],
  );

  Widget _sharedList() => _shared.isEmpty
      ? const Center(child: Text('No shared documents are available.'))
      : ListView.builder(
          itemCount: _shared.length,
          itemBuilder: (context, index) {
            final item = Map<String, dynamic>.from(_shared[index] as Map);
            final audience = item['audience'] == 'staff'
                ? 'Staff only'
                : item['audience'] == 'all'
                ? 'All members'
                : '${(item['recipients'] as List? ?? []).length} selected members';
            return Card(
              child: ListTile(
                title: Text(
                  item['title']?.toString() ??
                      item['filename']?.toString() ??
                      'Document',
                ),
                subtitle: Text(
                  '${item['category']} · ${item['filename']}\n$audience · ${item['status']}',
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => _selectedShared = item),
              ),
            );
          },
        );

  Widget _sharedDetail(Map<String, dynamic> item) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        onPressed: () => setState(() => _selectedShared = null),
        icon: const Icon(Icons.arrow_back),
        label: const Text('Back to shared documents'),
      ),
      Text(
        item['title']?.toString() ?? 'Document',
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
      Text(
        '${item['category'] ?? 'Staff library'} · ${item['filename'] ?? ''} · ${item['status'] ?? ''}',
      ),
      if ((item['description']?.toString() ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(item['description'].toString()),
        ),
      Text(
        'Uploaded by ${item['uploadedBy'] ?? 'Not recorded'} · ${item['createdAt'] ?? ''}',
      ),
      Text(
        'Audience: ${item['audience'] == 'all'
            ? 'All members'
            : item['audience'] == 'staff'
            ? 'Staff only'
            : 'Selected members'}',
      ),
      if (item['audience'] == 'selected') ...[
        for (final person
            in (item['recipients'] as List? ?? []).whereType<Map>())
          ListTile(
            dense: true,
            title: Text(person['name']?.toString() ?? 'Member'),
            subtitle: Text(
              '${person['memberNumber'] ?? ''}${person['active'] == false ? ' · Inactive' : ''}',
            ),
          ),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [
          FilledButton.tonalIcon(
            onPressed: () => _openSharedFile(item),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open file'),
          ),
          if (item['source'] == 'shared' &&
              item['status'] == 'draft' &&
              _canUpload)
            FilledButton.icon(
              onPressed: () => _publishDraft(item),
              icon: const Icon(Icons.publish),
              label: const Text('Publish document'),
            ),
          if (_canDelete)
            OutlinedButton.icon(
              onPressed: () => _deleteShared(item),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete document'),
            ),
        ],
      ),
    ],
  );

  Future<void> _openSharedFile(Map<String, dynamic> item) async {
    try {
      final query = Uri(
        queryParameters: {
          'operation': 'file',
          'kind': item['source'] == 'legacy' ? 'legacy' : 'shared',
          'id': item['id'].toString(),
        },
      ).query;
      final result = await _api.get('/api/admin/documents?$query');
      final url = result is Map
          ? Uri.tryParse(result['url']?.toString() ?? '')
          : null;
      if (url == null || !await launchUrl(url, webOnlyWindowName: '_blank'))
        throw Exception(
          'The private file link could not be opened. Refresh and retry.',
        );
    } catch (e) {
      if (mounted) _messageDialog(e.toString());
    }
  }

  Future<void> _publishDraft(Map<String, dynamic> item) async {
    final audience = ValueNotifier<String>(
      item['audience'] == 'selected' ? 'selected' : 'all',
    );
    final ids = (item['recipients'] as List? ?? [])
        .map((r) => r['id'].toString())
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Publish shared document'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Publish “${item['title']}” to the member document library?'),
            const SizedBox(height: 12),
            ValueListenableBuilder<String>(
              valueListenable: audience,
              builder: (context, value, _) => DropdownButtonFormField<String>(
                initialValue: value,
                decoration: const InputDecoration(labelText: 'Audience'),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All members')),
                  DropdownMenuItem(
                    value: 'selected',
                    child: Text('Selected members'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) audience.value = v;
                },
              ),
            ),
            if (item['audience'] == 'selected')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Selected recipients: ${ids.length}'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Publish'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      if (audience.value == 'selected' && ids.isEmpty)
        throw Exception('Select at least one member before publishing.');
      await _api.post(
        '/api/admin/documents',
        body: {
          'operation': 'publish',
          'id': item['id'],
          'updatedAt': item['updatedAt'],
          'title': item['title'],
          'category': item['category'],
          'description': item['description'] ?? '',
          'audience': audience.value,
          'recipientIds': audience.value == 'all' ? <String>[] : ids,
        },
      );
      await _load();
      if (mounted) {
        setState(() => _selectedShared = null);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Document published.')));
      }
    } catch (e) {
      if (mounted) _messageDialog(e.toString());
    }
  }

  Future<void> _deleteShared(Map<String, dynamic> item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text(
          'Remove “${item['title'] ?? item['filename']}” from the document library?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _api.delete(
        '/api/admin/documents',
        body: {
          'id': item['id'],
          if (item['updatedAt'] != null) 'updatedAt': item['updatedAt'],
        },
      );
      await _load();
      if (mounted) setState(() => _selectedShared = null);
    } catch (e) {
      if (mounted) _messageDialog(e.toString());
    }
  }

  String _uuid() {
    final random = Random.secure();
    final b = List<int>.generate(16, (_) => random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  Future<void> _uploadShared() async {
    final title = TextEditingController(),
        description = TextEditingController(),
        recipientSearch = TextEditingController();
    final selected = <Map<String, dynamic>>[];
    var category = 'Forms', audience = 'all', error = '', busy = false;
    List<Map<String, dynamic>> results = [];
    String? fileName;
    Uint8List? bytes;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Upload shared document'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: title,
                    maxLength: 160,
                    decoration: const InputDecoration(
                      labelText: 'Document title *',
                    ),
                  ),
                  TextField(
                    controller: description,
                    maxLength: 2000,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: const ['Forms', 'Guides', 'Checklists', 'Other']
                        .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                        .toList(),
                    onChanged: busy
                        ? null
                        : (v) {
                            if (v != null) refresh(() => category = v);
                          },
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: audience,
                    decoration: const InputDecoration(
                      labelText: 'Who can see this document?',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('All members'),
                      ),
                      DropdownMenuItem(
                        value: 'selected',
                        child: Text('Selected members'),
                      ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) {
                            if (v != null) refresh(() => audience = v);
                          },
                  ),
                  if (audience == 'selected') ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: recipientSearch,
                            decoration: const InputDecoration(
                              labelText: 'Search members by name or ID',
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  final q = recipientSearch.text.trim();
                                  if (q.length < 2) {
                                    refresh(
                                      () => error =
                                          'Enter at least 2 characters to search.',
                                    );
                                    return;
                                  }
                                  try {
                                    final found = await _api.get(
                                      '/api/admin/documents?${Uri(queryParameters: {'operation': 'recipients', 'search': q}).query}',
                                    );
                                    refresh(() {
                                      results = (found as List)
                                          .whereType<Map>()
                                          .map(
                                            (r) => Map<String, dynamic>.from(r),
                                          )
                                          .toList();
                                      error = '';
                                    });
                                  } catch (e) {
                                    refresh(() => error = e.toString());
                                  }
                                },
                          icon: const Icon(Icons.search),
                          tooltip: 'Find members',
                        ),
                      ],
                    ),
                    ...results
                        .where((r) => !selected.any((s) => s['id'] == r['id']))
                        .map(
                          (r) => ListTile(
                            dense: true,
                            title: Text(r['name']?.toString() ?? 'Member'),
                            subtitle: Text(r['memberNumber']?.toString() ?? ''),
                            trailing: IconButton(
                              onPressed: selected.length >= 100
                                  ? null
                                  : () => refresh(() {
                                      selected.add(r);
                                      results = [];
                                      recipientSearch.clear();
                                    }),
                              icon: const Icon(Icons.add),
                            ),
                          ),
                        ),
                    Wrap(
                      spacing: 4,
                      children: selected
                          .map(
                            (r) => InputChip(
                              label: Text(r['name'].toString()),
                              onDeleted: busy
                                  ? null
                                  : () => refresh(() => selected.remove(r)),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.attach_file),
                    title: Text(
                      fileName ?? 'Choose PDF, DOCX, PNG or JPG · up to 10 MB',
                    ),
                    trailing: TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              final input = web.HTMLInputElement()
                                ..type = 'file'
                                ..accept = '.pdf,.docx,.png,.jpg,.jpeg';
                              web.document.body?.append(input);
                              input.click();
                              await input.onChange.first;
                              final f = input.files?.item(0);
                              input.remove();
                              if (f == null) return;
                              if (f.size <= 0 || f.size > 10485760) {
                                refresh(
                                  () => error =
                                      'Choose a non-empty file of up to 10 MB.',
                                );
                                return;
                              }
                              final ext = f.name.split('.').last.toLowerCase();
                              if (![
                                'pdf',
                                'docx',
                                'png',
                                'jpg',
                                'jpeg',
                              ].contains(ext)) {
                                refresh(
                                  () => error =
                                      'Choose a PDF, DOCX, PNG or JPG file.',
                                );
                                return;
                              }
                              final buffer = await f.arrayBuffer().toDart;
                              refresh(() {
                                fileName = f.name;
                                bytes = Uint8List.view(buffer.toDart);
                                error = '';
                              });
                            },
                      child: const Text('Choose file'),
                    ),
                  ),
                  if (error.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        error,
                        style: const TextStyle(color: CoopColors.danger),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: busy || bytes == null
                  ? null
                  : () => _saveUpload(
                      ctx,
                      refresh,
                      false,
                      title,
                      description,
                      category,
                      audience,
                      selected,
                      fileName!,
                      bytes!,
                      (value) => refresh(() => busy = value),
                      (value) => error = value,
                    ),
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(),
                    )
                  : const Text('Save draft'),
            ),
            FilledButton(
              onPressed: busy || bytes == null
                  ? null
                  : () => _saveUpload(
                      ctx,
                      refresh,
                      true,
                      title,
                      description,
                      category,
                      audience,
                      selected,
                      fileName!,
                      bytes!,
                      (value) => refresh(() => busy = value),
                      (value) => error = value,
                    ),
              child: const Text('Review and publish'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    description.dispose();
    recipientSearch.dispose();
  }

  Future<void> _saveUpload(
    BuildContext ctx,
    StateSetter refresh,
    bool publish,
    TextEditingController title,
    TextEditingController description,
    String category,
    String audience,
    List<Map<String, dynamic>> recipients,
    String filename,
    Uint8List bytes,
    void Function(bool) setBusy,
    void Function(String) setError,
  ) async {
    final cleanTitle = title.text.trim(),
        cleanDescription = description.text.trim();
    if (cleanTitle.isEmpty ||
        cleanTitle.length > 160 ||
        cleanDescription.length > 2000 ||
        (audience == 'selected' && recipients.isEmpty)) {
      refresh(
        () => setError(
          cleanTitle.isEmpty
              ? 'Enter a document title.'
              : audience == 'selected' && recipients.isEmpty
              ? 'Select at least one recipient.'
              : 'Check the title, description and recipients.',
        ),
      );
      return;
    }
    if (publish &&
        await showDialog<bool>(
              context: ctx,
              builder: (confirmContext) => AlertDialog(
                title: const Text('Confirm publication'),
                content: Text(
                  'Make “$cleanTitle” available to ${audience == 'all' ? 'all members' : '${recipients.length} selected members'}?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(confirmContext, false),
                    child: const Text('Back'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(confirmContext, true),
                    child: const Text('Publish'),
                  ),
                ],
              ),
            ) !=
            true)
      return;
    refresh(() {
      setBusy(true);
      setError('');
    });
    final fingerprint = bytes
        .fold<int>(
          2166136261,
          (hash, byte) => ((hash ^ byte) * 16777619) & 0xffffffff,
        )
        .toRadixString(16);
    final requestKey =
        '$fingerprint|$filename|$publish|$cleanTitle|$category|$cleanDescription|$audience|${recipients.map((r) => r['id']).join(',')}';
    final requestId = _uploadRequests.putIfAbsent(requestKey, _uuid);
    try {
      await _api.postMultipart(
        '/api/admin/documents',
        bytes: bytes,
        filename: filename,
        fields: {
          'id': requestId,
          'publish': publish,
          'title': cleanTitle,
          'category': category,
          'description': cleanDescription,
          'audience': audience,
          'recipientIds': recipients.map((r) => r['id'].toString()).toList(),
        },
      );
      _uploadRequests.remove(requestKey);
      if (mounted) Navigator.pop(ctx);
      await _load();
      if (mounted) {
        setState(() => _sharedTab = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              publish ? 'Document published.' : 'Private staff draft saved.',
            ),
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted)
        refresh(() {
          setBusy(false);
          setError(e.toString());
        });
    }
  }

  Map _latestReview(Map doc, [dynamic versionId]) {
    final versions = (doc['versions'] as List? ?? []);
    final newest = versions.isEmpty
        ? null
        : versions.reduce(
            (a, b) => (a['version'] as num) >= (b['version'] as num) ? a : b,
          );
    final vid = versionId ?? newest?['id'];
    final reviews = (doc['reviews'] as List? ?? [])
        .whereType<Map>()
        .where((r) => r['versionId'] == vid)
        .toList();
    reviews.sort(
      (a, b) =>
          DateTime.tryParse(b['createdAt']?.toString() ?? '')?.compareTo(
            DateTime.tryParse(a['createdAt']?.toString() ?? '') ??
                DateTime(1970),
          ) ??
          0,
    );
    return reviews.isEmpty ? const {} : reviews.first;
  }

  Widget _detail(Map<String, dynamic> app) {
    final docs = (app['documents'] as List? ?? []).whereType<Map>().toList();
    final kinds = <String>{
      ...(app['requiredKinds'] as List? ?? const []),
      ...docs.map((d) => d['kind'].toString()),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () => setState(() => _selected = null),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Back to member documents'),
        ),
        Text(
          '${app['memberName']} · ${app['memberNumber']} · ${app['applicationId']}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        if (app['requiredKinds'] == null)
          _message(
            'Requirements could not be loaded. Refresh the current loan policy before confirming completeness.',
          ),
        Expanded(
          child: ListView(
            children: kinds.map((kind) {
              final doc = docs.where((d) => d['kind'] == kind).firstOrNull;
              if (doc == null)
                return ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(_kind(kind)),
                  subtitle: const Text(
                    'This required file has not been uploaded.',
                  ),
                );
              final versions =
                  (doc['versions'] as List? ?? []).whereType<Map>().toList()
                    ..sort(
                      (a, b) =>
                          (b['version'] as num).compareTo(a['version'] as num),
                    );
              final latest = versions.isEmpty ? null : versions.first;
              final review = _latestReview(doc);
              return Card(
                child: ExpansionTile(
                  title: Text(_kind(kind)),
                  subtitle: Text(
                    '${latest?['name'] ?? 'File unavailable'} · ${review['status'] ?? 'To review'}',
                  ),
                  children: [
                    ...versions.map((v) {
                      final key = _checkKey(doc, v);
                      final suggestion = _typeSuggestions[key];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.insert_drive_file_outlined,
                              ),
                              title: Text(
                                'Version ${v['version']} · ${v['name']}',
                              ),
                              subtitle: Text(
                                '${v['uploadedBy'] ?? ''} · ${v['uploadedAt'] ?? ''}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    icon: const Icon(
                                      Icons.document_scanner_outlined,
                                    ),
                                    tooltip: 'Check document type',
                                    onPressed: _checkingTypes.contains(key)
                                        ? null
                                        : () => _suggestType(doc, v),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.open_in_new),
                                    tooltip: 'Open file',
                                    onPressed: () {
                                      _openFile(doc, v);
                                      _suggestType(doc, v);
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (_checkingTypes.contains(key))
                              const Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Checking document text in this browser…',
                                    ),
                                  ],
                                ),
                              ),
                            if (suggestion != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  '${suggestion['message']} · ${suggestion['detail']}',
                                  style: TextStyle(
                                    color: suggestion['tone'] == 'success'
                                        ? Colors.green.shade800
                                        : Colors.orange.shade900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Text(
                        'A clear category match is recorded as verified automatically when you open the file. Inspect the original; unclear or mismatched files remain pending. OCR text is not saved or sent to an AI service, and this does not validate identity details or authenticity.',
                      ),
                    ),
                    if (review['reason'] != null)
                      ListTile(
                        title: const Text('Replacement reason'),
                        subtitle: Text(review['reason'].toString()),
                      ),
                    if (_canReview && latest != null)
                      if (![
                        'pending',
                        'under review',
                      ].contains(app['loanStatus']))
                        const ListTile(
                          title: Text(
                            'Replacement requests are available while the loan application is Pending or Under Review.',
                          ),
                        )
                      else
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: review['status'] == 'needs_replacement'
                                ? null
                                : () => _review(doc, latest, 'needs_replacement'),
                            icon: const Icon(Icons.report_gmailerrorred),
                            label: const Text('Request replacement'),
                          ),
                        ),
                    if (!_canReview)
                      const ListTile(
                        title: Text(
                          'Document review permission is required to save verification decisions.',
                        ),
                      ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Future<void> _openFile(Map doc, Map version) async {
    try {
      final id = Uri.encodeComponent(doc['id'].toString());
      final vid = version['id'] == null
          ? ''
          : '&versionId=${Uri.encodeComponent(version['id'].toString())}';
      final result = await _api.get(
        '/api/admin/documents?operation=file&kind=member&id=$id$vid',
      );
      final url = result is Map
          ? Uri.tryParse(result['url']?.toString() ?? '')
          : null;
      if (url == null || !await launchUrl(url, webOnlyWindowName: '_blank'))
        throw Exception(
          'The secure file link could not be opened. Refresh and retry.',
        );
    } catch (e) {
      if (mounted) _messageDialog(e.toString());
    }
  }

  String _checkKey(Map doc, Map version) =>
      '${doc['id']}:${version['id'] ?? version['version']}';

  Future<void> _suggestType(Map doc, Map version) async {
    final key = _checkKey(doc, version);
    if (_checkingTypes.contains(key)) return;
    setState(() {
      _checkingTypes.add(key);
      _typeSuggestions.remove(key);
    });
    try {
      await _documentTypeCheckReady.toDart;
      final id = Uri.encodeComponent(doc['id'].toString());
      final versionId = version['id'] == null
          ? ''
          : '&versionId=${Uri.encodeComponent(version['id'].toString())}';
      final result = await _api.get(
        '/api/admin/documents?operation=file&kind=member&id=$id$versionId',
      );
      final url = result is Map ? result['url']?.toString() : null;
      if (url == null || url.isEmpty) {
        throw Exception('The secure document link could not be loaded.');
      }
      final json = (await _documentTypeCheck(
        url.toJS,
        doc['kind'].toString().toJS,
      ).toDart).toDart;
      final parsed = jsonDecode(json);
      if (parsed is! Map<String, dynamic>) {
        throw const FormatException(
          'The document check returned an invalid result.',
        );
      }
      final suggestion = Map<String, dynamic>.from(parsed);
      final previous = _latestReview(doc, version['id']);
      if (suggestion['tone'] == 'success' &&
          _canReview &&
          previous['status'] != 'verified' &&
          previous['status'] != 'needs_replacement' &&
          version['id'] is String) {
        await _api.post(
          '/api/admin/documents',
          body: {
            'operation': 'auto_review',
            'documentId': doc['id'],
            'versionId': version['id'],
            'expectedReviewId': previous['id'],
            'detectedKind': doc['kind'],
          },
        );
        suggestion['message'] =
            '${suggestion['message']} · Verified automatically';
        suggestion['detail'] =
            'The document type matched this requirement. The review event was recorded under your administrator account.';
        await _load();
        final refreshed = _applications
            .whereType<Map>()
            .where((app) => app['applicationId'] == _selected?['applicationId'])
            .firstOrNull;
        if (mounted && refreshed != null) {
          setState(() => _selected = Map<String, dynamic>.from(refreshed));
        }
      }
      if (mounted) setState(() => _typeSuggestions[key] = suggestion);
    } catch (e) {
      if (mounted) {
        setState(
          () => _typeSuggestions[key] = {
            'message': 'Automatic check unavailable',
            'detail': e.toString(),
            'tone': 'warning',
          },
        );
      }
    } finally {
      if (mounted) setState(() => _checkingTypes.remove(key));
    }
  }

  Future<void> _review(Map doc, Map version, String? status) async {
    final reason = TextEditingController();
    final password = TextEditingController();
    final replacement = status == 'needs_replacement';
    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          replacement ? 'Request document replacement' : 'Verify document',
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (replacement)
                TextField(
                  controller: reason,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Reason for replacement',
                    hintText: 'Explain what needs correcting',
                  ),
                ),
              TextField(
                controller: password,
                obscureText: true,
                maxLength: 1024,
                decoration: const InputDecoration(
                  labelText: 'Your account password',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              replacement ? 'Confirm request' : 'Confirm verification',
            ),
          ),
        ],
      ),
    );
    if (submitted != true) return;
    try {
      if (password.text.isEmpty)
        throw Exception('Enter your account password to confirm this review.');
      if (replacement && reason.text.trim().isEmpty)
        throw Exception('Enter a replacement reason for the member.');
      await _api.post(
        '/api/admin/documents',
        body: {
          'operation': 'review',
          'documentId': doc['id'],
          'versionId': version['id'],
          'expectedReviewId': _latestReview(doc, version['id'])['id'],
          'status': replacement ? 'needs_replacement' : 'verified',
          'reason': replacement ? reason.text.trim() : null,
          'password': password.text,
        },
      );
      await _load();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              replacement
                  ? 'Replacement request recorded.'
                  : 'Document verified.',
            ),
          ),
        );
    } catch (e) {
      if (mounted) _messageDialog(e.toString());
    }
  }

  String _kind(String kind) =>
      const {
        'validId': 'Valid ID',
        'payslip': 'Pay Slip',
        'collateral': 'Collateral Document',
        'employerCertification': 'Employer Certification',
        'supporting': 'Supporting Document',
      }[kind] ??
      kind;
  Widget _message(String value) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.all(12),
    color: CoopColors.sunshine.withValues(alpha: .16),
    child: Text(value),
  );
  Future<void> _messageDialog(String value) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(value),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
