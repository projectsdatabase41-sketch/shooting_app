
part of '../chat_thread_screen.dart';

class _Bubble extends StatelessWidget {
  /// Модель открывается отдельным окном поверх чата — как окно отзыва
  /// (отзыв 19: нижний лист сдвигал мессенджер и перехватывал жесты, из-за
  /// чего модель не крутилась).
  void _openViewerHalf(BuildContext context, String url) {
    showGlassDialog<void>(
      context: context,
      builder: (ctx) {
        final size = MediaQuery.sizeOf(ctx);
        final w = (size.width - 32).clamp(280.0, 920.0);
        final h = (size.height * 0.82).clamp(300.0, 760.0);
        return Dialog(
          insetPadding: const EdgeInsets.all(16),
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: w, maxHeight: h),
            child: Material(
              color: Theme.of(ctx).colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                  child: Row(children: [
                    Expanded(
                      child: Text(tr('3D-модель'),
                          style: Theme.of(ctx).textTheme.titleSmall),
                    ),
                    IconButton(
                      tooltip: tr('Во весь экран'),
                      icon: const Icon(Icons.fullscreen),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => StepViewerScreen(modelUrl: url)));
                      },
                    ),
                    IconButton(
                      tooltip: tr('Закрыть'),
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ]),
                ),
                Expanded(child: StepViewerScreen(modelUrl: url)),
              ]),
            ),
          ),
        );
      },
    );
  }

  final ChatMessage message;
  final ChatPreferences prefs;
  final String? translation;
  final bool masked;
  final bool translating;
  final String? translationError;
  final VoidCallback onRetry;
  final VoidCallback onAckCall;
  final VoidCallback onCancelCall;
  final VoidCallback onOpenFile;

  /// Тап по цитате ответа — перейти к оригиналу (прокрутка + подсветка).
  final VoidCallback onTapReply;

  /// Открыть аудиофайл в полноэкранном плеере (скорость, слайдер).
  final VoidCallback onOpenAudio;

  /// Все фото переписки — для листания в полноэкранном просмотре.
  final List<ChatMessage> photos;

  /// Источник для голосового/кружка (скачивает с сервера при первом обращении).
  final Future<MediaSource?> Function() onLoadMedia;

  /// Сохранить вложение в папку Nexus (кнопка «Загрузить», один раз).
  final VoidCallback onSave;

  /// Вложение уже сохранено — кнопка «Загрузить» больше не показывается.
  final bool saved;

  /// Большой файл сейчас скачивается с сервера.
  final bool downloading;

  /// Слово поиска по чату — подсвечивается в тексте.
  final String highlight;

  /// Автор входящего в группе (в личном чате — null).
  final String? senderName;
  const _Bubble({
    required this.message,
    required this.prefs,
    this.senderName,
    required this.translation,
    required this.masked,
    required this.translating,
    required this.translationError,
    required this.onRetry,
    required this.onAckCall,
    required this.onCancelCall,
    required this.onOpenFile,
    required this.onTapReply,
    required this.onOpenAudio,
    this.photos = const [],
    required this.onLoadMedia,
    required this.onSave,
    required this.saved,
    required this.downloading,
    required this.highlight,
  });

  /// Отзыв 31: фото и подпись — не шире 78% экрана (было 260 px).

  /// Иконка вызова — меняется по статусу (см. класс-докстринг
  /// `ChatMessage.callStatus`), чтобы "висящий" вызов, "тренер идёт" и
  /// "отменён" были заметно разными пузырями, а не одинаковым рупором.
  static IconData _callIcon(String? status) => switch (status) {
        'acknowledged' => Icons.directions_walk,
        'cancelled' => Icons.call_missed_outlined,
        _ => Icons.campaign_outlined,
      };

  /// Иконка заглушки «Загрузка…» по типу вложения.
  static IconData _pendingIcon(ChatMessageType t) => switch (t) {
        ChatMessageType.image => Icons.image_outlined,
        ChatMessageType.video => Icons.videocam_outlined,
        ChatMessageType.audio => Icons.mic_none,
        _ => Icons.insert_drive_file_outlined,
      };

  /// [mine] — это МОЙ исходный вызов (я звонил) или чужой (звонили мне).
  static String _callLabel(bool mine, String? status) => switch (status) {
        'acknowledged' => mine ? tr('Тренер идёт') : tr('Вы согласились идти'),
        'cancelled' =>
          mine ? tr('Вызов отменён') : tr('Пропущенный — помощь не нужна'),
        _ => mine ? tr('Вы позвали') : tr('Вас позвали'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mine = message.direction == ChatMessageDirection.outgoing;
    final isError = message.status == ChatMessageStatus.error;
    final base = isError
        ? cs.errorContainer
        : (mine ? prefs.mineBubbleColor : prefs.otherBubbleColor);
    final fg = isError
        ? cs.onErrorContainer
        : (mine ? prefs.mineTextColor : prefs.otherTextColor);
    // График (```chart) рисуется отдельной карточкой над пузырём.
    final (captionText, chart) =
        message.text == null ? ('', null) : AiService.splitChart(message.text!);
    // Ссылка-зеркало 3D-модели: текст такого вида рисуем блоком, а не строкой.
    final viewerUrl = ViewerShare.decode(message.text);
    final hasCaption = captionText.isNotEmpty && viewerUrl == null;
    final radius = prefs.bubbleRadius;
    final textStyle = theme.textTheme.bodyMedium?.copyWith(
      color: fg,
      fontSize: (theme.textTheme.bodyMedium?.fontSize ?? 14) * prefs.fontScale,
    );
    final isImage = message.type == ChatMessageType.image &&
        message.attachmentBase64 != null;
    // Фото без подписи — совсем без рамки/фона (решение пользователя):
    // рамка появляется, только только когда под фото есть что оборачивать
    // (подпись или цитата ответа).
    final isBareImage =
        isImage && !hasCaption && message.replyToPreview == null;

    final decoration = BoxDecoration(
      // Лёгкий градиент вместо плоской заливки — тот самый "3D"-эффект
      // (пункт 7): верх чуть светлее, низ чуть темнее.
      gradient: bubbleGradient(base),
      boxShadow: prefs.shadowEnabled
          ? [
              BoxShadow(
                  color: Colors.black.withValues(alpha: prefs.shadowIntensity),
                  blurRadius: 10,
                  offset: const Offset(0, 4))
            ]
          : null,
    );

    // Входящее вложение ещё не скачано: сообщение уже в чате, а файл
    // догружается в фоне (заглушка с метаданными от
    // `ChatSyncService.pollIncoming`). Показываем «Загрузка…» со
    // спиннером вместо пустого места; когда байты появятся,
    // `historyVersion` дёрнет экран и тот же пузырь станет обычным
    // вложением без перезахода (отзыв 34).
    final attachmentPending = !mine &&
        message.attachmentBase64 == null &&
        message.attachmentLocalPath == null &&
        message.driveFileId == null &&
        (message.type == ChatMessageType.image ||
            message.type == ChatMessageType.video ||
            message.type == ChatMessageType.audio ||
            message.type == ChatMessageType.file);

    // Всё, что идёт ПОСЛЕ фото (или само по себе, если фото нет) —
    // цитата ответа, подпись/текст, статус перевода. У фото с подписью
    // это отдельный блок под картинкой, у остальных типов — единственное
    // содержимое рамки.
    final captionContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (senderName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              senderName!,
              style: theme.textTheme.labelMedium?.copyWith(
                color: chatSenderColor(message.senderId ?? senderName!),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        if (message.replyToPreview != null) ...[
          // Тап по цитате — переход к оригиналу (прокрутка + подсветка).
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTapReply,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border(
                    left: BorderSide(color: fg.withValues(alpha: 0.5), width: 3)),
              ),
              child: Text(
                message.replyToPreview!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: fg.withValues(alpha: 0.85)),
              ),
            ),
          ),
        ],
        if (attachmentPending) ...[
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            ),
            const SizedBox(width: 8),
            Icon(_pendingIcon(message.type), color: fg, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${message.attachmentName ?? tr('Вложение')} — ${tr('Загрузка…')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: fg),
              ),
            ),
          ]),
          const SizedBox(height: 6),
        ] else if (message.type == ChatMessageType.audio) ...[
          VoicePlayerBar(
            durationSec:
                _ChatThreadScreenState._secondsFromName(message.attachmentName),
            fg: fg,
            load: onLoadMedia,
            seed: message.clientMessageId,
            wave: _ChatThreadScreenState._waveFromName(message.attachmentName),
          ),
          const SizedBox(height: 4),
        ] else if (message.type == ChatMessageType.video) ...[
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (_, map, __) => CircleVideo(
              durationSec: _ChatThreadScreenState._secondsFromName(
                  message.attachmentName),
              load: onLoadMedia,
              poster: message.attachmentBase64 != null ||
                  message.attachmentLocalPath != null,
              // Свой кружок, пока уходит, и чужой, пока скачивается, — плавная анимация передачи.
              // Чужое видео на Диске, ещё не скачанное: тоже «в работе»,
              // чтобы было видно, что файл есть на сервере и догружается.
              busy: downloading ||
                  (mine && message.status == ChatMessageStatus.sending) ||
                  (!mine &&
                      message.driveFileId != null &&
                      message.attachmentBase64 == null &&
                      message.attachmentLocalPath == null),
              progress: map[message.clientMessageId],
            ),
          ),
          const SizedBox(height: 4),
        ] else if (!isImage && message.type == ChatMessageType.file) ...[
          // Аудиофайл — маленький плеер прямо в пузыре (отзыв 02.11.2026:
          // присланный mp3 не открывался и уходил в «неизвестный файл»).
          if (AttachmentViewer.isAudio(
              message.attachmentName ?? '', message.attachmentMime))
            AudioFileBubble(
              name: message.attachmentName ?? tr('Запись'),
              size: message.attachmentSize,
              fg: fg,
              mine: mine,
              remote: message.attachmentBase64 == null &&
                  message.attachmentLocalPath == null &&
                  message.driveFileId != null,
              busy: downloading,
              load: onLoadMedia,
              onOpenFull: onOpenAudio,
              // «Скачать» — и для своих тоже: файл уходит в «Загрузки»
              // устройства, откуда его видно другим приложениям.
              onSave: !saved &&
                      (message.attachmentBase64 != null ||
                          message.attachmentLocalPath != null)
                  ? onSave
                  : null,
              saved: saved,
            )
          else
            // Ярлык файла: расширение на кнопке, название снизу. Нажатие
            // открывает файл внутри приложения (большой файл с сервера при
            // первом нажатии скачивается незаметно). Кнопка «Загрузить»
            // (сохранить в папку Nexus) показывается один раз.
            FileChip(
              name: message.attachmentName ?? tr('Файл'),
              size: message.attachmentSize,
              fg: fg,
              remote: message.attachmentBase64 == null &&
                  message.attachmentLocalPath == null &&
                  message.driveFileId != null,
              busy: downloading,
              onSave: !mine &&
                      !saved &&
                      (message.attachmentBase64 != null ||
                          message.attachmentLocalPath != null)
                  ? onSave
                  : null,
              onTap: onOpenFile,
            ),
          // Передача напрямую (P2P): полоса прогресса под файлом.
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (_, map, __) {
              final pr = map[message.clientMessageId];
              final sendingNow =
                  mine && message.status == ChatMessageStatus.sending;
              if ((pr == null && !sendingNow) ||
                  (message.attachmentBase64 != null && !sendingNow))
                return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: pr, minHeight: 5),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
        ] else if (message.type == ChatMessageType.image && !isImage) ...[
          // Сообщение-фото есть, а самого изображения нет (загрузка оборвалась).
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.broken_image_outlined, color: fg),
            const SizedBox(width: 8),
            Text(
                mine
                    ? tr('Фото не отправлено целиком')
                    : tr('Фото не загрузилось, попросите отправить ещё раз'),
                style: theme.textTheme.bodySmall?.copyWith(color: fg)),
          ]),
          const SizedBox(height: 6),
        ] else if (!isImage && message.type == ChatMessageType.call) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_callIcon(message.callStatus), color: fg),
              const SizedBox(width: 8),
              Text(
                _callLabel(mine, message.callStatus),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: fg, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          // Кнопка действия — только пока вызов ещё "висит" (никто не
          // отреагировал): собеседник может подтвердить "Иду", сам
          // звонивший — отменить, если помощь больше не нужна.
          if (message.callStatus == null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: mine
                  ? TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: fg, padding: EdgeInsets.zero),
                      onPressed: onCancelCall,
                      child: Text(tr('Отменить')),
                    )
                  : FilledButton(
                      onPressed: onAckCall,
                      child: Text(tr('Иду')),
                    ),
            ),
          ],
        ],
        // Ссылка на 3D-модель: показываем блок «открыть модель», а не голую
        // ссылку (решение владельца 12.12: модель смотрят в модуле, без
        // скачивания файла).
        if (viewerUrl != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: fg.withValues(alpha: 0.25)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.view_in_ar_outlined, color: fg, size: 22),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr('3D-модель'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                              color: fg, fontWeight: FontWeight.w700)),
                      Text(tr('Откроется в модуле моделей'),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: fg.withValues(alpha: 0.75))),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: fg, padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: () => _openViewerHalf(context, viewerUrl),
                  child: Text(tr('Открыть')),
                ),
              ]),
            ),
          ),
        // Перевод показывается ПОД оригиналом (если он отличается от него:
        // совпавший текст — тот же язык — не дублируем).
        if (hasCaption)
          // Text, не SelectableText — своё выделение перехватывало долгое
          // нажатие раньше меню действий (мешало открыть его на
          // Android). Копирование теперь только через меню.
          // Пока идёт перевод — оригинал чуть бледнее, высота не меняется.
          Opacity(
              opacity: translating ? 0.6 : 1,
              child: highlight.isEmpty && LinkedMessageText.hasLink(captionText)
                  ? LinkedMessageText(text: captionText, style: textStyle)
                  : _highlightedText(captionText, textStyle, highlight)),
        if (masked &&
            translation != null &&
            translation!.trim().isNotEmpty &&
            translation!.trim() != captionText.trim()) ...[
          // Отзыв 23: переведённое сообщение растягивалось на всю ширину,
          // даже когда текст короткий. Виноват был Divider: он в Column
          // занимает всю доступную ширину и заставлял пузырь расти до неё.
          // Теперь линия — верхняя рамка самого блока перевода: её ширина
          // равна ширине текста перевода (или оригинала, если тот шире).
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                    color: fg.withValues(alpha: 0.25), width: 0.6),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3, right: 4),
                  child: Icon(Icons.translate_outlined,
                      size: 13, color: fg.withValues(alpha: 0.7)),
                ),
                Flexible(
                  child: Text(translation!, style: textStyle),
                ),
              ],
            ),
          ),
        ],
      ],
    );

    // «Скачать» — только получателю (у отправителя фото и так есть);
    // «Поделиться» (переслать в другое приложение) — обоим, если разрешено.
    Widget roundAction(IconData icon, String tip, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Material(
            color: Colors.black.withValues(alpha: 0.45),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Tooltip(
                message: tip,
                child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(icon, color: Colors.white, size: 18)),
              ),
            ),
          ),
        );

    Widget withDownloadButton(Widget image) {
      // Сохранять и пересылать можно всегда (решение пользователя).
      final canDownload = !mine;
      const canShare = true;
      final name = message.attachmentName ?? 'photo.jpg';
      return Stack(
        children: [
          image,
          Positioned(
            right: 6,
            bottom: 6,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canShare)
                  roundAction(
                      Icons.share_outlined,
                      tr('Поделиться'),
                      () => ChatMediaUtils.shareAttachment(
                          base64Decode(message.attachmentBase64!),
                          name,
                          message.attachmentMime)),
                if (canDownload && !saved)
                  roundAction(Icons.download_outlined, tr('Скачать'), onSave),
              ],
            ),
          ),
        ],
      );
    }

    void openFullscreen() {
      // Листаем все фото переписки свайпом (от старых к новым).
      final at = photos.indexWhere((m) => m.id == message.id);
      PhotoViewerScreen.open(context,
          ChatMediaUtils.imageOf(message.id, message.attachmentBase64!),
          gallery: at < 0
              ? null
              : [
                  for (final m in photos)
                    ChatMediaUtils.imageOf(m.id, m.attachmentBase64!)
                ],
          index: at < 0 ? 0 : at);
    }

    // «Кружок» без подписи и ответа — без рамки пузыря (только сам круг).
    final isBareCircle = message.type == ChatMessageType.video &&
        !hasCaption &&
        message.replyToPreview == null;

    final Widget frame;
    if (isBareCircle) {
      frame = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: captionContent);
    } else if (isBareImage) {
      frame = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: withDownloadButton(GestureDetector(
          onTap: openFullscreen,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.78),
            child: Image(
                image: ChatMediaUtils.imageOf(
                    message.id, message.attachmentBase64!),
                fit: BoxFit.contain,
                gaplessPlayback: true),
          ),
        )),
      );
    } else if (isImage) {
      // Рамка только позади подписи, шириной ровно с фото (решение
      // пользователя) — IntrinsicWidth подгоняет колонку под самый
      // широкий элемент (фото), а stretch растягивает подпись под неё.
      frame = IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              child: withDownloadButton(GestureDetector(
                onTap: openFullscreen,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                  child: Image(
                      image: ChatMediaUtils.imageOf(
                          message.id, message.attachmentBase64!),
                      fit: BoxFit.cover,
                      gaplessPlayback: true),
                ),
              )),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: decoration.copyWith(
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(radius))),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                child: captionContent,
              ),
            ),
          ],
        ),
      );
    } else {
      frame = Container(
        constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration:
            decoration.copyWith(borderRadius: BorderRadius.circular(radius)),
        child: captionContent,
      );
    }

    // Уровень загрузки вложения поверх превью — вместо мгновенного
    // «залипания» на статусе «отправляется» до внезапного «отправлено»
    // (решение пользователя). Фото/файл и так уже видно из локальных
    // байт сразу же, тут только индикатор поверх него.
    final framedWithProgress = mine &&
            message.status == ChatMessageStatus.sending &&
            message.attachmentBase64 != null
        ? ValueListenableBuilder<Map<String, double>>(
            valueListenable: ChatSyncService.uploadProgress,
            builder: (context, progress, _) {
              final p = progress[message.clientMessageId];
              if (p == null) return frame;
              // Фото «проявляется»: размытие и затемнение уходят по мере загрузки;
              // плавная анимация сглаживает рывки порций, а после 100% (ждём ответ
              // сервера) значок пульсирует.
              return TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: p),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) {
                  final sigma = (1 - v) * 9;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      ImageFiltered(
                        imageFilter:
                            ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: frame,
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(radius),
                            child: ColoredBox(
                                color: Colors.black
                                    .withValues(alpha: 0.30 * (1 - v))),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(12)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                value: v >= 0.999 ? null : v,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text('${(v * 100).round()}%',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 11)),
                          ]),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          )
        : frame;

    // Без Align: место в строке задаёт _item — тогда свайп ловит только пузырь.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        // Рамка — только содержимое сообщения. Дата, статус и пометка
        // "изменено" вынесены НАРУЖУ, тем же краем, что и сам пузырь
        // (решение пользователя, пункт 2 списка правок).
        if (chart != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AiChartView(spec: chart),
          ),
        if (hasCaption ||
            chart == null ||
            message.replyToPreview != null ||
            senderName != null)
          framedWithProgress,
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.edited) ...[
                Text(tr('изменено'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.hintColor)),
                const SizedBox(width: 6),
              ],
              Text(
                DateFormat('HH:mm').format(message.createdAt.toLocal()),
                // Время — только у последнего сообщения минуты (отзыв 19.11):
                // подряд идущие сообщения не повторяют одно и то же время.
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.hintColor)
                    .copyWith(
                      color: _ChatThreadScreenState.showsTime(message.id)
                          ? theme.hintColor
                          : Colors.transparent,
                    ),
              ),
              if (mine) ...[
                const SizedBox(width: 6),
                // Одна серая ✓ — дошло (на сервере или уже на устройстве, но
                // не прочитано), синие ✓✓ — прочитано. Промежуточного
                // «доставлено, но двумя галочками» нет — путает с «прочитано».
                if (!message.readByPeer &&
                    message.status == ChatMessageStatus.sending)
                  // Идёт отправка: крутится индикатор, пока нет ответа сервера.
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.6, color: theme.hintColor),
                  )
                else
                  Icon(
                    message.readByPeer
                        ? Icons.done_all
                        : _statusIcon(message.status),
                    size: 14,
                    color: message.readByPeer
                        ? const Color(0xFF34B7F1)
                        : (message.status == ChatMessageStatus.error
                            ? theme.colorScheme.error
                            : theme.hintColor),
                  ),
              ],
              if (translationError != null) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTapDown: (d) => showChatErrorBubble(
                      context, d.globalPosition, translationError!),
                  child: const Icon(Icons.translate_outlined,
                      size: 13, color: Colors.red),
                ),
              ],
            ],
          ),
        ),
        if (mine && message.status == ChatMessageStatus.error) ...[
          const SizedBox(height: 2),
          Text(tr('Отправка прервана'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.error)),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 14),
            label: Text(tr('Повторить')),
            style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
          ),
        ],
        const SizedBox(height: 5),
      ],
    );
  }

  IconData _statusIcon(ChatMessageStatus s) => switch (s) {
        ChatMessageStatus.sending => Icons.schedule,
        ChatMessageStatus.sent => Icons.check,
        ChatMessageStatus.delivered =>
          Icons.check, // дошло, но не прочитано — одна галочка
        ChatMessageStatus.error => Icons.error_outline,
      };
}

/// Подъём содержимого над клавиатурой. Экран НЕ меняет размер при её анимации (это
/// пересобирало и перекладывало всю ленту на каждом кадре — рывки, особенно когда
/// скорость анимации клавиатуры неравномерна), а только сдвигается целиком
/// трансформацией: лента внизу закреплена, поле ввода едет вместе с клавиатурой.
/// Читает высоту клавиатуры только здесь.
