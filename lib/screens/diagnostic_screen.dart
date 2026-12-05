import 'package:flutter/material.dart';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../i18n/i18n.dart';
import '../services/diagnostic_mode.dart';

/// Экран диагностики: включается только в режиме разработчика.
class DiagnosticScreen extends StatefulWidget {
  const DiagnosticScreen({super.key});
  @override
  State<DiagnosticScreen> createState() => _DiagnosticScreenState();
}

class _DiagnosticScreenState extends State<DiagnosticScreen> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Диагностика'))),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SwitchListTile(
            value: DiagnosticMode.enabled,
            title: Text(tr('Записывать действия и ошибки')),
            subtitle: Text(tr(
                'Скриншоты 0.35× и журнал переходов. Только для разработчика.')),
            onChanged: (v) => setState(() => DiagnosticMode.setEnabled(v)),
          ),
          Row(children: [
            FilledButton.icon(
              icon: const Icon(Icons.camera_alt_outlined),
              label: Text(tr('Снимок')),
              onPressed: () async {
                await DiagnosticMode.record('manual snapshot');
                if (!mounted) return;
                setState(() {});
              },
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy_outlined),
              label: Text(tr('Скопировать JSON')),
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: DiagnosticMode.exportJson()));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Журнал скопирован'))));
              },
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.ios_share_outlined),
              label: Text(tr('Отправить')),
              onPressed: () async {
                try {
                  final dir = await getTemporaryDirectory();
                  final json = File('${dir.path}/nexus-diagnostics.json');
                  await json.writeAsString(DiagnosticMode.exportJson());
                  final files = <XFile>[XFile(json.path)];
                  for (final e in DiagnosticMode.entries) {
                    final p = e['screenshot'];
                    if (p is String && await File(p).exists()) {
                      files.add(XFile(p));
                    }
                  }
                  await SharePlus.instance.share(ShareParams(
                      text: 'Nexus diagnostics', files: files));
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('$e')));
                }
              },
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: tr('Очистить'),
              onPressed: () => setState(DiagnosticMode.clear),
              icon: const Icon(Icons.delete_outline),
            ),
          ]),
          const SizedBox(height: 8),
          for (final e in DiagnosticMode.entries.reversed)
            ListTile(
              dense: true,
              leading: Icon(
                  e['error'] == null ? Icons.touch_app : Icons.error_outline,
                  color: e['error'] == null ? cs.primary : cs.error),
              title: Text('${e['action']}',
                  style: const TextStyle(fontSize: 12)),
              subtitle: Text('${e['at']}'),
              trailing: e['screenshot'] == null
                  ? null
                  : const Icon(Icons.image_outlined, size: 16),
            ),
        ],
      ),
    );
  }
}
