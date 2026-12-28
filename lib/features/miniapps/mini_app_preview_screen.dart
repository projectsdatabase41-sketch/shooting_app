import 'dart:convert';

import 'package:flutter/material.dart';

import 'mini_app_bridge.dart';
import 'mini_app_library.dart';
import 'mini_app_webview.dart';

/// Bridge used only inside the catalog preview.
///
/// It exposes session-local own state (`getApp`, `loadState`, `saveState`,
/// `pullState`, `theme`, `toast`, `close`) and rejects everything else:
/// no database, no `Nexus.select/insert/update/rpc/fetch`, no files,
/// microphone, sensors or network.  State disappears when the screen closes.
class MiniAppPreviewBridge {
  final MiniAppLibraryItem item;
  final void Function(String message)? onToast;
  final void Function()? onClose;

  final Map<String, dynamic> _data = <String, dynamic>{};
  int _rev = 1;
  Map<String, String> theme = const {};

  MiniAppPreviewBridge({
    required this.item,
    this.onToast,
    this.onClose,
  });

  Map<String, dynamic> get data => Map<String, dynamic>.unmodifiable(_data);
  int get rev => _rev;

  Future<Object?> handle(String method, dynamic payload) async {
    final args = <String, dynamic>{
      if (payload is Map)
        for (final e in payload.entries) '${e.key}': e.value
    };
    try {
      switch (method) {
        case 'getApp':
          return {
            'id': 'preview:${item.listingId}',
            'title': item.title,
            'version': item.version,
          };
        case 'loadState':
        case 'pullState':
          return {
            'data': _data,
            'rev': _rev,
            'pending': false,
          };
        case 'saveState':
          final raw = args['data'];
          if (raw is! Map) {
            return {'__bridgeError': 'saveState: data должен быть объектом'};
          }
          final data =
              Map<String, dynamic>.from(jsonDecode(jsonEncode(raw)) as Map);
          _data
            ..clear()
            ..addAll(data);
          _rev += 1;
          return {'ok': true, 'rev': _rev, 'pending': false};
        case 'theme':
          return {'theme': theme};
        case 'toast':
          final msg = '${args['message'] ?? ''}'.trim();
          if (msg.isNotEmpty) onToast?.call(msg);
          return {'ok': true};
        case 'close':
          onClose?.call();
          return {'ok': true};
        default:
          return {
            '__bridgeError':
                'Предпросмотр: доступны только собственные данные приложения (без сети, таблиц и файлов)'
          };
      }
    } catch (e) {
      return {'__bridgeError': '$e'};
    }
  }
}

/// Interactive catalog preview: same HTML sandbox and theme variables as an
/// installed app, but only session-local own state is available.
class MiniAppPreviewScreen extends StatefulWidget {
  final MiniAppLibraryItem item;

  const MiniAppPreviewScreen({super.key, required this.item});

  @override
  State<MiniAppPreviewScreen> createState() => _MiniAppPreviewScreenState();
}

class _MiniAppPreviewScreenState extends State<MiniAppPreviewScreen> {
  MiniAppPreviewBridge? _host;
  String? _html;
  bool _prepared = false;

  static String _hex(Color c) {
    final v = c.toARGB32() & 0xFFFFFF;
    return '#${v.toRadixString(16).padLeft(6, '0')}';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_prepared) return;
    _prepared = true;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final colors = <String, String>{
      'bg': _hex(theme.scaffoldBackgroundColor),
      'surface': _hex(cs.surface),
      'surface2': _hex(cs.surfaceContainerHigh),
      'text': _hex(cs.onSurface),
      'muted': _hex(cs.onSurfaceVariant),
      'primary': _hex(cs.primary),
      'onPrimary': _hex(cs.onPrimary),
      'border': _hex(cs.outlineVariant),
      'error': _hex(cs.error),
    };
    final bridge = MiniAppPreviewBridge(
      item: widget.item,
      onToast: (msg) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(msg)));
        }
      },
      onClose: () {
        if (mounted) Navigator.of(context).maybePop();
      },
    )..theme = {...colors, 'radius': '16px'};
    _host = bridge;
    final vars = miniAppCssVars(
      background: colors['bg']!,
      surface: colors['surface']!,
      surface2: colors['surface2']!,
      text: colors['text']!,
      muted: colors['muted']!,
      primary: colors['primary']!,
      onPrimary: colors['onPrimary']!,
      border: colors['border']!,
      error: colors['error']!,
    );
    _html = buildMiniAppDocument(widget.item.code, vars);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.title)),
      body: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.visibility_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Предпросмотр: данные не сохраняются, сеть и таблицы отключены',
                      style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _html == null || _host == null
                ? const Center(child: Text('Нет кода для предпросмотра'))
                : MiniAppWebView(html: _html!, onBridge: _host!.handle),
          ),
        ],
      ),
    );
  }
}
