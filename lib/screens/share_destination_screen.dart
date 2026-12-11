import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../i18n/i18n.dart';
import '../models/health_inbox.dart';
import '../services/health_inbox_repository.dart';
import '../services/local_db_service.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';
import 'health_inbox_screen.dart';
import 'share_to_chat_screen.dart';

/// Куда отправить файл из системного «Поделиться»: в мессенджер или в записи.
///
/// Решение владельца 11.12: раньше всё уходило в мессенджер, а нужен выбор —
/// «Записать» кладёт файл в записи, и ИИ потом разложит его по пространствам.
class ShareDestinationScreen extends StatelessWidget {
  const ShareDestinationScreen({super.key, required this.db, required this.files});

  final LocalDbService db;
  final List<SharedFile> files;

  String get _names => files.map((f) => f.name).join(', ');

  Future<void> _toChat(BuildContext context) async {
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => ShareToChatScreen(db: db, files: files)));
  }

  Future<void> _toRecords(BuildContext context) async {
    final repo = HealthInboxRepository(db);
    for (final f in files) {
      final exists = File(f.path).existsSync();
      repo.saveNote(InboxNote(
        id: 'in_${DateTime.now().microsecondsSinceEpoch}_${p.basename(f.path).hashCode.abs()}',
        createdAt: DateTime.now(),
        source: 'file',
        rawText: exists ? f.name : '${f.name} (файл уже убран из памяти телефона)',
        status: 'new',
        filePath: exists ? f.path : '',
      ));
    }
    if (!context.mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => const HealthInboxScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
          title: Text(tr('Отправить'), style: theme.textTheme.titleMedium)),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16, MediaQuery.paddingOf(context).top + GlassHeader.height + 12, 16, 24),
          children: [
            Text(_names,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 16),
            _Option(
              icon: Icons.forum_outlined,
              title: tr('В мессенджер'),
              subtitle: tr('Отправить собеседнику или в группу'),
              onTap: () => _toChat(context),
            ),
            const SizedBox(height: 10),
            _Option(
              icon: Icons.inbox_outlined,
              title: tr('В записи'),
              subtitle: tr(
                  'Файл останется в приложении; ИИ разберёт его и предложит, куда отнести'),
              onTap: () => _toRecords(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(icon, color: cs.primary),
        title: Text(title,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
        trailing: Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
        onTap: onTap,
      ),
    );
  }
}
