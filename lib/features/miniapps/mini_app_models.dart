import 'dart:convert';

/// Блок мини-приложения. Типы намеренно простые: текст, заголовок, таймер,
/// чек-лист, кнопка-переход и разделитель — из них ИИ/пользователь собирает
/// экран (отзыв 03.12: «полноценный конструктор»).
enum MiniBlockType { text, heading, timer, checklist, button, divider }

class MiniBlock {
  final MiniBlockType type;
  final String text;
  final int seconds;
  final List<String> items;
  final String tabId;

  const MiniBlock({
    required this.type,
    this.text = '',
    this.seconds = 60,
    this.items = const [],
    this.tabId = '',
  });

  MiniBlock copyWith({
    MiniBlockType? type,
    String? text,
    int? seconds,
    List<String>? items,
    String? tabId,
  }) =>
      MiniBlock(
        type: type ?? this.type,
        text: text ?? this.text,
        seconds: seconds ?? this.seconds,
        items: items ?? this.items,
        tabId: tabId ?? this.tabId,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'text': text,
        'seconds': seconds,
        'items': items,
        'tabId': tabId,
      };

  factory MiniBlock.fromJson(Map<String, dynamic> j) => MiniBlock(
        type: MiniBlockType.values.firstWhere(
          (t) => t.name == j['type'],
          orElse: () => MiniBlockType.text,
        ),
        text: '${j['text'] ?? ''}',
        seconds: j['seconds'] is int ? j['seconds'] as int : 60,
        items: [
          for (final i in (j['items'] as List? ?? const [])) '$i'
        ],
        tabId: '${j['tabId'] ?? ''}',
      );
}

class MiniApp {
  final String id;
  final String name;
  final List<MiniBlock> blocks;

  const MiniApp({required this.id, required this.name, required this.blocks});

  MiniApp copyWith({String? name, List<MiniBlock>? blocks}) => MiniApp(
        id: id,
        name: name ?? this.name,
        blocks: blocks ?? this.blocks,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'blocks': [for (final b in blocks) b.toJson()]};

  factory MiniApp.fromJson(Map<String, dynamic> j) => MiniApp(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Мини-приложение'}',
        blocks: [
          for (final b in (j['blocks'] as List? ?? const []))
            MiniBlock.fromJson((b as Map).cast<String, dynamic>())
        ],
      );

  static List<MiniApp> decodeList(String raw) {
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final e in list)
          MiniApp.fromJson((e as Map).cast<String, dynamic>())
      ];
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<MiniApp> apps) =>
      jsonEncode([for (final a in apps) a.toJson()]);
}
