import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';
import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import 'mini_app_bridge.dart';
import 'mini_app_webview.dart';
import 'mini_apps_cloud.dart';
import 'mini_apps_installed_store.dart';

/// Запуск установленного мини-приложения: берёт локальную копию кода,
/// подставляет тему приложения и отдаёт HTML в песочницу WebView с мостом
/// `window.Nexus`.
class MiniAppScreen extends StatefulWidget {
  final String appId;
  final MiniAppsInstalledStore store;
  final LocalDbService db;

  const MiniAppScreen({
    super.key,
    required this.appId,
    required this.store,
    required this.db,
  });

  @override
  State<MiniAppScreen> createState() => _MiniAppScreenState();
}

class _MiniAppScreenState extends State<MiniAppScreen> {
  MiniAppBridgeHost? _host;
  String? _html;
  String? _title;
  bool _missing = false;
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
    _prepare();
  }

  void _prepare() {
    final app = widget.store.byId(widget.appId);
    if (app == null) {
      _missing = true;
      return;
    }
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
    _host = MiniAppBridgeHost(
      store: widget.store,
      cloud: MiniAppsCloud(SupabaseAuthService(widget.db)),
      appId: widget.appId,
      theme: {...colors, 'radius': '16px'},
      onToast: (msg) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      },
      onClose: () {
        if (!mounted) return;
        Navigator.of(context).maybePop();
      },
    );
    _title = app.title;
    _html = buildMiniAppDocument(app.code, vars);
  }

  @override
  void dispose() {
    // Закрытие мини-приложения: датчики/микрофон останавливаются, временные
    // файлы из Storage удаляются (хост делает это в фоне).
    _host?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title ?? tr('Мини-приложение')),
      ),
      body: _missing || _html == null || _host == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr('Мини-приложение не установлено. Откройте «Мини-приложения» (Настройки → Мини-приложения) и загрузите его.'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : MiniAppWebView(html: _html!, onBridge: _host!.handle),
    );
  }
}
