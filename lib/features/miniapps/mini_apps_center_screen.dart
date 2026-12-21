import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';
import '../../logic/friendly_error.dart';
import '../../services/local_db_service.dart';
import '../../services/supabase_auth_service.dart';
import '../../widgets/app_backdrop.dart';
import '../../widgets/glass_pill.dart';
import '../../widgets/service_icon_picker.dart';
import 'mini_app_package.dart';
import 'mini_app_screen.dart';
import 'mini_apps_cloud.dart';
import 'mini_apps_installed_store.dart';

/// «Мини-приложения» (отзыв 29: раньше «Настройки мини-приложений»):
/// доступные строки таблицы `miniapps` личной базы Supabase + установленные
/// на устройстве.
///
/// Список обновляется ТОЛЬКО вручную: при открытии экрана и свайпом сверху
/// вниз (pull-to-refresh). Переписанная в базе строка сама телефон не
/// дёргает. «Загрузить» скачивает код отсутствующего мини-приложения,
/// «Обновить» — заменяет код/метаданные, но не ячейку `data` (данные
/// пользователя) и не её `rev`. В меню «Действия» — «Удалить с устройства»
/// (строка в базе и её данные остаются) и «Удалить из базы…» (отзыв 29:
/// не хватало удаления и с устройства, и из базы; строка удаляется из
/// Supabase навсегда вместе с данными, локальная копия тоже убирается).
class MiniAppsCenterScreen extends StatefulWidget {
  final MiniAppsInstalledStore store;
  final LocalDbService db;

  const MiniAppsCenterScreen({
    super.key,
    required this.store,
    required this.db,
  });

  @override
  State<MiniAppsCenterScreen> createState() => _MiniAppsCenterScreenState();
}

class _MiniAppsCenterScreenState extends State<MiniAppsCenterScreen> {
  late MiniAppsCloud _cloud;
  List<MiniAppSummary> _catalog = const [];
  bool _loading = false;
  bool _loadedOnce = false;
  String? _error;

  /// Таблицы `miniapps` ещё нет в личной базе (SQL miniapps.sql не применён) —
  /// отзыв 28 №6: показываем подсказку, а не ошибку 404/PGRST205.
  bool _tableMissing = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _cloud = MiniAppsCloud(SupabaseAuthService(widget.db));
    widget.store.addListener(_onLocalChanged);
    _refresh();
  }

  @override
  void dispose() {
    widget.store.removeListener(_onLocalChanged);
    super.dispose();
  }

  void _onLocalChanged() {
    if (mounted) setState(() {});
  }

  bool get _signedIn => _cloud.available;

  Future<void> _refresh() async {
    if (!_signedIn) {
      if (mounted) {
        setState(() {
          _catalog = const [];
          _error = null;
          _tableMissing = false;
          _loadedOnce = true;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final list = await _cloud.fetchCatalog();
      if (mounted) {
        setState(() {
          _catalog = list;
          _error = null;
          // Отзыв 28 №6: таблицы miniapps ещё нет — fetchCatalog вернул пустой
          // список и флаг, показываем подсказку вместо ошибки 404/PGRST205.
          _tableMissing = _cloud.tableMissing;
          _loadedOnce = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _tableMissing = false;
          _loadedOnce = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _download(MiniAppSummary item, {bool openAfter = false}) async {
    if (_busy.contains(item.id)) return;
    final wasInstalled = widget.store.byId(item.id) != null;
    setState(() => _busy.add(item.id));
    try {
      final pkg = await _cloud.fetchPackage(item.id);
      widget.store.install(pkg);
      if (!mounted) return;
      if (openAfter) {
        _open(item.id);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(wasInstalled
              ? tr('Обновлено: {name}', {'name': pkg.title})
              : tr('Загружено: {name}', {'name': pkg.title})),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  void _open(String id) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MiniAppScreen(
        appId: id,
        store: widget.store,
        db: widget.db,
      ),
    ));
  }

  Future<void> _confirmDelete(MiniAppPackage app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить мини-приложение?')),
        content: Text(tr(
            '«{name}» пропадёт с устройства и с главного экрана. Строка в базе и её данные останутся — при следующей загрузке мини-приложение вернётся.',
            {'name': app.title})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Отмена'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok == true) widget.store.delete(app.id);
  }

  /// Удалить мини-приложение ИЗ БАЗЫ (отзыв 29: «не хватает удаления и с
  /// устройства и с базы»): строка public.miniapps удаляется навсегда вместе
  /// с её data; локальная копия, если была, тоже убирается с устройства.
  Future<void> _confirmDeleteFromBase(MiniAppSummary item) async {
    if (_busy.contains(item.id)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить из базы?')),
        content: Text(tr(
            '«{name}» будет удалено из вашей личной базы навсегда вместе с его данными (data). Если оно установлено, пропадёт и с устройства. Отменить это нельзя.',
            {'name': item.title})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Отмена'))),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Удалить из базы'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy.add(item.id));
    try {
      await _cloud.deleteApp(item.id);
      if (!mounted) return;
      if (widget.store.byId(item.id) != null) widget.store.delete(item.id);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Удалено из базы: {name}', {'name': item.title})),
      ));
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  IconData _iconFor(String icon) =>
      icon.isEmpty ? Icons.widgets_outlined : iconForService(icon);

  @override
  Widget build(BuildContext context) {
    final installed = {for (final a in widget.store.list()) a.id: a};
    final catalogIds = {for (final c in _catalog) c.id};
    final localOnly = [
      for (final a in installed.values)
        if (!catalogIds.contains(a.id)) a
    ];

    final children = <Widget>[];

    if (_loading && _catalog.isEmpty) {
      children.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ));
    }

    if (!_signedIn) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(tr('Нет входа в личную базу')),
            subtitle: Text(tr(
                'Настройки → Данные и синхронизация → Учётная запись. Пока показаны только мини-приложения, установленные на устройстве.')),
          ),
        ),
      ));
    }

    if (_error != null) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Card(
          child: ListTile(
            leading: Icon(Icons.cloud_off_outlined,
                color: Theme.of(context).colorScheme.error),
            title: Text(tr('Не удалось обновить список')),
            subtitle: Text(_error!),
            trailing: TextButton(
              onPressed: _loading ? null : _refresh,
              child: Text(tr('Повторить')),
            ),
          ),
        ),
      ));
    }

    if (_tableMissing) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.storage_outlined),
            title: Text(tr('Таблица мини-приложений ещё не создана')),
            subtitle: Text(tr(
                'Выполните SQL-файл sql/miniapps.sql в SQL Editor вашей личной базы Supabase (или попросите ИИ применить его) — после этого список появится. Установленные мини-приложения работают и без неё.')),
          ),
        ),
      ));
    }

    if (_signedIn && _loadedOnce && _error == null && !_tableMissing && _catalog.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: Text(tr('В базе пока нет мини-приложений')),
            subtitle: Text(tr(
                'Попросите ИИ создать строку в таблице miniapps вашей личной базы (описание таблицы — в table_docs) и обновите список свайпом вниз. '
                'Если строки уже есть, но список пуст — проверьте, что у них owner_id равен вашему id из auth.users: чужие owner_id RLS скрывает.')),
          ),
        ),
      ));
    }

    for (final item in _catalog) {
      final local = installed[item.id];
      // Обновление — не только новый код: права (permissions) тоже часть
      // строки. Если пользователь/ИИ добавил mini-app права (mic, sensors,
      // hosts, …) без правки HTML, установленная копия всё равно должна
      // предложить обновиться — иначе мост откажет «Нет разрешения».
      final hasUpdate = local != null && miniAppNeedsUpdate(local, item);
      final busy = _busy.contains(item.id);
      final status = local == null
          ? tr('не установлено')
          : hasUpdate
              ? tr('есть обновление')
              : tr('установлено');
      children.add(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Card(
          child: ListTile(
            leading: Icon(_iconFor(item.icon)),
            title: Text(item.title),
            subtitle: Text('v${item.version} · $status'),
            onTap: busy
                ? null
                : local == null
                    ? () => _download(item, openAfter: true)
                    : () => _open(item.id),
            trailing: busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : local == null
                    ? FilledButton.tonal(
                        onPressed: () => _download(item),
                        child: Text(tr('Загрузить')),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasUpdate)
                            FilledButton.tonal(
                              onPressed: () => _download(item),
                              child: Text(tr('Обновить')),
                            ),
                          PopupMenuButton<String>(
                            tooltip: tr('Действия'),
                            onSelected: (v) {
                              if (v == 'update') _download(item);
                              if (v == 'delete') _confirmDelete(local);
                              if (v == 'deleteCloud') _confirmDeleteFromBase(item);
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                  value: 'update',
                                  child: Text(tr('Переустановить из базы'))),
                              PopupMenuItem(
                                  value: 'delete',
                                  child: Text(tr('Удалить с устройства'))),
                              // Отзыв 29: удаление и с устройства, и из базы.
                              PopupMenuItem(
                                  value: 'deleteCloud',
                                  child: Text(tr('Удалить из базы…'))),
                            ],
                          ),
                        ],
                      ),
          ),
        ),
      ));
    }

    if (localOnly.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(tr('На устройстве'), style: Theme.of(context).textTheme.titleSmall),
      ));
      for (final app in localOnly) {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Card(
            child: ListTile(
              leading: Icon(_iconFor(app.icon)),
              title: Text(app.title),
              subtitle: Text(tr('v{version} · установлено, в списке базы не найдено',
                  {'version': app.version})),
              onTap: () => _open(app.id),
              trailing: PopupMenuButton<String>(
                tooltip: tr('Действия'),
                onSelected: (v) {
                  if (v == 'delete') _confirmDelete(app);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'delete',
                      child: Text(tr('Удалить с устройства'))),
                ],
              ),
            ),
          ),
        ));
      }
    }

    children.add(const SizedBox(height: 32));

    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(
          tr('Мини-приложения'),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
                0, topInset + GlassHeader.height + 8, 0, 16),
            children: children,
          ),
        ),
      ),
    );
  }
}
