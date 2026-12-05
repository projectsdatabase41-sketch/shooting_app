import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
