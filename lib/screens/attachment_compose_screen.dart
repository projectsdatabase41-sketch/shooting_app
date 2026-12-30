import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../logic/chat_media_utils.dart';
import '../widgets/glass_pill.dart';
import '../i18n/i18n.dart';

/// Что возвращает [AttachmentComposeScreen] по «Отправить» — исходные или
/// отредактированные байты плюс подпись. `null` — открепили без отправки.
typedef AttachmentComposeResult = ({Uint8List bytes, String caption, bool hd});

/// Предпросмотр фото/файла перед отправкой — подпись пишется здесь, а не
/// добавляется отдельным сообщением потом (решение пользователя: фото
/// не должно уходить в чат сразу по выбору файла). Фото можно
/// отредактировать (обрезка/поворот, яркость/контраст, рисование, текст)
/// прямо тут же, до отправки.
class AttachmentComposeScreen extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  final bool isImage;
  // Текст, набранный в чате до выбора фото (отзыв 30.12): становится
  // начальной подписью, ее можно отредактировать.
  final String? initialCaption;

  const AttachmentComposeScreen(
      {super.key,
      required this.bytes,
      required this.fileName,
      required this.isImage,
      this.initialCaption});

  @override
  State<AttachmentComposeScreen> createState() => _AttachmentComposeScreenState();
}

class _AttachmentComposeScreenState extends State<AttachmentComposeScreen> {
  final _caption = TextEditingController();
  late Uint8List _bytes = widget.bytes;
  bool _hd = false; // качество: обычное (до 1600 px) или HD (до 3200 px, файл тяжелее)

  @override
  void initState() {
    super.initState();
    if (widget.initialCaption != null && widget.initialCaption!.isNotEmpty) {
      _caption.text = widget.initialCaption!;
    }
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _edit() async {
    // ТОЛЬКО onImageEditingComplete — редактор сам вызывает onCloseEditor
    // ВСЛЕД за ним и при сохранении тоже (не только при отмене), так что
    // если оба обработчика делают Navigator.pop, второй pop схлопывает уже
    // не редактор (тот и так закрылся первым pop'ом), а этот самый экран
    // предпросмотра — фото пропадало, будто его и не прикрепляли. Без
    // onCloseEditor кнопка "назад"/отмена в редакторе падает на его
    // СОБСТВЕННЫЙ internal Navigator.pop(context) — закрывает ровно себя.
    final edited = await Navigator.of(context).push<Uint8List>(MaterialPageRoute(
      builder: (_) => ProImageEditor.memory(
        _bytes,
        callbacks: ProImageEditorCallbacks(
          onImageEditingComplete: (bytes) async => Navigator.of(context).pop(bytes),
        ),
      ),
    ));
    if (edited != null && mounted) setState(() => _bytes = edited);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(widget.isImage ? tr('Фото') : tr('Файл'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          if (widget.isImage)
            GlassCircleButton(
              icon: Text('HD', style: TextStyle(fontWeight: FontWeight.w900, color: _hd ? Theme.of(context).colorScheme.primary : null)),
              tooltip: _hd ? tr('Высокое качество включено') : tr('Включить высокое качество (HD)'),
              onTap: () => setState(() => _hd = !_hd),
            ),
          if (widget.isImage)
            GlassCircleButton(icon: const BoldIcon(Icons.tune), tooltip: tr('Редактировать'), onTap: _edit),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: widget.isImage
                  // maxScale/SizedBox.expand — как в PhotoViewerScreen (просмотр
                  // уже отправленного фото): без SizedBox.expand ребёнок
                  // InteractiveViewer сжимается под размер картинки, а не
                  // вьюпорта, и жесту почти некуда «увеличивать» — зум
                  // казался нерабочим именно для ещё не отправленного фото.
                  ? InteractiveViewer(
                      maxScale: 6,
                      clipBehavior: Clip.none,
                      child: SizedBox.expand(child: Image.memory(_bytes, fit: BoxFit.contain)),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.insert_drive_file_outlined, size: 64),
                          const SizedBox(height: 12),
                          Text(widget.fileName, textAlign: TextAlign.center),
                          Text(ChatMediaUtils.formatSize(_bytes.length)),
                        ],
                      ),
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _caption,
                      minLines: 1,
                      maxLines: 4,
                      autofocus: widget.isImage,
                      decoration: InputDecoration(hintText: tr('Подпись'), isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () => Navigator.of(context)
                        .pop<AttachmentComposeResult>((bytes: _bytes, caption: _caption.text.trim(), hd: _hd)),
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
