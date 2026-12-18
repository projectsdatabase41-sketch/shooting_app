import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/health_inbox.dart';
import 'ai_service.dart';
import 'ai_settings.dart';
import 'local_db_service.dart';

/// Разбор заметки ИИ: модель выбирает только из закрытого списка целей,
/// «ничего» — валидный ответ. Ничего не записывает сама.
class InboxParser {
  final LocalDbService db;
  static const _uuid = Uuid();

  InboxParser(this.db);

  static const systemPrompt = '''
Ты разбираешь личные заметки о здоровье. Верни СТРОГО JSON без пояснений:
{"suggestions":[{"target":"fitness_workout|nutrition_meal|self_report|nothing",
"confidence":0.0-1.0,"payload":{...}}]}

Поля payload по target:
- fitness_workout: title (строка), sets (число), reps (число), weight_kg (число)
- nutrition_meal: description (строка), grams (число), kcal (число),
  protein_g, fat_g, carbs_g (число)
- self_report: mood, energy, sleep, stress, pain, appetite, focus (1-5)
- nothing: payload {}

Даты (отзыв 24, запись 12): если в заметке названа дата или время («вчера»,
«12 декабря», «утром»), добавь:
- fitness_workout и nutrition_meal: occurred_at (ISO 8601, например 2026-12-12T09:30:00);
- self_report: day (YYYY-MM-DD).
Если дата в заметке не названа — эти поля не добавляй: приложение возьмёт дату заметки.

Правила:
- не выдумывай данные: если в заметке нет числа, оставь поле пустым;
- если заметка не про здоровье или непонятна — верни один target "nothing";
- можно вернуть несколько предложений, если в заметке и еда, и тренировка;
- никаких диагнозов, советов и оценок здоровья;
- confidence — насколько уверен, честно, 0.3–0.9.
''';

  Future<List<InboxSuggestion>> parse(InboxNote note) async {
    final reply = await AiService(AiSettings(db)).ask(
      systemPrompt: systemPrompt,
      contextBlock: 'Заметка: ${note.rawText}',
      history: const [],
      json: true,
    );
    final body = reply.text.trim().replaceAll(RegExp(r'^```[a-zA-Z]*'), '').replaceAll('```', '').trim();
    final decoded = jsonDecode(body);
    final list = decoded is Map ? decoded['suggestions'] : decoded;
    if (list is! List) return const [];
    return [
      for (final e in list)
        if (e is Map)
          InboxSuggestion(
            id: _uuid.v4(),
            inboxId: note.id,
            targetType: '${e['target'] ?? 'nothing'}',
            payload: e['payload'] is Map
                ? Map<String, Object?>.from(e['payload'] as Map)
                : <String, Object?>{},
            confidence: ((e['confidence'] as num?)?.toDouble() ?? 0.5)
                .clamp(0.0, 1.0),
          ),
    ];
  }
}
