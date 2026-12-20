import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';

/// Веб-версия песочницы: WebView-мост доступен только в APK.
class MiniAppWebView extends StatelessWidget {
  final String html;
  final Future<Object?> Function(String method, dynamic payload) onBridge;

  const MiniAppWebView({
    super.key,
    required this.html,
    required this.onBridge,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          tr('Мини-приложения открываются на смартфоне (Android).'),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
