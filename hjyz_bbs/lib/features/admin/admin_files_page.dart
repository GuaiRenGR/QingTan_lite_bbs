import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/error_view.dart';
import '../../core/widgets/loading_view.dart';

class AdminFilesPage extends StatefulWidget {
  final ApiClient? client;

  const AdminFilesPage({super.key, this.client});

  @override
  State<AdminFilesPage> createState() => _AdminFilesPageState();
}

class _AdminFilesPageState extends State<AdminFilesPage> {
  final List<Map<String, dynamic>> _folders = [];
  final List<Map<String, dynamic>> _files = [];
  final Set<int> _selected = {};
  bool _selecting = false;
  int _processed = 0;
  int _total = 0;
  bool _stop = false;

  ApiClient get _api => widget.client ?? ApiClient.instance;

  void _toggle(int id) {
    setState(() {
      _selecting = true;
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  void _cancelSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  bool _loading = true;
  bool _mutating = false;
  String? _error;
  int _folderId = 0;
  String _folderName = '文件管理';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final result = await _api.get(
      'admin/files',
      query: {'folder_id': _folderId},
    );
    if (!mounted) return;

    if (!result.success || result.data is! Map<String, dynamic>) {
      setState(() {
        _loading = false;
        _error = result.message;
      });
      return;
    }

    final data = result.data as Map<String, dynamic>;
    setState(() {
      _folders
        ..clear()
        ..addAll(_mapList(data['folders']));
      _files
        ..clear()
        ..addAll(_mapList(data['files']));
      _selected.retainAll(_files.map((file) => _toInt(file['id'])));
      if (_files.isEmpty) _selecting = false;
      _loading = false;
    });
  }

  List<Map<String, dynamic>> _mapList(dynamic value) {
    if (value is! List) return [];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<void> _openFolder(Map<String, dynamic>? folder) async {
    setState(() {
      _folderId = folder == null ? 0 : _toInt(folder['id']);
      _folderName = folder == null
          ? '文件管理'
          : folder['name']?.toString() ?? '文件夹';
    });
    await _load();
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('创建文件夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 50,
          decoration: const InputDecoration(hintText: '文件夹名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;

    await _runMutation(
      () => _api.post('admin/files/folder/create', data: {'name': name}),
    );
  }

  Future<void> _moveFiles(List<int> ids) async {
    final currentFolderId = _folderId;
    final targetFolderId = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                '移动到',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('根目录'),
              trailing: currentFolderId == 0
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.of(context).pop(0),
            ),
            for (final folder in _folders)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(folder['name']?.toString() ?? '文件夹'),
                trailing: currentFolderId == _toInt(folder['id'])
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.of(context).pop(_toInt(folder['id'])),
              ),
          ],
        );
      },
    );
    if (targetFolderId == null || targetFolderId == currentFolderId) return;

    await _applyFiles(ids, folderId: targetFolderId);
  }

  Future<void> _deleteFiles(List<int> ids) async {
    final label = ids.length == 1
        ? '“${_files.firstWhere((file) => _toInt(file['id']) == ids.first)['name']}”'
        : '选中的 ${ids.length} 个附件';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除附件'),
        content: Text('确定永久删除$label吗？相关链接将失效，此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _applyFiles(ids);
  }

  Future<void> _applyFiles(List<int> ids, {int? folderId}) async {
    if (_mutating || !mounted || ids.isEmpty) return;
    setState(() {
      _mutating = true;
      _total = ids.length;
      _processed = 0;
      _stop = false;
    });
    final completed = <int>{};
    String? error;
    try {
      for (final id in ids) {
        if (_stop || !mounted) break;
        final result = await _api.post(
          folderId == null ? 'admin/files/delete' : 'admin/files/move',
          data: {'id': id, 'folder_id': ?folderId},
        );
        if (!mounted) return;
        if (result.success) {
          completed.add(id);
        } else {
          error ??= result.message;
        }
        setState(() => _processed++);
        if (const [-1, 401, 403].contains(result.code)) break;
      }
    } finally {
      if (mounted) {
        setState(() {
          _mutating = false;
          _total = 0;
          _selected.removeAll(completed);
          _selecting = _selected.isNotEmpty;
        });
      }
    }
    if (!mounted) return;
    final verb = folderId == null ? '删除' : '移动';
    final summary = '已$verb ${completed.length}/${ids.length} 个附件';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error != null
              ? '$summary，$error'
              : (_stop ? '已停止，$summary' : summary),
        ),
      ),
    );
    if (completed.isNotEmpty) await _load();
  }

  Future<void> _runMutation(Future<dynamic> Function() action) async {
    if (_mutating) return;
    setState(() => _mutating = true);

    try {
      final result = await action();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
      if (result.success) await _load();
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _openFile(Map<String, dynamic> file) async {
    final url = _api.resolveUrl(file['url']?.toString() ?? '');
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开附件')));
    }
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _formatSize(dynamic value) {
    final bytes = _toInt(value);
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }

  IconData _fileIcon(String type) {
    if (type.startsWith('audio/')) return Icons.audio_file_outlined;
    if (type.startsWith('video/')) return Icons.video_file_outlined;
    if (type.contains('pdf')) return Icons.picture_as_pdf_outlined;
    if (type.contains('zip') || type.contains('compressed')) {
      return Icons.folder_zip_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final busy = _loading || _mutating || _error != null;
    final all = _selected.length == _files.length;
    return PopScope(
      canPop: !_selecting && !_mutating,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_mutating) _cancelSelection();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _selecting
              ? IconButton(
                  onPressed: busy ? null : _cancelSelection,
                  tooltip: '取消多选',
                  icon: const Icon(Icons.close),
                )
              : _folderId > 0
              ? IconButton(
                  onPressed: busy ? null : () => _openFolder(null),
                  icon: const Icon(Icons.arrow_back_rounded),
                )
              : null,
          title: Text(_selecting ? '已选 ${_selected.length}' : _folderName),
          actions: [
            if (_selecting)
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        if (all) {
                          _selected.clear();
                        } else {
                          _selected.addAll(
                            _files.map((file) => _toInt(file['id'])),
                          );
                        }
                      }),
                child: Text(all ? '取消全选' : '全选'),
              )
            else ...[
              IconButton(
                onPressed: busy || _files.isEmpty
                    ? null
                    : () => setState(() => _selecting = true),
                tooltip: '多选',
                icon: const Icon(Icons.checklist),
              ),
              IconButton(
                onPressed: busy ? null : _createFolder,
                tooltip: '创建文件夹',
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
            ],
          ],
        ),
        bottomNavigationBar: _total > 0 || _selecting
            ? SafeArea(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (_total > 0) ...[
                      Text('处理中 $_processed / $_total'),
                      TextButton(
                        onPressed: _stop
                            ? null
                            : () => setState(() => _stop = true),
                        child: Text(_stop ? '停止中' : '停止'),
                      ),
                    ] else ...[
                      TextButton.icon(
                        onPressed: busy || _selected.isEmpty
                            ? null
                            : () => _moveFiles(_selected.toList()),
                        icon: const Icon(Icons.drive_file_move_outline),
                        label: const Text('批量移动'),
                      ),
                      TextButton.icon(
                        onPressed: busy || _selected.isEmpty
                            ? null
                            : () => _deleteFiles(_selected.toList()),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('批量删除'),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.red,
                        ),
                      ),
                    ],
                  ],
                ),
              )
            : null,
        body: AbsorbPointer(
          absorbing: _mutating,
          child: _loading
              ? const LoadingView()
              : _error != null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    children: [
                      if (!_selecting &&
                          _folderId == 0 &&
                          _folders.isNotEmpty) ...[
                        const _SectionTitle('文件夹'),
                        for (final folder in _folders)
                          _FolderTile(
                            folder: folder,
                            onTap: () => _openFolder(folder),
                          ),
                        const SizedBox(height: 12),
                      ],
                      const _SectionTitle('附件'),
                      if (_files.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 80),
                          child: Center(child: Text('暂无附件')),
                        )
                      else
                        for (final file in _files)
                          _FileTile(
                            file: file,
                            icon: _fileIcon(file['type']?.toString() ?? ''),
                            sizeText: _formatSize(file['size']),
                            onOpen: () => _openFile(file),
                            selected: _selecting
                                ? _selected.contains(_toInt(file['id']))
                                : null,
                            onToggle: () => _toggle(_toInt(file['id'])),
                            onMove: () => _moveFiles([_toInt(file['id'])]),
                            onDelete: () => _deleteFiles([_toInt(file['id'])]),
                          ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;

  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  final Map<String, dynamic> folder;
  final VoidCallback onTap;

  const _FolderTile({required this.folder, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      tileColor: AppColors.card(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: const Icon(Icons.folder_rounded, color: Color(0xFFFFB74D)),
      title: Text(folder['name']?.toString() ?? '文件夹'),
      subtitle: Text('${folder['file_count'] ?? 0} 个附件'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _FileTile extends StatelessWidget {
  final Map<String, dynamic> file;
  final IconData icon;
  final String sizeText;
  final VoidCallback onOpen;
  final VoidCallback onMove;
  final VoidCallback onDelete;
  final bool? selected;
  final VoidCallback onToggle;

  const _FileTile({
    required this.file,
    required this.icon,
    required this.sizeText,
    required this.onOpen,
    required this.onMove,
    required this.onDelete,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final uploader = file['uploader_name']?.toString() ?? '用户';
    final createdAt = file['created_at']?.toString() ?? '';

    return ListTile(
      tileColor: AppColors.card(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(icon, color: const Color(0xFFFB7299)),
      title: Text(
        file['name']?.toString() ?? '未命名附件',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '$sizeText · $uploader${createdAt.isEmpty ? '' : ' · $createdAt'}',
      ),
      selected: selected ?? false,
      onLongPress: onToggle,
      onTap: selected == null ? onOpen : onToggle,
      trailing: selected != null
          ? Checkbox(value: selected, onChanged: (_) => onToggle())
          : PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'move') onMove();
                if (value == 'delete') onDelete();
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'move',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.drive_file_move_outline),
                    title: Text('移动'),
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_outline, color: Colors.red),
                    title: Text('删除', style: TextStyle(color: Colors.red)),
                  ),
                ),
              ],
            ),
    );
  }
}
