import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../services/local_db_service.dart';
import '../services/result_metrics_service.dart';
import '../services/supabase_auth_service.dart';

/// Карточка «SQL-метрики (облако)» для экрана статистики.
///
/// SQL-математика (VIEW/RPC личной базы) — только чтение и только по нажатию:
/// без сети/входа карточка ничего не запрашивает и не мешает локальной
/// статистике (локальная SQLite остаётся источником истины).
class SqlMetricsCard extends StatefulWidget {
  const SqlMetricsCard({super.key, required this.db});

  final LocalDbService db;

  @override
  State<SqlMetricsCard> createState() => _SqlMetricsCardState();
}

class _SqlMetricsCardState extends State<SqlMetricsCard> {
  bool _busy = false;
  String? _text;

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _text = tr('Считаю...');
    });
    try {
      final svc = ResultMetricsService(SupabaseAuthService(widget.db));
      if (!svc.available) {
        setState(() {
          _busy = false;
          _text = tr('Нужен вход в личную базу Supabase');
        });
        return;
      }
      final count = await svc.trainingAggregate('count');
      final avg = await svc.trainingAggregate('avg');
      final workouts = await svc.trainingAggregates();
      final finals = await svc.finalsSessionAggregates();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _text = tr(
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
        _busy = false;
        _text = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        dense: true,
        leading: Icon(_busy ? Icons.hourglass_top : Icons.functions,
            color: cs.primary),
        title: Text(tr('SQL-метрики (облако)')),
        subtitle: Text(_text ??
            // Отзыв 30: объяснить, что это и зачем.
            tr('Готовые SQL-вычисления личной базы (VIEW/RPC): сколько выстрелов, среднее, агрегаты по тренировкам и финалам. Локальная статистика считается на устройстве; эта карточка — облачная проверка тех же агрегатов. Нажмите, чтобы запросить.')),
        trailing: IconButton(
          tooltip: tr('Запросить SQL-метрики'),
          onPressed: _busy ? null : _load,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh),
        ),
      ),
    );
  }
}
