import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/i18n.dart';
import '../screens/export_screen.dart';
import '../screens/import_screen.dart';
import 'glass_route.dart';

/// Импорт/экспорт тренировок — там же, где сами тренировки (отзыв 02.12).
Future<void> showTrainingTransferSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.file_download_outlined),
          title: Text(tr('Импорт тренировок')),
          subtitle: Text(tr('Загрузка тренировок из файлов')),
          onTap: () {
            Navigator.pop(ctx);
            Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ImportScreen()));
          },
        ),
        ListTile(
          leading: const Icon(Icons.auto_awesome_outlined),
          title: Text(tr('Импорт через ИИ-ассистента')),
          subtitle: Text(tr('Для любых других форматов: ИИ приведёт файл к нужному виду')),
          onTap: () => showAiImportDialog(ctx),
        ),
        ListTile(
          leading: const Icon(Icons.ios_share_outlined),
          title: Text(tr('Экспорт тренировок')),
          subtitle: Text(tr('Резервная копия в файл')),
          onTap: () {
            Navigator.pop(ctx);
            Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ExportScreen()));
          },
        ),
      ]),
    ),
  );
}

void showAiImportDialog(BuildContext context) {
  const links = {
    'ChatGPT': 'https://chat.openai.com',
    'Claude': 'https://claude.ai',
    'Qwen': 'https://chat.qwen.ai',
  };
  showGlassDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Импорт через ИИ-ассистента')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in links.entries) ...[
            OutlinedButton(
              onPressed: () => launchUrl(Uri.parse(entry.value),
                  mode: LaunchMode.externalApplication),
              child: Text(entry.key),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Закрыть'))),
      ],
    ),
  );
}
