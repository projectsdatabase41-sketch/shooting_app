import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../i18n/i18n.dart';
import 'mini_app_bridge.dart';

/// Песочница мини-приложения: WebView, который загружает HTML строкой (без
/// файлов на диске и без сети) и отдаёт `window.Nexus` через обработчик
/// `NexusBridge`. Работает на Android (APK) и iOS; на остальных платформах
/// показывает заглушку.
class MiniAppWebView extends StatefulWidget {
  final String html;
  final Future<Object?> Function(String method, dynamic payload) onBridge;

  const MiniAppWebView({
    super.key,
    required this.html,
    required this.onBridge,
  });

  @override
  State<MiniAppWebView> createState() => _MiniAppWebViewState();
}

bool get _webViewPlatform =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

class _MiniAppWebViewState extends State<MiniAppWebView> {
  double _progress = 0;
  String? _error;

  @override
  Widget build(BuildContext context) {
    if (!_webViewPlatform) {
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
    return Stack(
      children: [
        InAppWebView(
          initialData: InAppWebViewInitialData(
            data: widget.html,
            mimeType: 'text/html',
            encoding: 'utf-8',
            baseUrl: WebUri('https://nexus-miniapp.local/'),
          ),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            // Своё хранилище у мини-приложения — только через мост
            // (ячейка data/таблицы базы), поэтому общий localStorage WebView
            // выключен.
            domStorageEnabled: false,
            databaseEnabled: false,
            allowFileAccess: false,
            allowContentAccess: false,
            allowFileAccessFromFileURLs: false,
            allowUniversalAccessFromFileURLs: false,
            javaScriptCanOpenWindowsAutomatically: false,
            supportMultipleWindows: false,
            mediaPlaybackRequiresUserGesture: true,
            useShouldInterceptRequest: false,
            transparentBackground: false,
            isInspectable: kDebugMode,
          ),
          initialUserScripts: UnmodifiableListView<UserScript>([
            UserScript(
              source: miniAppBridgeShim,
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              forMainFrameOnly: true,
            ),
          ]),
          onWebViewCreated: (controller) {
            controller.addJavaScriptHandler(
              handlerName: 'NexusBridge',
              callback: (args) async {
                if (args.isEmpty) return null;
                final method = '${args[0]}';
                final payload = args.length > 1 ? args[1] : null;
                return await widget.onBridge(method, payload);
              },
            );
          },
          // Внутри мини-приложения переходы между экранами — это JS
          // (показ/скрытие блоков), а не загрузка новых страниц. Любую
          // навигацию WebView наружу отменяем.
          shouldOverrideUrlLoading: (controller, action) async {
            final uri = action.request.url;
            // Наш синтетический origin (первичная загрузка HTML) — можно;
            // всё остальное наружу — отмена.
            if (uri != null && uri.host == 'nexus-miniapp.local') {
              return NavigationActionPolicy.ALLOW;
            }
            return NavigationActionPolicy.CANCEL;
          },
          onProgressChanged: (controller, progress) {
            if (mounted) setState(() => _progress = progress / 100);
          },
          onReceivedError: (controller, request, error) {
            if (mounted) setState(() => _error = error.description);
          },
          onConsoleMessage: (controller, message) {
            if (kDebugMode) {
              debugPrint('[miniapp] ${message.messageLevel}: ${message.message}');
            }
          },
        ),
        if (_progress < 1)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _progress == 0 ? null : _progress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
            ),
          ),
        if (_error != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Material(
              borderRadius: BorderRadius.circular(12),
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  tr('Мини-приложение не открылось: {error}', {'error': _error}),
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
