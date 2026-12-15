import 'dart:async';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, debugPrint;
import 'package:flutter/material.dart';
import 'package:share_handler/share_handler.dart';

import '../screens/share_destination_screen.dart';
import '../screens/share_to_chat_screen.dart';
import 'local_db_service.dart';

/// Приём файлов из системного меню «Поделиться» (галерея, файлы): приложение
/// Nexus появляется в списке, а выбранные фото и файлы предлагаются к отправке
/// в чат мессенджера. Только Android.
class ShareReceiver {
  ShareReceiver._();

  static StreamSubscription<SharedMedia>? _sub;

  static void start(GlobalKey<NavigatorState> navigatorKey, LocalDbService db) {
    if (kIsWeb || _sub != null) return;
    // Отзыв 19: на Windows у плагина нет реализации — PlatformException и
    // MissingPluginException на EventChannel давали ложные отчёты «прошлый
    // сеанс оборвался». Меню «Поделиться» есть только на Android.
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final handler = ShareHandlerPlatform.instance;
      void handle(SharedMedia? media) {
        final files = <SharedFile>[
          for (final a in media?.attachments ?? const <SharedAttachment?>[])
            if (a != null) SharedFile(a.path, null),
        ];
        if (files.isEmpty) return;
        // Экран открываем после кадра: холодный старт — навигатор ещё строится.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          navigatorKey.currentState?.push(MaterialPageRoute(
            builder: (_) => ShareDestinationScreen(db: db, files: files),
          ));
          // reset тоже асинхронный: ошибки не должны всплывать в отзывы.
          handler.resetInitialSharedMedia().catchError((_) {});
        });
      }

      handler.getInitialSharedMedia().then(handle).catchError((Object e) {
        debugPrint('share_handler: $e');
      });
      _sub = handler.sharedMediaStream.listen(handle, onError: (_) {});
    } catch (e) {
      // платформа без поддержки — просто не принимаем
      debugPrint('share_handler: $e');
    }
  }
}
