import '../../models/target_color_scheme.dart';
import '../../logic/scoring.dart';
import '../../painters/target_painter.dart';
import '../../models/target_face.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../i18n/i18n.dart';
import '../../services/screen_buttons.dart';
import '../../services/ai_service.dart';
import '../../services/ai_settings.dart';
import '../../state/app_data_store.dart';
import 'mini_app_models.dart';
import 'mini_apps_repository.dart';

class MiniAppsScreen extends StatefulWidget {
  const MiniAppsScreen({super.key});

  @override
  State<MiniAppsScreen> createState() => _MiniAppsScreenState();
}

class _MiniAppsScreenState extends State<MiniAppsScreen> {
  late MiniAppsRepository _repo;
  List<MiniApp> _apps = const [];

  @override
  void initState() {
    super.initState();
    _repo = MiniAppsRepository(context.read<AppDataStore>().db);
    _apps = _repo.list();
  }

  Future<void> _edit([MiniApp? app]) async {
    final res = await Navigator.of(context).push<MiniApp>(MaterialPageRoute(
      builder: (_) => MiniAppEditorScreen(app: app),
    ));
    if (res == null) return;
    _repo.save(res);
    setState(() => _apps = _repo.list());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Мини-приложения')),
        actions: [
          IconButton(
            tooltip: tr('Создать'),
            icon: const Icon(Icons.add),
            onPressed: () => _edit(),
          ),
        ],
      ),
      body: _apps.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr('Соберите своё мини-приложение из блоков: текст, таймер, чек-лист, кнопки.'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _apps.length,
              itemBuilder: (context, i) {
                final app = _apps[i];
                return Card(
                  child: ListTile(
                    title: Text(app.name),
                    subtitle: Text(tr('Блоков: {n}', {'n': app.blocks.length})),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => MiniAppRunScreen(app: app),
                    )),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'edit') {
                          _edit(app);
                        } else if (v == 'delete') {
                          _repo.delete(app.id);
                          setState(() => _apps = _repo.list());
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                            value: 'edit', child: Text(tr('Редактировать'))),
                        PopupMenuItem(
                            value: 'delete', child: Text(tr('Удалить'))),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class MiniAppEditorScreen extends StatefulWidget {
  final MiniApp? app;
  const MiniAppEditorScreen({super.key, this.app});

  @override
  State<MiniAppEditorScreen> createState() => _MiniAppEditorScreenState();
}

class _MiniAppEditorScreenState extends State<MiniAppEditorScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.app?.name ?? '');
  late List<MiniBlock> _blocks = [...?widget.app?.blocks];
  bool _aiBusy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _addBlock() async {
    final type = await showModalBottomSheet<MiniBlockType>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final t in MiniBlockType.values)
            if (t != MiniBlockType.divider)
              ListTile(
                title: Text(_typeName(t)),
                onTap: () => Navigator.pop(ctx, t),
              ),
        ]),
      ),
    );
    if (type == null) return;
    MiniBlock block;
    switch (type) {
      case MiniBlockType.timer:
        block = const MiniBlock(type: MiniBlockType.timer, seconds: 60);
      case MiniBlockType.checklist:
        block = const MiniBlock(type: MiniBlockType.checklist, items: ['']);
      case MiniBlockType.button:
        block = const MiniBlock(type: MiniBlockType.button, text: '');
      case MiniBlockType.target:
        block = const MiniBlock(type: MiniBlockType.target);
      case _:
        block = MiniBlock(type: type, text: '');
    }
    _blocks.add(block);
    setState(() {});
    _editBlock(_blocks.length - 1);
  }

  Future<void> _editBlock(int i) async {
    final b = _blocks[i];
    final text = TextEditingController(text: b.text);
    final seconds = TextEditingController(text: '${b.seconds}');
    final items = TextEditingController(text: b.items.join('\n'));
    final tab = TextEditingController(text: b.tabId);
    final width = TextEditingController(text: '${b.widthPercent}');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_typeName(b.type)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (b.type == MiniBlockType.text || b.type == MiniBlockType.heading)
              TextField(controller: text, decoration: const InputDecoration(labelText: 'Текст')),
            if (b.type == MiniBlockType.button) ...[
              TextField(controller: text, decoration: const InputDecoration(labelText: 'Подпись кнопки')),
              TextField(controller: tab, decoration: const InputDecoration(labelText: 'Раздел (id вкладки, необязательно)')),
            ],
            if (b.type == MiniBlockType.timer)
              TextField(controller: seconds, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Секунд')),
            if (b.type == MiniBlockType.checklist)
              TextField(controller: items, maxLines: 5, decoration: const InputDecoration(labelText: 'Пункты, каждый с новой строки')),
            TextField(
              controller: width,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Ширина, % (0 — вся ширина)'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Готово'))),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        _blocks[i] = b.copyWith(
          text: text.text,
          seconds: int.tryParse(seconds.text) ?? b.seconds,
          items: b.type == MiniBlockType.checklist
              ? [for (final l in items.text.split('\n')) if (l.trim().isNotEmpty) l.trim()]
              : b.items,
          tabId: tab.text.trim(),
          widthPercent: (int.tryParse(width.text) ?? 0).clamp(0, 100),
        );
      });
    }
    text.dispose();
    seconds.dispose();
    items.dispose();
    tab.dispose();
    width.dispose();
  }

  String _typeName(MiniBlockType t) => switch (t) {
        MiniBlockType.text => tr('Текст'),
        MiniBlockType.heading => tr('Заголовок'),
        MiniBlockType.timer => tr('Таймер'),
        MiniBlockType.checklist => tr('Чек-лист'),
        MiniBlockType.button => tr('Кнопка'),
        MiniBlockType.divider => tr('Разделитель'),
        MiniBlockType.target => tr('Мишень-тренажёр'),
      };

  Future<void> _buildWithAi() async {
    final ctl = TextEditingController();
    final idea = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Собрать с ИИ')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLines: 4,
          decoration: InputDecoration(
              hintText: tr('Опишите мини-приложение: цель, блоки, действия')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(tr('Собрать'))),
        ],
      ),
    );
    ctl.dispose();
    if (idea == null || idea.isEmpty) return;
    setState(() => _aiBusy = true);
    final db = context.read<AppDataStore>().db;
    try {
      final reply = await AiService(AiSettings(db)).ask(
        systemPrompt:
            'You build mini-apps for Nexus. Return ONLY valid JSON: {"name":"...","blocks":[{"type":"heading|text|timer|checklist|button|divider|target","text":"...","seconds":60,"items":["..."],"tabId":""}]}. No markdown, no explanations.',
        contextBlock: 'User idea: $idea',
        history: const [],
        task: 'miniapp',
      );
      final raw = reply.text.replaceAll('```json', '').replaceAll('```', '').trim();
      final start = raw.indexOf('{');
      final end = raw.lastIndexOf('}');
      if (start < 0 || end <= start) throw const FormatException('no json');
      final decoded = jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;
      final blocks = [
        for (final b in (decoded['blocks'] as List? ?? const []))
          MiniBlock.fromJson((b as Map).cast<String, dynamic>())
      ];
      if (blocks.isEmpty) throw const FormatException('no blocks');
      setState(() {
        if (_name.text.trim().isEmpty) {
          _name.text = '${decoded['name'] ?? 'Мини-приложение'}';
        }
        _blocks = blocks;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('ИИ не собрал: {e}', {'e': '$e'}))));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  void _save() {
    if (_name.text.trim().isEmpty) return;
    final app = MiniApp(
      id: widget.app?.id ?? 'mini-${DateTime.now().microsecondsSinceEpoch}',
      name: _name.text.trim(),
      blocks: _blocks,
    );
    Navigator.pop(context, app);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Конструктор')),
        actions: [
          IconButton(
              tooltip: tr('Собрать с ИИ'),
              icon: _aiBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_outlined),
              onPressed: _aiBusy ? null : _buildWithAi),
          IconButton(
              tooltip: tr('Сохранить'),
              icon: const Icon(Icons.check),
              onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: tr('Название')),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < _blocks.length; i++)
            Card(
              child: ListTile(
                title: Text(_typeName(_blocks[i].type)),
                subtitle: Text(
                  _blocks[i].type == MiniBlockType.timer
                      ? '${_blocks[i].seconds} c'
                      : _blocks[i].type == MiniBlockType.checklist
                          ? _blocks[i].items.join(', ')
                          : _blocks[i].text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _editBlock(i),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: i == 0
                        ? null
                        : () => setState(() {
                              final b = _blocks.removeAt(i);
                              _blocks.insert(i - 1, b);
                            }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: i == _blocks.length - 1
                        ? null
                        : () => setState(() {
                              final b = _blocks.removeAt(i);
                              _blocks.insert(i + 1, b);
                            }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _blocks.removeAt(i)),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(tr('Добавить блок')),
            onPressed: _addBlock,
          ),
        ],
      ),
    );
  }
}

class MiniAppRunScreen extends StatefulWidget {
  final MiniApp app;
  const MiniAppRunScreen({super.key, required this.app});

  @override
  State<MiniAppRunScreen> createState() => _MiniAppRunScreenState();
}

class _MiniAppRunScreenState extends State<MiniAppRunScreen> {
  final Map<int, int> _left = {};
  final Map<String, bool> _checked = {};
  final Map<int, Timer> _timers = {};

  @override
  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    super.dispose();
  }

  void _toggleTimer(int i, int seconds) {
    if (_timers[i] != null) {
      _timers[i]!.cancel();
      _timers.remove(i);
      setState(() {});
      return;
    }
    _left[i] = seconds;
    _timers[i] = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() {
        final v = (_left[i] ?? 1) - 1;
        _left[i] = v;
        if (v <= 0) {
          t.cancel();
          _timers.remove(i);
        }
      });
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.app.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (var i = 0; i < widget.app.blocks.length; i++)
            if (widget.app.blocks[i].widthPercent > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: widget.app.blocks[i].widthPercent / 100,
                  child: _block(theme, i, widget.app.blocks[i]),
                ),
              )
            else
              _block(theme, i, widget.app.blocks[i]),
        ],
      ),
    );
  }

  Widget _block(ThemeData theme, int i, MiniBlock b) {
    switch (b.type) {
      case MiniBlockType.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Text(b.text,
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
        );
      case MiniBlockType.text:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(b.text, style: theme.textTheme.bodyLarge),
        );
      case MiniBlockType.divider:
        return const Divider();
      case MiniBlockType.timer:
        final left = _left[i] ?? b.seconds;
        return Card(
          child: ListTile(
            title: Text('${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
                style: theme.textTheme.headlineSmall),
            subtitle: Text(tr('Таймер')),
            trailing: IconButton(
              icon: Icon(_timers[i] == null
                  ? Icons.play_arrow
                  : Icons.pause),
              onPressed: () => _toggleTimer(i, b.seconds),
            ),
          ),
        );
      case MiniBlockType.checklist:
        return Card(
          child: Column(children: [
            for (var k = 0; k < b.items.length; k++)
              CheckboxListTile(
                value: _checked['$i-$k'] == true,
                title: Text(b.items[k]),
                onChanged: (v) => setState(() => _checked['$i-$k'] = v ?? false),
              ),
          ]),
        );
      case MiniBlockType.target:
        return _MiniTargetPractice(key: ValueKey('t$i'));
      case MiniBlockType.button:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilledButton(
            onPressed: b.tabId.isEmpty
                ? null
                : () {
                    ScreenButtons.openTab?.call(b.tabId);
                    Navigator.of(context).maybePop();
                  },
            child: Text(b.text.isEmpty ? tr('Открыть') : b.text),
          ),
        );
    }
  }
}

class _MiniTargetPractice extends StatefulWidget {
  const _MiniTargetPractice({super.key});
  @override
  State<_MiniTargetPractice> createState() => _MiniTargetPracticeState();
}

class _MiniTargetPracticeState extends State<_MiniTargetPractice> {
  final List<Offset> _marks = [];
  final List<double> _scores = [];

  @override
  Widget build(BuildContext context) {
    final face = TargetFace.byCode('rifle_10m');
    final colors = TargetColorScheme.defaultScheme;
    final sum = _scores.fold<double>(0, (a, b) => a + b);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AspectRatio(
        aspectRatio: 1,
        child: LayoutBuilder(builder: (ctx, box) {
          final r = box.maxWidth / 2;
          return GestureDetector(
            onTapDown: (d) {
              final dx = (d.localPosition.dx - r) / r * face.faceRadiusMm;
              final dy = -(d.localPosition.dy - r) / r * face.faceRadiusMm;
              setState(() {
                _marks.add(Offset(dx, dy));
                _scores.add(scoreForPoint(dx, dy, face));
              });
            },
            child: CustomPaint(
              painter: TargetPainter(
                face: face,
                colors: colors,
                visibleShots: const [],
                selectedShot: null,
                currentSeriesNo: 1,
                zoom: 1,
              ),
              foregroundPainter: _MarksPainter(
                  marks: _marks,
                  scores: _scores,
                  radiusMm: face.faceRadiusMm),
            ),
          );
        }),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          tr('Выстрелов: {n} · сумма {s}', {
            'n': _marks.length,
            's': sum.toStringAsFixed(1),
          }),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      TextButton(
        onPressed: () => setState(() { _marks.clear(); _scores.clear(); }),
        child: Text(tr('Очистить')),
      ),
    ]);
  }
}

class _MarksPainter extends CustomPainter {
  final List<Offset> marks;
  final List<double> scores;
  final double radiusMm;
  _MarksPainter({required this.marks, required this.scores, required this.radiusMm});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    for (var i = 0; i < marks.length; i++) {
      final p = c + Offset(marks[i].dx / radiusMm * r, -marks[i].dy / radiusMm * r);
      canvas.drawCircle(p, 5, Paint()..color = Colors.redAccent);
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1} ${scores[i].toStringAsFixed(1)}',
            style: const TextStyle(color: Colors.white, fontSize: 9)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p + const Offset(4, -10));
    }
  }

  @override
  bool shouldRepaint(covariant _MarksPainter old) =>
      old.marks.length != marks.length;
}
