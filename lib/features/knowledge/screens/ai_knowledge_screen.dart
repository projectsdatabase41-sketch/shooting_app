import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/module/module_gate.dart';
import '../../../i18n/i18n.dart';
import '../../../services/modules_settings.dart';
import '../../../services/supabase_auth_service.dart';
import '../../../state/app_data_store.dart';
import '../../../widgets/app_backdrop.dart';
import '../../../widgets/glass_pill.dart';
import '../services/knowledge_ingest.dart';

/// «База знаний ИИ»: загрузка PDF/DOCX в Supabase и список документов.
/// После загрузки ассистент сможет искать по фрагментам (RAG, FTS).
class AiKnowledgeScreen extends StatefulWidget {
  const AiKnowledgeScreen({super.key});

  @override
  State<AiKnowledgeScreen> createState() => _AiKnowledgeScreenState();
}

class _AiKnowledgeScreenState extends State<AiKnowledgeScreen> {
  late final KnowledgeIngest _ingest;
  late final SupabaseAuthService _auth;
  List<KnowledgeDoc> _docs = const [];
  bool _busy = false;
  String? _error;
  String? _status;

  @override
  void initState() {
    super.initState();
    final db = context.read<AppDataStore>().db;
    _auth = SupabaseAuthService(db);
    _ingest = KnowledgeIngest(_auth, db: db);
    _reload();
  }

  Future<void> _reload() async {
    final docs = await _ingest.list();
    if (!mounted) return;
    setState(() => _docs = docs);
  }

  Future<void> _upload() async {
    final picked = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: ['pdf', 'docx'],
    );
    final file = picked?.files.first;
    if (file == null || file.bytes == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = tr('Извлекаю текст и режу на фрагменты…');
    });
    try {
      final doc = await _ingest.upload(fileName: file.name, bytes: file.bytes!);
      if (!mounted) return;
      setState(() {
        _status = tr('Документ добавлен: {n} фрагментов подготовлено.', {
          'n': '—',
        });
        _docs = [doc, ..._docs];
      });
      await _reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Документ добавлен в базу знаний'))));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(KnowledgeDoc d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Удалить документ?')),
        content: Text(d.title),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok != true) return;
    await _ingest.delete(d.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ModuleGuard(
      module: AppModule.assistant,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassHeader(
          title: Text(tr('База знаний ИИ'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          actions: [
            IconButton(
              tooltip: tr('Загрузить документ'),
              icon: const Icon(Icons.upload_file),
              onPressed: _busy ? null : _upload,
            ),
          ],
        ),
        body: AppBackdrop(
          kind: 'settings',
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                16, MediaQuery.paddingOf(context).top + GlassHeader.height + 8, 16, 24),
            children: [
              Text(
                tr('Загрузите PDF или DOCX — приложение разберёт текст, нарежет на фрагменты и сохранит в вашей базе Supabase. Ассистент будет искать по ним ответы.'),
                style: theme.textTheme.bodySmall,
              ),
              if (!_auth.isSignedIn) ...[
                const SizedBox(height: 8),
                Text(tr('Нужно подключение к личной базе Supabase (Настройки → Данные).'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error)),
              ],
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
              if (_status != null) ...[
                const SizedBox(height: 8),
                Text(_status!, style: theme.textTheme.bodySmall),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error)),
                Text(
                  tr('Если таблиц нет — примените SQL из docs/sql/2026-12-02-knowledge-rag.sql в вашей базе.'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              if (_docs.isEmpty)
                Text(tr('Документов пока нет.'), style: theme.textTheme.bodyMedium)
              else
                for (final d in _docs)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(d.fileName ?? ''),
                      trailing: IconButton(
                        tooltip: tr('Удалить'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(d),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
