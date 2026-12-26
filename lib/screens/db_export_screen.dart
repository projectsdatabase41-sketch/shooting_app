import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../logic/friendly_error.dart';
import '../logic/save_file.dart';
import '../services/db_export_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// «Экспорт и удаление базы»: выгрузка пространств в Nexus Backup (.nexus.zip),
/// заглушка восстановления и опасное удаление — только после успешного
/// экспорта выбранного (решение пользователя: без бэкапа удалять нельзя).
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

  // Вкладка «Удаление»: отчёт обязательно предшествует кнопке удаления.
  ExportReport? _deleteReport;
  final _confirmController = TextEditingController();
  bool _deleted = false;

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

  Widget _reportCard(ExportReport report, {required bool green}) {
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
              child: _reportCard(_report!, green: true)),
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
      ],
    );
  }

  Widget _restoreTab() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'Выберите файл .nexus.zip — восстановление появится позже',
          textAlign: TextAlign.center,
        ),
      ),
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
