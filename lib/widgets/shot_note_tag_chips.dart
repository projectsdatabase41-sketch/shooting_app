import 'package:flutter/material.dart';

/// Кнопки-подсказки «теги» над полем заметки к выстрелу (запрос
/// 26.12.2026): частые фразы из прошлых заметок. Тег — просто текст;
/// тап по чипу возвращает его через [onTag].
class ShotNoteTagChips extends StatelessWidget {
  final List<(String, int)> tags;
  final ValueChanged<String> onTag;

  const ShotNoteTagChips({
    super.key,
    required this.tags,
    required this.onTag,
  });

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final t in tags)
            ActionChip(
              visualDensity: VisualDensity.compact,
              label: Text('${t.$1} ×${t.$2}',
                  style: const TextStyle(fontSize: 12)),
              onPressed: () => onTag(t.$1),
            ),
        ],
      );
}
