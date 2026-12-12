import 'package:flutter/material.dart';

import '../finals/finals_repository.dart';
import '../i18n/i18n.dart';
import '../theme/app_theme.dart';

/// Статистика финалов в экране «Статистика» (отзыв 13: «сюда можно добавить
/// статистику финалов»).
///
/// Считаем по локальным записям финалов: сколько их, сколько публичных, лучшая
/// и средняя сумма, последние результаты. Ничего не выдумываем: если финалов
/// нет — карточка не показывается.
class FinalsStatsCard extends StatelessWidget {
  const FinalsStatsCard({super.key, required this.db});

  final dynamic db;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rows = FinalsRepository(db).list();
    if (rows.isEmpty) return const SizedBox.shrink();
    final public = rows.where((r) => r.data['public'] == true).toList();
    final totals = [for (final r in rows) r.userTotal]..sort();
    final best = totals.isEmpty ? 0.0 : totals.last;
    final avg = totals.isEmpty
        ? 0.0
        : totals.reduce((a, b) => a + b) / totals.length;
    final recent = [...rows]..sort((a, b) => b.finishedAt.compareTo(a.finishedAt));
    String d(DateTime t) =>
        '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Финалы'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            tr('Финалов: {n} · публичных: {p} · лучшая сумма: {b} · средняя: {a}', {
              'n': rows.length,
              'p': public.length,
              'b': best.toStringAsFixed(1),
              'a': avg.toStringAsFixed(1),
            }),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final r in recent.take(5))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(children: [
                SizedBox(
                  width: 44,
                  child: Text(d(r.finishedAt),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ),
                Text(r.userPlace == null ? '—' : tr('{n} место', {'n': r.userPlace}),
                    style: theme.textTheme.bodySmall),
                const Spacer(),
                Text(r.userTotal.toStringAsFixed(1),
                    style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.accentFor(cs))),
                if (r.data['public'] == true) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.public, size: 14, color: cs.onSurfaceVariant),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}
