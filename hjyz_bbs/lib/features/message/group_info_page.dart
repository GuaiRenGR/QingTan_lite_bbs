import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/error_view.dart';
import '../../core/widgets/safe_network_image.dart';

class GroupInfoPage extends StatefulWidget {
  final int groupId;
  final String initialName;
  final ApiClient? client;

  const GroupInfoPage({
    super.key,
    required this.groupId,
    required this.initialName,
    this.client,
  });

  @override
  State<GroupInfoPage> createState() => _GroupInfoPageState();
}

class _GroupInfoPageState extends State<GroupInfoPage> {
  static const _modes = {'open': '自由加入', 'approval': '需要审核', 'closed': '暂停加入'};
  static const _durations = {
    10: '10 分钟',
    60: '1 小时',
    360: '6 小时',
    1440: '1 天',
    10080: '7 天',
  };
  static const _roles = {'owner': '群主', 'admin': '管理员', 'member': '成员'};
  Map<String, dynamic> _info = {};
  List<Map<String, dynamic>> _members = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _query = '';
  String _filter = '全部';

  ApiClient get _api => widget.client ?? ApiClient.instance;
  bool get _owner => _info['role'] == 'owner';
  bool get _manager => _owner || _info['role'] == 'admin';
  String get _name => _info['name']?.toString() ?? widget.initialName;
  String get _mode => _info['join_mode']?.toString() ?? 'open';

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();

  Future<void> _load() async {
    final query = {'group_id': widget.groupId};
    final results = await Future.wait([
      _api.get('groups/info', query: query),
      _api.get('groups/members', query: query),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      for (final result in results) {
        if (!result.success || result.data is! Map) {
          _error = result.message;
          return;
        }
      }
      _error = null;
      _info = Map<String, dynamic>.from(results.first.data as Map);
      _members = _rows(results.last.data['list']);
    });
  }

  Future<void> _change(
    String route, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (_saving || !mounted) return;
    setState(() => _saving = true);
    try {
      final result = await _api.post(
        'groups/$route',
        data: {'group_id': widget.groupId, ...data},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
      if (result.success && (route == 'leave' || route == 'dismiss')) {
        Navigator.pop(context, true);
      } else if (result.success || result.code == 409 || result.code == 403) {
        await _load();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirm(String title, String message) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('确认'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _edit(String field, String title, String value) async {
    var draft = value;
    final next = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          maxLength: field == 'name' ? 80 : 2000,
          maxLines: field == 'name' ? 1 : 6,
          onChanged: (text) => draft = text,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, draft.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (next != null && next != value) await _change('update', {field: next});
  }

  String _nickname(Map<String, dynamic> member) {
    final nickname = member['nickname']?.toString().trim() ?? '';
    return nickname.isNotEmpty
        ? nickname
        : member['username']?.toString() ?? '用户';
  }

  Future<void> _memberAction(String action, Map<String, dynamic> member) async {
    final name = _nickname(member);
    final target = {'user_id': member['user_id']};
    switch (action) {
      case 'mute':
        final minutes = await showModalBottomSheet<int>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (sheet) => ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text('禁言 $name')),
              for (final duration in _durations.entries)
                ListTile(
                  title: Text(duration.value),
                  onTap: () => Navigator.pop(sheet, duration.key),
                ),
            ],
          ),
        );
        if (minutes != null) {
          await _change('mute-member', {...target, 'minutes': minutes});
        }
      case 'unmute':
        await _change('mute-member', {...target, 'minutes': 0});
      case 'role':
        final admin = member['role'] == 'admin';
        if (await _confirm(
          admin ? '取消管理员' : '设为管理员',
          '确认将“$name”设为${admin ? '普通成员' : '管理员'}？',
        )) {
          await _change('set-role', {
            ...target,
            'role': admin ? 'member' : 'admin',
          });
        }
      case 'transfer':
        if (await _confirm(
          '转让群主',
          '将群主转让给“$name”（UID ${member['user_id']}）后，你将成为普通成员，无法自行撤销。',
        )) {
          await _change('transfer', target);
        }
      case 'remove':
        if (await _confirm('移出群聊', '确认移出“$name”？对方仍可按当前入群方式重新加入。')) {
          await _change('remove-member', target);
        }
    }
  }

  bool _matches(Map<String, dynamic> member) {
    if (_filter == '管理团队' && member['role'] == 'member') return false;
    if (_filter == '禁言中' && member['muted_until'] == null) return false;
    return ['nickname', 'username', 'user_id'].any(
      (key) => (member[key] ?? '').toString().toLowerCase().contains(_query),
    );
  }

  Widget _memberTile(Map<String, dynamic> member) {
    final role = member['role'];
    final muted = member['muted_until'] != null;
    final canEdit = _manager && role != 'owner' && (_owner || role == 'member');
    return ListTile(
      leading: SafeNetworkImage(
        url: member['avatar']?.toString(),
        width: 42,
        height: 42,
        borderRadius: BorderRadius.circular(21),
        errorWidget: const CircleAvatar(child: Icon(Icons.person_outline)),
      ),
      title: Text(
        _nickname(member),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          '${_roles[role] ?? '成员'} · UID ${member['user_id']}',
          if (muted) '禁言至 ${member['muted_until']}',
        ].join('\n'),
      ),
      trailing: !canEdit
          ? null
          : PopupMenuButton<String>(
              tooltip: '管理${_nickname(member)}',
              onSelected: (action) => _memberAction(action, member),
              itemBuilder: (_) => [
                if (muted)
                  const PopupMenuItem(value: 'unmute', child: Text('解除禁言')),
                PopupMenuItem(
                  value: 'mute',
                  child: Text(muted ? '调整禁言时长' : '禁言'),
                ),
                if (_owner)
                  PopupMenuItem(
                    value: 'role',
                    child: Text(role == 'admin' ? '取消管理员' : '设为管理员'),
                  ),
                if (_owner)
                  const PopupMenuItem(value: 'transfer', child: Text('转让群主')),
                const PopupMenuItem(value: 'remove', child: Text('移出群聊')),
              ],
            ),
    );
  }

  Widget _settings() {
    final requests = _rows(_info['requests']);
    final announcement = _info['announcement']?.toString() ?? '';
    return Column(
      children: [
        ListTile(
          leading: CircleAvatar(
            child: Text(_name.isEmpty ? '群' : _name.characters.first),
          ),
          title: Text(
            _name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text('群号 ${_info['group_no']} · ${_members.length} 人'),
          trailing: IconButton(
            icon: const Icon(Icons.copy_outlined),
            tooltip: '复制群号',
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: '${_info['group_no']}'),
              );
              if (!mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('群号已复制')));
            },
          ),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.campaign_outlined),
          title: const Text('群公告'),
          subtitle: Text(announcement.isEmpty ? '暂无公告' : announcement),
          trailing: _manager ? const Icon(Icons.edit_outlined) : null,
          onTap: _manager
              ? () => _edit('announcement', '群公告', announcement)
              : null,
        ),
        if (_manager) ...[
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('修改群名称'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _edit('name', '群名称', _name),
          ),
          if (_info.containsKey('join_mode')) ...[
            ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('入群方式'),
              trailing: DropdownButton<String>(
                value: _mode,
                items: [
                  for (final mode in _modes.entries)
                    DropdownMenuItem(value: mode.key, child: Text(mode.value)),
                ],
                onChanged: (mode) {
                  if (mode != null && mode != _mode)
                    _change('update', {'join_mode': mode});
                },
              ),
            ),
            if (_mode == 'approval' || requests.isNotEmpty)
              ExpansionTile(
                leading: const Icon(Icons.fact_check_outlined),
                title: Text('入群申请 (${requests.length})'),
                subtitle: _mode == 'closed' ? const Text('恢复入群后可同意申请') : null,
                children: [
                  if (requests.isEmpty) const ListTile(title: Text('暂无待处理申请')),
                  for (final request in requests)
                    ListTile(
                      title: Text(_nickname(request)),
                      subtitle: Text(
                        'UID ${request['user_id']} · ${request['created_at']}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final approve in [false, true])
                            IconButton(
                              tooltip: approve ? '同意入群' : '拒绝申请',
                              icon: Icon(approve ? Icons.check : Icons.close),
                              onPressed: approve && _mode == 'closed'
                                  ? null
                                  : () => _change('review', {
                                      'user_id': request['user_id'],
                                      'decision': approve
                                          ? 'approve'
                                          : 'reject',
                                    }),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            SwitchListTile(
              secondary: const Icon(Icons.voice_over_off_outlined),
              title: const Text('全员禁言'),
              subtitle: const Text('开启后仅群主和管理员可发言'),
              value: _info['mute_all'] == true,
              onChanged: (enabled) => _change('update', {'mute_all': enabled}),
            ),
          ],
        ] else if (_info['mute_all'] == true)
          const ListTile(
            leading: Icon(Icons.voice_over_off_outlined),
            title: Text('全员禁言中'),
          ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索昵称、用户名或 UID',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final filter in ['全部', '管理团队', '禁言中'])
              ChoiceChip(
                label: Text(filter),
                selected: _filter == filter,
                onSelected: (_) => setState(() => _filter = filter),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _members.where(_matches).toList();
    final exit = _owner ? '解散群聊' : '退出群聊';
    return Scaffold(
      backgroundColor: AppColors.scaffoldBg(context),
      appBar: AppBar(title: const Text('群聊资料')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? ErrorView(message: _error!, onRetry: _load)
          : AbsorbPointer(
              absorbing: _saving,
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: visible.length + 2,
                  itemBuilder: (context, index) {
                    if (index == 0) return _settings();
                    if (index <= visible.length)
                      return _memberTile(visible[index - 1]);
                    return Column(
                      children: [
                        if (visible.isEmpty)
                          const ListTile(title: Text('没有匹配的成员')),
                        const Divider(),
                        ListTile(
                          leading: Icon(
                            _owner
                                ? Icons.delete_forever_outlined
                                : Icons.logout,
                            color: Colors.red,
                          ),
                          title: Text(
                            exit,
                            style: const TextStyle(color: Colors.red),
                          ),
                          onTap: () async {
                            if (await _confirm(
                              exit,
                              _owner
                                  ? '解散后所有成员将无法继续访问群聊和历史消息。'
                                  : '确认退出“$_name”？',
                            )) {
                              await _change(_owner ? 'dismiss' : 'leave');
                            }
                          },
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
    );
  }
}
