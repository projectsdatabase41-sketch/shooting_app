import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import 'mini_app_partner.dart';

/// Opens the partner connections manager from mini-app settings.
///
/// Buyer side: paste a `nexus-partner:` code, see/remove imported links.
/// Provider side: issue a scoped grant and produce a link code for a buyer
/// app.  Tokens are stored only in the local SQLite vault; the page itself
/// never receives a provider database session.
Future<void> showPartnerConnectionsDialog(
  BuildContext context,
  LocalDbService db,
) =>
    showDialog<void>(
      context: context,
      builder: (_) => _PartnerConnectionsDialog(db: db),
    );

class _PartnerConnectionsDialog extends StatefulWidget {
  final LocalDbService db;
  const _PartnerConnectionsDialog({required this.db});

  @override
  State<_PartnerConnectionsDialog> createState() =>
      _PartnerConnectionsDialogState();
}

class _PartnerConnectionsDialogState extends State<_PartnerConnectionsDialog> {
  late final MiniAppPartnerVault _vault = MiniAppPartnerVault(widget.db);
  final _import = TextEditingController();
  final _providerAppId = TextEditingController();
  final _partnerAppId = TextEditingController();
  final _title = TextEditingController();
  final _label = TextEditingController();
  final _scopes = TextEditingController(text: 'catalog');
  String _issuedCode = '';
  bool _busy = false;

  @override
  void dispose() {
    _import.dispose();
    _providerAppId.dispose();
    _partnerAppId.dispose();
    _title.dispose();
    _label.dispose();
    _scopes.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _importCode() {
    final link = _vault.importCode(_import.text);
    if (link == null) {
      _say('Некорректный код подключения');
      return;
    }
    _import.clear();
    setState(() {});
    _say(
        'Подключение сохранено: ${link.title.isEmpty ? link.providerAppId : link.title}');
  }

  Future<void> _issue() async {
    if (_busy) return;
    final providerId = _providerAppId.text.trim();
    final buyerId = _partnerAppId.text.trim();
    if (providerId.length < 4 || buyerId.length < 4) {
      _say(
          'Укажите id приложения поставщика и id/метку клиентского приложения');
      return;
    }
    final scopes = _scopes.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    setState(() => _busy = true);
    try {
      final personal = SupabaseAuthService(widget.db);
      final admin = MiniAppPartnerAdmin(personal);
      final token = await admin.issueGrant(
        partnerAppId: buyerId,
        label: _label.text.trim(),
        scopes: scopes.isEmpty ? const ['catalog'] : scopes,
      );
      final link = admin.linkFor(
        providerAppId: providerId,
        title: _title.text.trim().isEmpty ? providerId : _title.text.trim(),
        token: token,
        scopes: scopes.isEmpty ? const ['catalog'] : scopes,
        label: _label.text.trim(),
      );
      if (!link.isValid) {
        throw Exception(
            'Личная база должна быть https-адресом; проверьте подключение');
      }
      setState(() {
        _issuedCode = link.encodeCode();
        _busy = false;
      });
    } catch (e) {
      setState(() => _busy = false);
      _say('$e');
    }
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _issuedCode));
    _say('Код подключения скопирован');
  }

  @override
  Widget build(BuildContext context) {
    final links = _vault.list();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Партнёрские подключения',
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                'Поставщик выдаёт код приложению покупателя; в HTML попадают только id подключения и вызовы RPC, токен остаётся в vault хоста.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (links.isEmpty)
                const Text('Импортированных подключений пока нет')
              else
                for (final l in links)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.handshake_outlined),
                    title: Text(l.title.isEmpty ? l.providerAppId : l.title),
                    subtitle:
                        Text('${l.providerAppId} · ${l.scopes.join(', ')}'),
                    trailing: IconButton(
                      tooltip: 'Удалить подключение',
                      onPressed: () {
                        _vault.remove(l.providerAppId);
                        setState(() {});
                      },
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
              const Divider(height: 24),
              Text('Импорт кода покупателем',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _import,
                      decoration: const InputDecoration(
                        labelText: 'Код nexus-partner:…',
                        isDense: true,
                      ),
                      minLines: 1,
                      maxLines: 3,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _importCode,
                    child: const Text('Подключить'),
                  ),
                ],
              ),
              const Divider(height: 24),
              Text('Выдать код (приложение поставщика)',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              TextField(
                controller: _providerAppId,
                decoration: const InputDecoration(
                  labelText: 'id приложения поставщика',
                  hintText: 'shop-provider',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _partnerAppId,
                decoration: const InputDecoration(
                  labelText: 'id/метка клиентского приложения (grant)',
                  hintText: 'buyer-cart',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'Название витрины',
                  hintText: '3D Print Shop',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _label,
                decoration: const InputDecoration(
                  labelText: 'Подпись клиента (необязательно)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _scopes,
                decoration: const InputDecoration(
                  labelText: 'Scopes через запятую',
                  hintText: 'catalog, quote',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _issue,
                    icon: const Icon(Icons.link),
                    label: const Text('Выдать код'),
                  ),
                  if (_issuedCode.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _copyCode,
                      icon: const Icon(Icons.copy),
                      label: const Text('Копировать код'),
                    ),
                  ],
                ],
              ),
              if (_issuedCode.isNotEmpty) ...[
                const SizedBox(height: 8),
                SelectableText(
                  _issuedCode,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Код содержит токен. Передавайте его только тому приложению, которому доверяете; для отзыва используйте повторную выдачу или удаление подключения покупателем.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
