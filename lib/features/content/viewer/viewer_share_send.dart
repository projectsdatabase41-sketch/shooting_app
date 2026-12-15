import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../i18n/i18n.dart';
import '../../../services/chat_auth_service.dart';
import '../../../services/chat_messages_repository.dart';
import '../../../services/chat_sync_service.dart';
import '../../../state/app_data_store.dart';
import '../../../widgets/glass_route.dart';
import '../../../widgets/top_toast.dart';
import '../../../models/chat_contact.dart';
import 'viewer_share.dart';

/// «Отправить модель в мессенджер»: выбираем собеседника и отправляем ссылку
/// на зеркало модуля (не файл). Получатель откроет модель у себя — в чате это
/// будет блок «3D-модель» с кнопкой «Открыть».
Future<void> shareModelToMessenger(BuildContext context, String modelUrl) async {
  final db = context.read<AppDataStore>().db;
  final auth = ChatAuthService(db);
  final messenger = ScaffoldMessenger.of(context);
  if (!auth.isSignedIn) {
    messenger.showSnackBar(
        SnackBar(content: Text(tr('Войдите в мессенджер — ссылка идёт через него'))));
    return;
  }
  final repo = ChatMessagesRepository(db);
  final contacts = repo.listContacts();
  if (contacts.isEmpty) {
    messenger.showSnackBar(
        SnackBar(content: Text(tr('Нет контактов мессенджера для отправки'))));
    return;
  }
  final contact = await showGlassSheet<ChatContact>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        for (final c in contacts)
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(c.nickname),
            onTap: () => Navigator.pop(ctx, c),
          ),
      ]),
    ),
  );
  if (contact == null || !context.mounted) return;
  try {
    await ChatSyncService(auth, repo)
        .send(contact.id, ViewerShare.encode(modelUrl));
    // Отзыв 19: уведомление поверх всех окон (корневой Overlay), а не SnackBar.
    if (context.mounted) {
      showTopToast(context, tr('Ссылка на модель отправлена'));
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Не удалось отправить: {e}', {'e': '$e'}))));
  }
}
