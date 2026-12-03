import 'package:flutter/material.dart';

import '../../../finals/voice_packs.dart';
import '../../../i18n/i18n.dart';
import '../../../services/ai_settings.dart';
import '../../../services/local_db_service.dart';
import '../../../widgets/glass_pill.dart';
import 'finals_voice_clips_screen.dart';
import '../../../screens/voice_module_screen.dart';
import '../logic/finals_phrases.dart';

/// Отдельный экран «Голос ИИ для финалов» (открывается из финалов); те же настройки лежат в
/// настройках ИИ, если добавлен свой ключ.
class FinalsVoiceSettingsScreen extends StatelessWidget {
  final LocalDbService db;
  const FinalsVoiceSettingsScreen({super.key, required this.db});

  @override
  Widget build(BuildContext context) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassHeader(
            title: Text(tr('Голос ИИ для финалов'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 32),
          children: [FinalsVoicePanel(db: db, standalone: true)],
        ),
      );
}

/// Настройки озвучки финалов моделью ИИ. По умолчанию озвучка прежняя (голос телефона). Когда в
/// настройках ИИ добавлен свой ключ, можно включить озвучку моделью: используются ключ и адрес из
/// настроек ИИ, а здесь выбираются модель озвучки и голос.
class FinalsVoicePanel extends StatefulWidget {
  final LocalDbService db;

  /// Отдельный экран (из финалов): без своего ключа ИИ показывается только подсказка.
  /// Внутри настроек ИИ без ключа панель скрыта целиком (ключ вводится рядом).
  final bool standalone;
  const FinalsVoicePanel({super.key, required this.db, this.standalone = false});

  @override
  State<FinalsVoicePanel> createState() => _FinalsVoicePanelState();
}

class _FinalsVoicePanelState extends State<FinalsVoicePanel> {
  late final VoiceConfig _c = VoicePacks.config(widget.db);
  late final _model = TextEditingController(text: _c.model);
  late final _voice = TextEditingController(text: _c.voice);
  late final _url = TextEditingController(text: VoicePacks.urlOverride(widget.db));
  late final _key = TextEditingController(text: VoicePacks.keyOverride(widget.db));
  late bool _on = VoicePacks.enabled(widget.db);
  late final Map<String, TextEditingController> _phrases = {
    for (final p in FinalsPhrases.phases)
      p: TextEditingController(text: FinalsPhrases.load(widget.db)[p] ?? ''),
  };
  String? _message;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_model, _voice, _url, _key]) {
      c.dispose();
    }
    for (final c in _phrases.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    VoicePacks.saveSettings(widget.db,
        model: _model.text,
        voice: _voice.text,
        urlOverride: _url.text,
        enabled: _on,
        keyOverride: _key.text);
    FinalsPhrases.save(widget.db, {
      for (final e in _phrases.entries)
        if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim(),
    });
  }

  Future<void> _prepare() async {
    _save();
    final cfg = VoicePacks.config(widget.db);
    if (!cfg.usable) {
      setState(() => _message = tr('Нужен свой ключ ИИ (настройки ИИ → «Свой ключ») и включённый переключатель'));
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final made = await VoicePacks.ensureAll(widget.db);
    final st = VoicePacks.status.value;
    if (mounted) {
      setState(() {
        _busy = false;
        _message = st?.error != null ? st!.error : (made == 0 ? tr('Все записи уже готовы') : tr('Готово: создано записей — {n}', {'n': made}));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Отзыв владельца 26.11: не у всех ключей есть доступ к моделям озвучки,
    // поэтому панель не прячем за чужим ключом — свой ключ и адрес можно
    // вписать прямо здесь, и тогда основной ключ ИИ не нужен.
    final hasMainKey = AiSettings(widget.db).hasOwnKey;
    final hasVoiceKey = _key.text.trim().isNotEmpty;
    final hasKey = hasMainKey || hasVoiceKey;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        tr('Сейчас диктор говорит голосом телефона. Со своим ключом можно включить озвучку моделью: записи (команды, числа и фразы с именами, своим и ботов) создаются заранее, в финале только проигрываются. Нет записи — говорит голос телефона.'),
        style: theme.textTheme.bodySmall,
      ),
      if (!hasKey)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            tr('Впишите свой ключ озвучки ниже (или добавьте ключ в настройках ИИ ассистента).'),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Озвучка моделью ИИ')),
        subtitle: Text(hasVoiceKey
            ? tr('Свой ключ и адрес озвучки — отдельно от ассистента')
            : tr('Используется ваш ключ и адрес из настроек ИИ')),
        value: _on && hasKey,
        onChanged: hasKey ? (v) => setState(() => _on = v) : null,
      ),
      Row(children: [
        Expanded(child: TextField(controller: _model, decoration: InputDecoration(labelText: tr('Модель озвучки'), helperText: 'gpt-4o-mini-tts / tts-1 / tts-1-hd'))),
        const SizedBox(width: 8),
        Expanded(child: TextField(controller: _voice, decoration: InputDecoration(labelText: tr('Голос'), helperText: 'alloy'))),
      ]),
      const SizedBox(height: 6),
      // Выбор из ходовых моделей озвучки: не у всех провайдеров они есть,
      // поэтому список — подсказка, а поле выше остаётся свободным.
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final m in const ['gpt-4o-mini-tts', 'tts-1', 'tts-1-hd'])
          ActionChip(
            label: Text(m, style: theme.textTheme.labelSmall),
            onPressed: () => setState(() => _model.text = m),
          ),
      ]),
      const SizedBox(height: 8),
      TextField(
        controller: _url,
        decoration: InputDecoration(
          labelText: tr('Свой адрес озвучки (необязательно)'),
          helperText: tr('Пусто — адрес из настроек ИИ + /audio/speech'),
        ),
        keyboardType: TextInputType.url,
      ),
      const SizedBox(height: 8),
      // Озвучка может ходить в отдельный сервис со своим ключом: тогда ключ
      // ИИ-ассистента тут не нужен (запрос 17.11 — один сервис на всё или
      // разные под задачи).
      TextField(
        controller: _key,
        decoration: InputDecoration(
          labelText: tr('Свой ключ озвучки (необязательно)'),
          helperText: tr('Пусто — ключ из настроек ИИ; с ключом здесь озвучка работает и на другом сервисе'),
        ),
        obscureText: true,
      ),
      const SizedBox(height: 12),
      Text(tr('Свои фразы этапов'),
          style: theme.textTheme.titleSmall),
      Text(
        tr('Пусто — стандартная команда. Впишите свой текст, и диктор скажет его на этом этапе.'),
        style: theme.textTheme.bodySmall,
      ),
      for (final p in FinalsPhrases.phases)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: TextField(
            controller: _phrases[p],
            decoration: InputDecoration(
              labelText: tr(FinalsPhrases.label(p)),
              hintText: tr('Стандартная фраза'),
            ),
          ),
        ),
      const SizedBox(height: 12),
      ValueListenableBuilder<({int done, int total, String? error})?>(
        valueListenable: VoicePacks.status,
        builder: (_, st, __) => st == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, value: st.total == 0 ? null : st.done / st.total)),
                  const SizedBox(width: 8),
                  Text('${st.total == 0 ? 0 : (st.done * 100 / st.total).round()}%  (${st.done}/${st.total})', style: theme.textTheme.bodySmall),
                ]),
              ),
      ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
          onPressed: _busy || !hasKey ? null : _prepare,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.record_voice_over_outlined),
          label: Text(tr('Подготовить записи')),
        ),
        OutlinedButton.icon(
          onPressed: !hasKey ? null : () {
            _save();
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => FinalsVoiceClipsScreen(db: widget.db)));
          },
          icon: const Icon(Icons.list_alt_outlined),
          label: Text(tr('Записи по одной')),
        ),
        // Модуль озвучки (владелец 24.11): выбор движка и готовые пакеты —
        // рядом с настройками ИИ-озвучки, чтобы их было видно отсюда.
        OutlinedButton.icon(
          onPressed: () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => VoiceModuleScreen(db: widget.db)));
          },
          icon: const Icon(Icons.record_voice_over_outlined),
          label: Text(tr('Модуль озвучки')),
        ),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  _save();
                  await VoicePacks.clearAll();
                  if (mounted) setState(() => _message = tr('Записи удалены'));
                },
          icon: const Icon(Icons.delete_outline),
          label: Text(tr('Удалить записи')),
        ),
      ]),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_message!)),
    ]);
  }
}
