import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../app/router.dart';
import '../data/db_helper.dart';
import '../data/repositories/settings_repository.dart';
import '../models/book.dart';
import '../services/archive_service.dart';
import '../services/backup_service.dart';
import '../services/import_service.dart';
import '../services/json_backup_service.dart';

/// 设置页：词库管理、导入、备份/恢复、通知设置。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  List<Book> _books = [];
  bool _loading = true;
  String? _error;
  bool _busy = false;
  String _busyLabel = '处理中';
  bool _learningOn = true;
  bool _reviewOn = true;
  String _learningTime = '20:00';
  String _reviewTime = '20:30';

  @override
  void initState() {
    super.initState();
    _refresh();
    _loadSettings();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query('books', orderBy: 'id ASC');
      setState(() => _books = rows.map(Book.fromMap).toList());
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadSettings() async {
    final repo = Provider.of<SettingsRepository>(context, listen: false);
    final lOn = await repo.get('learning_reminder_on');
    final rOn = await repo.get('review_reminder_on');
    final lTime = await repo.get('learning_reminder_time');
    final rTime = await repo.get('review_reminder_time');
    if (!mounted) return;
    setState(() {
      _learningOn = (lOn ?? '1') != '0';
      _reviewOn = (rOn ?? '1') != '0';
      _learningTime = lTime ?? '20:00';
      _reviewTime = rTime ?? '20:30';
    });
  }

  Future<void> _pickAndImport() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _busyLabel = '正在读取文件';
    });
    var addedTotal = 0;
    var dupTotal = 0;
    var formatTotal = 0;
    var fileOk = 0;
    final problems = <String>[];
    try {
      final importer = Provider.of<ImportService>(context, listen: false);
      for (var i = 0; i < files.length; i++) {
        final file = files[i];
        if (!mounted) return;
        setState(() => _busyLabel = '正在导入 ${i + 1}/${files.length}：${file.name}');
        try {
          final bytes = await _readPickedFile(file);
          final text = utf8.decode(bytes);
          final report = await importer.importJson(text);
          addedTotal += report.addedWords;
          dupTotal += report.duplicateSkipped;
          formatTotal += report.formatErrors;
          if (report.addedWords > 0) {
            fileOk++;
          } else {
            final first = report.errors.isEmpty ? '' : '（${report.errors.first}）';
            problems.add('${file.name} 未新增词条$first');
          }
        } catch (e) {
          problems.add('${file.name} 解析失败：$e');
        }
      }
      if (!mounted) return;
      final detail = problems.isEmpty ? '' : '\n问题：${problems.join('；')}';
      if (files.length > 1) {
        _toast(
            '共 ${files.length} 个文件，成功 $fileOk 个：新增 $addedTotal，重复跳过 $dupTotal，格式错误 $formatTotal$detail',
            error: addedTotal == 0);
      } else if (addedTotal == 0 && formatTotal > 0) {
        _toast('没有可用词条：$formatTotal 条格式错误$detail', error: true);
      } else if (addedTotal == 0 && dupTotal > 0) {
        _toast('没有新增词条：$dupTotal 条全部为重复词');
      } else if (addedTotal == 0) {
        _toast('未导入任何词条，请检查文件是否为词库 JSON$detail', error: true);
      } else {
        _toast('导入完成：新增 $addedTotal，重复跳过 $dupTotal，格式错误 $formatTotal$detail');
      }
      await _refresh();
      if (mounted) refreshAllState(context);
    } catch (e) {
      _toast('导入失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }

  Future<Uint8List> _readPickedFile(PlatformFile file) async {
    return file.readAsBytes();
  }

  Future<String> _persistPickedFile(PlatformFile file, String name) async {
    final path = file.path;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      return path;
    }
    final bytes = await _readPickedFile(file);
    final dir = await getTemporaryDirectory();
    final target = '${dir.path}/$name';
    await File(target).writeAsBytes(bytes);
    return target;
  }

  Future<void> _exportJsonBackup() async {
    setState(() {
      _busy = true;
      _busyLabel = '正在导出备份';
    });
    try {
      final svc = Provider.of<JsonBackupService>(context, listen: false);
      final dir = await getApplicationDocumentsDirectory();
      final path = '${dir.path}/a4_words_export_${DateTime.now().millisecondsSinceEpoch}.json';
      final json = const JsonEncoder.withIndent('  ').convert(await svc.exportJson());
      await File(path).writeAsBytes(utf8.encode(json));
      _toast('JSON 备份已导出到：$path');
    } catch (e) {
      _toast('导出失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }

  Future<void> _restoreJsonBackup() async {
    if (_busy) return;
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final file = files.first;
    final mode = await _chooseMode();
    if (mode == null) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _busyLabel = '正在恢复数据';
    });
    try {
      final svc = Provider.of<JsonBackupService>(context, listen: false);
      final text = utf8.decode(await _readPickedFile(file));
      final report = await svc.restore(jsonText: text, mode: mode);
      _toast('JSON 恢复完成：$report');
      await _refresh();
    } catch (e) {
      _toast('JSON 恢复失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }

  Future<String?> _chooseMode() async {
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择恢复方式'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'merge'),
            child: const Text('合并（保留本地，跳过冲突）'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'replace'),
            child: const Text('替换（清空所有本地数据）'),
          ),
        ],
      ),
    );
  }

  Future<void> _dbBackup() async {
    setState(() {
      _busy = true;
      _busyLabel = '正在生成快照';
    });
    try {
      final svc = Provider.of<BackupService>(context, listen: false);
      final dir = await getApplicationDocumentsDirectory();
      final result = await svc.backup(targetDirectory: dir.path);
      _toast('数据库备份完成：${result.dbPath}');
    } catch (e) {
      _toast('数据库备份失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }

  Future<void> _dbRestore() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final file = files.first;
    final confirmed = await _confirm('恢复数据库', '将用所选数据库文件替换当前全部数据，并自动备份当前数据库。确定继续？');
    if (!confirmed) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _busyLabel = '正在恢复数据库';
    });
    try {
      final svc = Provider.of<BackupService>(context, listen: false);
      await svc.restore(backupFilePath: await _persistPickedFile(file, 'restore.db'));
      _toast('数据库恢复成功');
      await _refresh();
    } catch (e) {
      _toast('数据库恢复失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }

  Future<bool> _confirm(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确定')),
        ],
      ),
    );
    return ok ?? false;
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!),
                      ),
                    ),
                  Text('词库管理', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (_books.isEmpty)
                    const Card(child: Padding(padding: EdgeInsets.all(16),
                        child: Text('暂无词库，请导入 JSON 词库文件。')))
                  else
                    for (final b in _books)
                      Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: b.archived
                                ? theme.colorScheme.surfaceContainerHighest
                                : theme.colorScheme.primaryContainer,
                            child: Icon(Icons.menu_book_outlined,
                                color: b.archived
                                    ? theme.colorScheme.outline
                                    : theme.colorScheme.primary),
                          ),
                          title: Text(b.name),
                          subtitle: Text(b.archived ? '已归档' : '学习中'),
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) => _bookAction(v, b),
                            itemBuilder: (_) => [
                              if (!b.archived)
                                const PopupMenuItem(value: 'archive', child: Text('归档'))
                              else ...[
                                const PopupMenuItem(value: 'unarchive', child: Text('取消归档')),
                                const PopupMenuItem(value: 'delete', child: Text('彻底删除')),
                              ],
                            ],
                          ),
                        ),
                      ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickAndImport,
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.upload_file),
                    label: Text(_busy ? '$_busyLabel…' : '导入 JSON 词库'),
                  ),
                  if (_busy)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  const SizedBox(height: 24),
                  Text('备份与恢复', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.data_object),
                          title: const Text('导出 JSON 备份'),
                          subtitle: const Text('包含词库与学习进度'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy ? null : _exportJsonBackup,
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.data_object),
                          title: const Text('从 JSON 恢复'),
                          subtitle: const Text('合并或替换'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy ? null : _restoreJsonBackup,
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.storage),
                          title: const Text('数据库快照备份'),
                          subtitle: const Text('VACUUM INTO 一致性快照'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy ? null : _dbBackup,
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.restore),
                          title: const Text('恢复数据库文件'),
                          subtitle: const Text('自动备份 + 原子切换'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy ? null : _dbRestore,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('提醒设置', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          value: _learningOn,
                          onChanged: (v) => setState(() => _learningOn = v),
                          title: const Text('学习提醒'),
                          subtitle: Text('每日 $_learningTime'),
                        ),
                        SwitchListTile(
                          value: _reviewOn,
                          onChanged: (v) => setState(() => _reviewOn = v),
                          title: const Text('复习提醒'),
                          subtitle: Text('每日 $_reviewTime'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : _saveReminders,
                    child: const Text('保存提醒设置'),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Future<void> _bookAction(String action, Book book) async {
    final svc = Provider.of<ArchiveService>(context, listen: false);
    switch (action) {
      case 'archive':
        final ok = await _confirm('归档词库', '归档后该词库不参与学习与复习，可随时取消归档。');
        if (!ok) break;
        await svc.archive(book.id!);
        _toast('已归档');
        break;
      case 'unarchive':
        await svc.unarchive(book.id!);
        _toast('已取消归档');
        break;
      case 'delete':
        final ok = await _confirm('彻底删除', '该操作会先自动备份数据库，然后永久删除词库全部数据，且不可恢复。确认？');
        if (!ok) break;
        if (!mounted) break;
        try {
          final backupSvc = Provider.of<BackupService>(context, listen: false);
          final dir = await getApplicationDocumentsDirectory();
          await backupSvc.backup(targetDirectory: dir.path);
          await svc.deleteBook(book.id!);
          _toast('已彻底删除');
        } catch (e) {
          _toast('删除失败：$e', error: true);
        }
        break;
    }
    await _refresh();
  }

  Future<void> _saveReminders() async {
    setState(() {
      _busy = true;
      _busyLabel = '正在保存设置';
    });
    try {
      final repo = Provider.of<SettingsRepository>(context, listen: false);
      await repo.put('learning_reminder_on', _learningOn ? '1' : '0');
      await repo.put('review_reminder_on', _reviewOn ? '1' : '0');
      await repo.put('learning_reminder_time', _learningTime);
      await repo.put('review_reminder_time', _reviewTime);
      _toast('提醒设置已保存');
    } catch (e) {
      _toast('保存失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '处理中';
        });
      }
    }
  }
}