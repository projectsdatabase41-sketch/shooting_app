import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/i18n.dart';
import '../logic/friendly_error.dart';
import '../logic/save_file.dart';
import '../services/chat_auth_service.dart';
import '../services/chat_drive_service.dart';
import '../services/db_export_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// «Экспорт и удаление базы»: выгрузка пространств в Nexus Backup (.nexus.zip),
/// восстановление выбранных пространств из бэкапа и опасное удаление — только
/// после успешного экспорта выбранного (решение пользователя: без бэкапа
/// удалять нельзя).
class DbExportScreen extends StatefulWidget {
  const DbExportScreen({super.key});

  @override
  State<DbExportScreen> createState() => _DbExportScreenState();
}

const _spaceNames = {
  'shooting': 'Стрельба',
  'health': 'Здоровье',
  'chat': 'Общение',
  'ai': 'ИИ',
  'knowledge': 'Знания',
  'common': 'Общие параметры',
};

class _DbExportScreenState extends State<DbExportScreen> {
  int _tab = 0; // 0 — экспорт, 1 — восстановление, 2 — удаление
  final _exportSelected = <String>{'common'};
  final _deleteSelected = <String>{'common'};

  bool _busy = false;
  String? _progress;
  String? _error;
  ExportReport? _report; // отчёт последнего экспорта (вкладка «Экспорт»)
  String? _driveFileId; // id файла на Google Диске после «Экспорт в Google Диск»

  // Вкладка «Удаление»: отчёт обязательно предшествует кнопке удаления.
  ExportReport? _deleteReport;
  final _confirmController = TextEditingController();
  bool _deleted = false;

  // Вкладка «Восстановление»: выбранный бэкап и его предпросмотр.
  Uint8List? _pickedBytes;
  BackupInfo? _backupInfo;
  final _restoreSelected = <String>{};
  String? _restored;

  late final DbExportService _service =
      DbExportService(context.read<AppDataStore>().db);

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  Future<ExportReport> _export(Set<String> ids,
      {void Function(String label)? onProgress}) async {
    final db = context.read<AppDataStore>().db;
    return _service.exportSpaces(db, ids, onProgress);
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
      _report = null;
      _driveFileId = null;
      _progress = null;
    });
    try {
      final report = await _export(_exportSelected,
          onProgress: (label) => setState(() => _progress = label));
      final saved = await saveBytes(report.bytes, report.fileName);
      if (!mounted) return;
      setState(() => _report = report);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saved
              ? tr('Файл сохранён: {n}', {'n': report.fileName})
              : tr('Экспорт готов, но файл не сохранён'))));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Экспорт выбранных пространств сразу на Google Диск (без сохранения
  /// файла на устройство). Загрузка идёт напрямую в googleapis.com через
  /// [ChatDriveService.uploadBytes]; нужен вход в чат (токен уже есть).
  Future<void> _exportToDrive() async {
    final db = context.read<AppDataStore>().db;
    setState(() {
      _busy = true;
      _error = null;
      _report = null;
      _driveFileId = null;
      _progress = null;
    });
    try {
      final report = await _export(_exportSelected,
          onProgress: (label) => setState(() => _progress = label));
      final drive = ChatDriveService(ChatAuthService(db));
      final fileId = await drive.uploadBytes(
        bytes: report.bytes,
        fileName: report.fileName,
        mime: 'application/zip',
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _driveFileId = fileId;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                tr('Не удалось загрузить на Диск: {e}', {'e': friendlyError(e)}))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportForDelete() async {
    setState(() {
      _busy = true;
      _error = null;
      _progress = null;
      _deleteReport = null;
      _deleted = false;
      _confirmController.clear();
    });
    try {
      final report = await _export(_deleteSelected,
          onProgress: (label) => setState(() => _progress = label));
      if (mounted) setState(() => _deleteReport = report);
    } catch (e) {
      // Ошибка экспорта = удаление запрещено: кнопка удаления не показывается.
      if (mounted) {
        setState(() =>
            _error = tr('Экспорт не завершён — удаление запрещено. {e}',
                {'e': friendlyError(e)}));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final db = context.read<AppDataStore>().db;
      await _service.deleteSpaces(db, _deleteSelected);
      if (!mounted) return;
      setState(() {
        _deleted = true;
        _deleteReport = null;
        _confirmController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Выбранные пространства удалены'))));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickBackup() async {
    setState(() {
      _busy = true;
      _error = null;
      _restored = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null) {
        throw Exception(tr('Файл не загружен в память'));
      }
      final info = await _service.readBackup(bytes, fileName: file.name);
      if (!mounted) return;
      setState(() {
        _pickedBytes = bytes;
        _backupInfo = info;
        _restoreSelected
          ..clear()
          ..addAll(info.spaces);
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final bytes = _pickedBytes;
    final info = _backupInfo;
    if (bytes == null || info == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _restored = null;
    });
    try {
      final db = context.read<AppDataStore>().db;
      await _service.restoreSpaces(db, bytes, _restoreSelected);
      if (!mounted) return;
      final rows = _restoreSelected.fold(
          0, (sum, s) => sum + (info.rowsBySpace[s] ?? 0));
      setState(() => _restored = tr(
          'Восстановлено: {n} пространств, {x} записей',
          {'n': _restoreSelected.length, 'x': rows}));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cancelPick() {
    setState(() {
      _pickedBytes = null;
      _backupInfo = null;
      _restoreSelected.clear();
      _restored = null;
      _error = null;
    });
  }

  Widget _spaceChecks(Set<String> selected, void Function(String, bool) toggle) {
    return Column(
      children: [
        for (final entry in _spaceNames.entries)
          CheckboxListTile(
            dense: true,
            value: selected.contains(entry.key),
            title: Text(tr(entry.value)),
            subtitle: Text(tr('{n} таблиц',
                {'n': spaceTables[entry.key]?.length ?? 0})),
            onChanged: (v) => toggle(entry.key, v ?? false),
          ),
      ],
    );
  }

  Widget _reportCard(ExportReport report,
      {required bool green, String? driveFileId}) {
    final theme = Theme.of(context);
    final sizeKb = (report.bytes.length / 1024).round();
    return Card(
      color: green
          ? Colors.green.withValues(alpha: 0.15)
          : theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Отчёт об экспорте'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(tr('Файл: {n}', {'n': report.fileName})),
            Text(tr('Размер: {n} КБ', {'n': sizeKb})),
            Text(tr('Записей: {n}', {'n': report.rows})),
            Text(tr('Пространств: {n}', {'n': report.spaces})),
            Text(tr('SHA-256: {n}', {'n': report.sha256})),
            Text(tr('Время: {n}', {'n': report.time.toLocal()})),
            if (driveFileId != null) ...[
              Text(tr('Загружено на Google Диск')),
              TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(
                    'https://drive.google.com/file/d/$driveFileId/view')),
                icon: const Icon(Icons.open_in_new),
                label: Text(tr('Открыть в Диске')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _progressLabel() {
    if (_progress == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(tr('Экспорт: {n}…', {'n': _progress}),
          style: Theme.of(context).textTheme.bodySmall),
    );
  }

  Widget _errorLabel() {
    if (_error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(_error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error)),
    );
  }

  Widget _exportTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
      children: [
        _spaceChecks(_exportSelected, (id, v) => setState(() {
              v ? _exportSelected.add(id) : _exportSelected.remove(id);
            })),
        _progressLabel(),
        _errorLabel(),
        if (_report != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child:
                  _reportCard(_report!, green: true, driveFileId: _driveFileId)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: FilledButton.icon(
            onPressed:
                (_busy || _exportSelected.isEmpty) ? null : _download,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download_outlined),
            label: Text(tr('Скачать выбранное (.nexus.zip)')),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: FilledButton.tonalIcon(
            onPressed:
                (_busy || _exportSelected.isEmpty) ? null : _exportToDrive,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_upload_outlined),
            label: Text(tr('Экспорт в Google Диск')),
          ),
        ),
      ],
    );
  }

  Widget _backupCard(BackupInfo info) {
    final theme = Theme.of(context);
    final sizeKb = ((_pickedBytes?.length ?? 0) / 1024).round();
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Предпросмотр бэкапа'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(tr('Файл: {n}', {'n': info.fileName})),
            Text(tr('Размер: {n} КБ', {'n': sizeKb})),
            Text(tr('Итого: {n} записей, {m} таблиц',
                {'n': info.rows, 'm': info.tables})),
          ],
        ),
      ),
    );
  }

  Widget _restoreTab() {
    final info = _backupInfo;
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: FilledButton.tonalIcon(
            onPressed: _busy ? null : _pickBackup,
            icon: _busy && info == null
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_file_outlined),
            label: Text(tr('Выберите файл .nexus.zip')),
          ),
        ),
        _errorLabel(),
        if (info != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: _backupCard(info),
          ),
          for (final space in info.spaces)
            CheckboxListTile(
              dense: true,
              value: _restoreSelected.contains(space),
              title: Text(tr(_spaceNames[space] ?? space)),
              subtitle: Text(tr('{n} записей',
                  {'n': info.rowsBySpace[space] ?? 0})),
              onChanged: (v) => setState(() {
                _restored = null;
                v == true
                    ? _restoreSelected.add(space)
                    : _restoreSelected.remove(space);
              }),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              tr('Политика: добавить к текущим. Существующие строки с тем '
                  'же id будут обновлены (merge-duplicates).'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (_restored != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(_restored!,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: FilledButton.icon(
              onPressed:
                  (_busy || _restoreSelected.isEmpty) ? null : _restore,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.restore_outlined),
              label: Text(tr('Восстановить выбранные пространства')),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: TextButton(
              onPressed: _busy ? null : _cancelPick,
              child: Text(tr('Отмена')),
            ),
          ),
        ],
      ],
    );
  }

  Widget _deleteTab() {
    final canDelete = _deleteReport != null &&
        _confirmController.text.trim() == 'УДАЛИТЬ';
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
      children: [
        _spaceChecks(_deleteSelected, (id, v) => setState(() {
              _deleteReport = null; // смена выбора сбрасывает разрешение
              _deleted = false;
              v ? _deleteSelected.add(id) : _deleteSelected.remove(id);
            })),
        _progressLabel(),
        _errorLabel(),
        if (_deleted)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('Выбранные пространства удалены.'),
          ),
        if (_deleteReport != null) ...[
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _reportCard(_deleteReport!, green: false)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(tr('Можно удалять выбранное'),
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              controller: _confirmController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('Для подтверждения введите «УДАЛИТЬ»'),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: (_busy || !canDelete) ? null : _delete,
              icon: const Icon(Icons.delete_forever_outlined),
              label:
                  Text(tr('Удалить выбранные пространства навсегда')),
            ),
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: FilledButton.icon(
              onPressed:
                  (_busy || _deleteSelected.isEmpty) ? null : _exportForDelete,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_alt_outlined),
              label: Text(
                  tr('Экспортировать выбранное и получить отчёт')),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Экспорт и удаление базы'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: Column(
          children: [
            Padding(
              padding:
                  EdgeInsets.fromLTRB(16, topInset + GlassHeader.height + 8, 16, 8),
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment(value: 0, label: Text(tr('Экспорт'))),
                  ButtonSegment(value: 1, label: Text(tr('Восстановление'))),
                  ButtonSegment(value: 2, label: Text(tr('Удаление'))),
                ],
                selected: {_tab},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _tab = v.first),
              ),
            ),
            Expanded(
              child: _tab == 0
                  ? _exportTab()
                  : _tab == 1
                      ? _restoreTab()
                      : _deleteTab(),
            ),
          ],
        ),
      ),
    );
  }
}
