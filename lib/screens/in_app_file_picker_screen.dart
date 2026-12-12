import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../i18n/i18n.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Выбор файла внутри приложения (отзыв 13: «прикрепить файл не должно
/// открывать проводник — сделай визуализацию внутри приложения и поиск по
/// названию или расширению»).
///
/// Показываем файлы в папках, которые видит само приложение: его документы,
/// загрузки и папка Nexus. Сверху — поиск по имени и расширению. Системный
/// проводник не открываем.
class InAppFilePickerScreen extends StatefulWidget {
  const InAppFilePickerScreen({super.key, this.maxDepth = 2});

  /// Насколько глубоко заходить в подпапки (чтобы не читать весь диск).
  final int maxDepth;

  @override
  State<InAppFilePickerScreen> createState() => _InAppFilePickerScreenState();
}

class _InAppFilePickerScreenState extends State<InAppFilePickerScreen> {
  final _query = TextEditingController();
  List<File> _all = const [];
  List<File> _shown = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _scan();
    _query.addListener(_filter);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final roots = <Directory>[];
    Future<void> add(Future<Directory?> Function() f) async {
      try {
        final d = await f();
        if (d != null && d.existsSync()) roots.add(d);
      } catch (_) {}
    }

    await add(() async => getApplicationDocumentsDirectory());
    await add(() async => getDownloadsDirectory());
    await add(() async => getApplicationSupportDirectory());
    // Стандартная папка «Загрузки» Android — если доступна без разрешений.
    for (final path in ['/storage/emulated/0/Download', '/storage/emulated/0/Download/Nexus']) {
      final d = Directory(path);
      if (d.existsSync()) roots.add(d);
    }

    final files = <File>[];
    for (final root in roots) {
      _walk(root, files, 0);
    }
    files.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    if (!mounted) return;
    setState(() {
      _all = files.take(400).toList();
      _loading = false;
      _filter();
    });
  }

  void _walk(Directory dir, List<File> out, int depth) {
    if (depth > widget.maxDepth || out.length > 600) return;
    try {
      for (final e in dir.listSync(followLinks: false)) {
        if (e is File) {
          out.add(e);
        } else if (e is Directory && !p.basename(e.path).startsWith('.')) {
          _walk(e, out, depth + 1);
        }
      }
    } catch (_) {
      // Нет доступа к папке — просто пропускаем.
    }
  }

  void _filter() {
    final q = _query.text.trim().toLowerCase();
    setState(() {
      _shown = q.isEmpty
          ? _all
          : [
              for (final f in _all)
                if (p.basename(f.path).toLowerCase().contains(q) ||
                    p.extension(f.path).toLowerCase().replaceFirst('.', '') == q)
                  f
            ];
    });
  }

  String _size(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} КБ';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Выбрать файл'), style: theme.textTheme.titleMedium),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: Column(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
                16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 8),
            child: TextField(
              controller: _query,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('Поиск по названию или расширению'),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _query.clear()),
              ),
            ),
          ),
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_shown.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _all.isEmpty
                        ? tr('В папках приложения файлов нет. Сначала сохраните файл из чата или загрузок.')
                        : tr('Ничего не найдено по запросу'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: _shown.length,
                itemBuilder: (_, i) {
                  final f = _shown[i];
                  final name = p.basename(f.path);
                  int size = 0;
                  try {
                    size = f.lengthSync();
                  } catch (_) {}
                  final ext = p.extension(name).replaceFirst('.', '').toUpperCase();
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: cs.surfaceContainerHighest,
                        child: Text(ext.isEmpty ? '?' : ext,
                            style: theme.textTheme.labelSmall),
                      ),
                      title: Text(name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(_size(size),
                          style: theme.textTheme.labelSmall),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).pop(f.path),
                    ),
                  );
                },
              ),
            ),
        ]),
      ),
    );
  }
}
