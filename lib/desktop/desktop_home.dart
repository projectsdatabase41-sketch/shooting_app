import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/health_inbox_repository.dart';
import '../i18n/i18n.dart';
import '../state/app_data_store.dart';

/// «Главная» для настольной оболочки: приветствие, быстрые действия,
/// карточки пространств и последние тренировки. Данные — настоящие:
/// тренировки из AppDataStore, неразобранные записи из локальной базы.
class DesktopHome extends StatelessWidget {
  final void Function(String tabId) onOpenTab;
  final void Function(String spaceId) onOpenSpace;
  const DesktopHome({super.key, required this.onOpenTab, required this.onOpenSpace});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppDataStore>();
    final sessions = [...store.sessions]..sort((a, b) {
        final ta = a.startedAt ?? a.finishedAt;
        final tb = b.startedAt ?? b.finishedAt;
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });
    final last = sessions.isEmpty ? null : sessions.first;
    final lastDate = _date(last?.startedAt ?? last?.finishedAt);
    final inboxCount = _unprocessed(store);

    return Container(
      color: const Color(0xFF0F1115),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
        children: [
          // Приветствие.
          Row(children: [
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Привет',
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFE6E8EC))),
              ]),
            ),
            OutlinedButton.icon(
              onPressed: () => onOpenTab('exercises'),
              icon: const Icon(Icons.play_arrow, size: 18),
              label: Text(tr('Начать тренировку')),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: () => onOpenTab('nutrition'),
              icon: const Icon(Icons.restaurant_outlined, size: 18),
              label: Text(tr('Записать приём пищи')),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            lastDate == null
                ? tr('Тренировок пока нет')
                : tr('Тренировок: {n} · последняя {d}',
                    {'n': sessions.length, 'd': lastDate}),
            style: const TextStyle(fontSize: 12, color: Color(0xFF9AA0A6)),
          ),
          const SizedBox(height: 22),
          const _Caption('Пространства'),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, box) {
            final two = box.maxWidth >= 560;
            final cards = <Widget>[
              _SpaceCard(
                title: 'Стрельба',
                metric: '${sessions.length}',
                caption: tr('тренировок'),
                footer: lastDate == null
                    ? tr('пока нет тренировок')
                    : tr('последняя {d}', {'d': lastDate}),
                icon: Icons.gps_fixed,
                onTap: () => onOpenSpace('shooting'),
              ),
              _SpaceCard(
                title: 'Здоровье',
                metric: '$inboxCount',
                caption: tr('неразобранных записей'),
                footer: tr('нагрузка · питание · медкарта'),
                icon: Icons.favorite_outline,
                onTap: () => onOpenSpace('health'),
              ),
              _SpaceCard(
                title: 'Знания',
                metric: '—',
                caption: tr('справочники и материалы'),
                footer: tr('справочники · заметки · диск · PDF · 3D'),
                icon: Icons.menu_book_outlined,
                onTap: () => onOpenSpace('knowledge'),
              ),
              _SpaceCard(
                title: 'Общение',
                metric: '—',
                caption: tr('чаты и новости'),
                footer: tr('мессенджер · новости'),
                icon: Icons.chat_bubble_outline,
                onTap: () => onOpenSpace('communication'),
              ),
              _SpaceCard(
                title: 'Разработчик',
                metric: '—',
                caption: tr('подключения и диагностика'),
                footer: tr('сервисы · ИИ-модели · сеть'),
                icon: Icons.code,
                onTap: () => onOpenSpace('developer'),
              ),
            ];
            if (!two) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final c in cards) Padding(
                        padding: const EdgeInsets.only(bottom: 10), child: c),
                  ]);
            }
            final rows = <Widget>[];
            for (var i = 0; i < cards.length; i += 2) {
              rows.add(Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: cards[i]),
                  const SizedBox(width: 10),
                  Expanded(
                      child: i + 1 < cards.length
                          ? cards[i + 1]
                          : const SizedBox.shrink()),
                ]),
              ));
            }
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows);
          }),
          const SizedBox(height: 14),
          const _Caption('Последние тренировки'),
          const SizedBox(height: 8),
          if (sessions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Тренировок пока нет',
                  style: TextStyle(color: Color(0xFF9AA0A6), fontSize: 12)),
            )
          else
            for (final s in sessions.take(6))
              _SessionRow(
                title: store.exerciseFor(s)?.label ?? tr('без упражнения'),
                subtitle:
                    '${_date(s.startedAt ?? s.finishedAt)} · ${tr('выстрелов')}: ${s.countingShots.length}',
                onTap: () => onOpenTab('exercises'),
              ),
        ],
      ),
    );
  }

  /// Сколько записей инбокса ещё не разобрано (для карточки «Здоровье»).
  int _unprocessed(AppDataStore store) {
    try {
      final list = HealthInboxRepository(store.db).notes();
      return list.where((n) => n.isNew || n.failed).length;
    } catch (_) {
      return 0;
    }
  }

  static String? _date(DateTime? t) {
    if (t == null) return null;
    final d = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year}';
  }
}

class _Caption extends StatelessWidget {
  final String text;
  const _Caption(this.text);
  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
            fontSize: 11,
            letterSpacing: 1,
            fontWeight: FontWeight.w700,
            color: Color(0xFF6B7280)),
      );
}

class _SpaceCard extends StatelessWidget {
  final String title;
  final String metric;
  final String caption;
  final String footer;
  final IconData icon;
  final VoidCallback onTap;
  const _SpaceCard({required this.title, required this.metric,
      required this.caption, required this.footer, required this.icon,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF171A21),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF2A2F3A)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 17, color: const Color(0xFF4F8CFF)),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFE6E8EC)))),
              const Icon(Icons.chevron_right,
                  size: 18, color: Color(0xFF6B7280)),
            ]),
            const SizedBox(height: 12),
            Text(metric,
                style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFE6E8EC))),
            Text(caption,
                style: const TextStyle(fontSize: 11, color: Color(0xFF9AA0A6))),
            const SizedBox(height: 10),
            Text(footer,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
          ]),
        ),
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _SessionRow({required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: const Color(0xFF171A21),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              const Icon(Icons.gps_fixed, size: 16, color: Color(0xFF4F8CFF)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Color(0xFFE6E8EC))),
                  Text(subtitle,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
                ]),
              ),
              const Icon(Icons.chevron_right, size: 18, color: Color(0xFF6B7280)),
            ]),
          ),
        ),
      ),
    );
  }
}
