import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:provider/provider.dart';

import '../i18n/i18n.dart';
import '../services/diagnostic_mode.dart';
import '../services/result_metrics_service.dart';
import '../services/supabase_auth_service.dart';
import '../state/app_data_store.dart';

/// Экран диагностики: включается только в режиме разработчика.
class DiagnosticScreen extends StatefulWidget {
  const DiagnosticScreen({super.key});
  @override
  State<DiagnosticScreen> createState() => _DiagnosticScreenState();
}

class _DiagnosticScreenState extends State<DiagnosticScreen> {
  String _sqlMetrics = '';
  bool _sqlBusy = false;

  /// SQL-математика (VIEW/RPC личной базы): проверка, что агрегаты отвечают.
  /// Только чтение; локальный пересчёт при этом не меняется.
  Future<void> _loadSqlMetrics() async {
    if (_sqlBusy) return;
    setState(() {
      _sqlBusy = true;
      _sqlMetrics = tr('Считаю...');
    });
    try {
      final db = context.read<AppDataStore>().db;
      final svc = ResultMetricsService(SupabaseAuthService(db));
      if (!svc.available) {
        setState(() {
          _sqlBusy = false;
          _sqlMetrics = tr('Нужен вход в личную базу Supabase');
        });
        return;
      }
      final count = await svc.trainingAggregate('count');
      final avg = await svc.trainingAggregate('avg');
      final workouts = await svc.trainingAggregates();
      final finals = await svc.finalsSessionAggregates();
      if (!mounted) return;
      setState(() {
        _sqlBusy = false;
        _sqlMetrics = tr(
            'Тренировки: агрегатов {a}, выстрелов {c}, среднее {v}. Финалов: {f}',
            {
              'a': workouts.length,
              'c': count?.toStringAsFixed(0) ?? '—',
              'v': avg?.toStringAsFixed(2) ?? '—',
              'f': finals.length,
            });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sqlBusy = false;
        _sqlMetrics = '$e';
      });
    }
  }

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
                    ClipboardData(text: DiagnosticMode.exportText()));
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
                  final files = <XFile>[
                    XFile.fromData(
                        Uint8List.fromList(
                            utf8.encode(DiagnosticMode.exportText())),
                        mimeType: 'application/json',
                        name: 'nexus-diagnostics.json'),
                    for (var i = 0; i < DiagnosticMode.entries.length; i++)
                      if (DiagnosticMode.entries[i]['bytes'] is Uint8List)
                        XFile.fromData(
                            DiagnosticMode.entries[i]['bytes'] as Uint8List,
                            mimeType: 'image/png',
                            name: 'nexus-diag-$i.png'),
                  ];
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
          const Divider(),
          ListTile(
            dense: true,
            leading: Icon(
                _sqlBusy ? Icons.hourglass_top : Icons.functions,
                color: cs.primary),
            title: Text(tr('SQL-метрики из личной базы (VIEW/RPC)')),
            subtitle: Text(_sqlMetrics.isEmpty
                ? tr('Нажмите — запросить агрегаты из облака')
                : _sqlMetrics),
            trailing: const Icon(Icons.chevron_right),
            onTap: _sqlBusy ? null : _loadSqlMetrics,
          ),
          const Divider(),
          for (final e in DiagnosticMode.entries.reversed)
            ListTile(
              dense: true,
              leading: Icon(
                  e['error'] == null ? Icons.touch_app : Icons.error_outline,
                  color: e['error'] == null ? cs.primary : cs.error),
              title: Text('${e['action']}',
                  style: const TextStyle(fontSize: 12)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${e['at']}'),
                  if (e['bytes'] is Uint8List)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Image.memory(e['bytes'] as Uint8List,
                          height: 80, fit: BoxFit.contain),
                    ),
                ],
              ),
              trailing: e['bytes'] is Uint8List
                  ? const Icon(Icons.image_outlined, size: 16)
                  : null,
            ),
        ],
      ),
    );
  }
}
