import 'dart:async';
import 'dart:io' show File;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../i18n/i18n.dart';
import '../../../screens/in_app_file_picker_screen.dart';
import '../../../services/voice_recorder.dart';
import '../../../voice/voice_control.dart';
import '../../../widgets/voice_recording_indicator.dart';
import 'task_drafts.dart';

/// Отзыв 23: диалог нового черновика задания. Как заметка в «бардаке»:
/// текст можно набрать, надиктовать (распознается в текст), приложить фото
/// или файл, записать голосовую заметку. Возвращает [TaskDraft] или null.
class TaskDraftDialog extends StatefulWidget {
  const TaskDraftDialog({super.key});

  @override
  State<TaskDraftDialog> createState() => _TaskDraftDialogState();
}

class _TaskDraftDialogState extends State<TaskDraftDialog> {
  final _text = TextEditingController();
  String _filePath = '';
  bool _listening = false;

  /// Надиктовано голосом (распознано в текст) — сохраним как transcript.
  bool _voiceUsed = false;

  /// Записанный голосовой клип (файл, секунды, волна).
  VoiceClip? _clip;
  bool _recording = false;
  Duration _elapsed = Duration.zero;
  Timer? _tick;
  final VoiceRecorder _recorder = VoiceRecorder();

  @override
  void dispose() {
    _tick?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _voice() async {
    if (_listening) return;
    setState(() => _listening = true);
    final heard = await VoiceControl.instance.listenOnce(
        listenFor: const Duration(seconds: 15));
    if (!mounted) return;
    setState(() => _listening = false);
    if (heard == null || heard.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Не удалось распознать речь — впишите текстом.')),
      ));
      return;
    }
    final cur = _text.text.trim();
    _text.text = cur.isEmpty ? heard.trim() : '$cur ${heard.trim()}';
    setState(() => _voiceUsed = true);
  }

  /// Запись голоса: первое нажатие — начать, второе — остановить.
  Future<void> _toggleRecord() async {
    if (!_recording) {
      final ok = await _recorder.start();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('Микрофон недоступен — проверьте разрешение'))));
        return;
      }
      _elapsed = Duration.zero;
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
      });
      setState(() => _recording = true);
      return;
    }
    _tick?.cancel();
    final clip = await _recorder.stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _clip = clip;
      if (clip != null) _voiceUsed = true;
    });
  }

  Future<void> _attach() async {
    final mode = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(tr('Файл с устройства')),
            subtitle: Text(tr('Системный проводник')),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(tr('Фото из галереи')),
            onTap: () => Navigator.pop(ctx, 'gallery'),
          ),
          ListTile(
            leading: const Icon(Icons.search),
            title: Text(tr('В приложении')),
            subtitle: Text(tr('Поиск по названию и расширению')),
            onTap: () => Navigator.pop(ctx, 'app'),
          ),
        ]),
      ),
    );
    if (mode == null || !mounted) return;
    String? path;
    if (mode == 'file') {
      final res = await FilePicker.platform.pickFiles();
      path = res?.files.single.path;
    } else if (mode == 'gallery') {
      final img = await ImagePicker().pickImage(source: ImageSource.gallery);
      path = img?.path;
    } else {
      path = await Navigator.of(context).push<String>(MaterialPageRoute(
          builder: (_) => const InAppFilePickerScreen()));
    }
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _filePath = path!);
  }

  void _save() {
    final path = _clip?.path ?? _filePath;
    final name = path.split(RegExp(r'[\\/]')).last;
    final text = _text.text.trim();
    Navigator.pop(
      context,
      TaskDraft(
        id: const Uuid().v4(),
        createdAt: DateTime.now(),
        text: text,
        transcript: _voiceUsed ? text : '',
        filePath: path,
        fileName: name,
        audioMs: ((_clip?.seconds ?? 0) * 1000).round(),
        wave: _clip?.wave ?? '',
        status: 'new',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = _filePath.split(RegExp(r'[\\/]')).last;
    return AlertDialog(
      title: Text(tr('Черновик задания')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _text,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                hintText: tr(
                    'Опишите задание словами: что тренировать, сколько серий, с пристрелкой или нет… Можно надиктовать голосом или приложить фото/файл.'),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (_recording)
                  VoiceRecordingIndicator(
                    recording: true,
                    elapsed: _elapsed,
                    color: Theme.of(context).colorScheme.primary,
                    level: _recorder.level,
                    onTap: _toggleRecord,
                  )
                else
                  IconButton(
                    tooltip: tr('Записать голос'),
                    onPressed: _toggleRecord,
                    icon: const Icon(Icons.mic),
                  ),
                IconButton(
                  tooltip: tr('Надиктовать в текст'),
                  onPressed: _listening ? null : _voice,
                  icon: Icon(_listening ? Icons.mic : Icons.text_fields),
                ),
                IconButton(
                  tooltip: tr('Прикрепить файл или фото'),
                  onPressed: _attach,
                  icon: const Icon(Icons.attach_file),
                ),
                if (_clip != null)
                  Expanded(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.graphic_eq,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 6),
                      Text('${_clip!.seconds.toStringAsFixed(1)} с',
                          style: Theme.of(context).textTheme.labelSmall),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('Удалить запись'),
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () => setState(() => _clip = null),
                      ),
                    ]),
                  ),
                if (_filePath.isNotEmpty)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall),
                        if (RegExp(r'\.(jpe?g|png|webp|gif|bmp|heic)\$',
                                caseSensitive: false)
                            .hasMatch(_filePath))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.file(File(_filePath),
                                  height: 120,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink()),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Отмена'))),
        FilledButton(
            onPressed: _save, child: Text(tr('Сохранить черновик'))),
      ],
    );
  }
}
