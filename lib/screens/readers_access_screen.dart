import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../i18n/i18n.dart';
import '../services/supabase_auth_service.dart';
import '../state/app_data_store.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// «Доступ читателям»: спортсмен выдаёт тренеру или врачу временный токен,
/// который пускает только к разрешённым данным (документ
/// `docs/access-contract-2026-12-13.md`, SQL `docs/sql/2026-12-13-readers-contract.sql`).
///
/// Токен показывается один раз — в базе лежит только его хеш. Отзыв действует
/// сразу: функция чтения проверяет `revoked_at` на каждом вызове.
class ReadersAccessScreen extends StatefulWidget {
  const ReadersAccessScreen({super.key});

  @override
  State<ReadersAccessScreen> createState() => _ReadersAccessScreenState();
}

class _ReadersAccessScreenState extends State<ReadersAccessScreen> {
  late SupabaseAuthService _auth;
  List<dynamic> _readers = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _auth = SupabaseAuthService(context.read<AppDataStore>().db);
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    if (_auth.url.isEmpty) {
      setState(() {
        _loading = false;
        _error = tr('Личная база не подключена: настройте её в «Данные и синхронизация»');
      });
      return;
    }
    try {
      final rows = await _auth.rest(
          'GET', 'readers?select=id,kind,label,expires_at,revoked_at&order=created_at.desc');
      if (!mounted) return;
      setState(() {
        _readers = rows as List<dynamic>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  /// Скоупы по умолчанию: тренер видит стрельбу, врач — здоровье.
  static const _presets = <String, ({String space, String tables})>{
    'coach': (space: 'shooting', tables: 'sessions, series, exercises'),
    'doctor': (
      space: 'health',
      tables: 'medical_records, self_reports, nutrition_meals, fitness_workouts'
    ),
    'other': (space: 'shooting', tables: 'sessions'),
  };

  Future<void> _create() async {
    final label = TextEditingController();
    final tables = TextEditingController(text: _presets['coach']!.tables);
    var kind = 'coach';
    var days = 90;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(tr('Новый читатель')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: label,
                decoration: InputDecoration(labelText: tr('Кому (имя)'))),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: kind,
              decoration: InputDecoration(labelText: tr('Роль')),
              items: [
                DropdownMenuItem(value: 'coach', child: Text(tr('Тренер'))),
                DropdownMenuItem(value: 'doctor', child: Text(tr('Врач'))),
                DropdownMenuItem(value: 'other', child: Text(tr('Другое'))),
              ],
              onChanged: (v) => setS(() {
                kind = v ?? 'coach';
                tables.text = _presets[kind]!.tables;
              }),
            ),
            const SizedBox(height: 8),
            TextField(
                controller: tables,
                decoration: InputDecoration(
                    labelText: tr('Таблицы'), helperText: tr('через запятую'))),
            const SizedBox(height: 8),
            Row(children: [
              Text(tr('Срок, дней')),
              Expanded(
                child: Slider(
                  min: 1,
                  max: 365,
                  divisions: 12,
                  value: days.toDouble(),
                  label: '$days',
                  onChanged: (v) => setS(() => days = v.round()),
                ),
              ),
            ]),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Отмена'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Создать'))),
          ],
        ),
      ),
    );
    if (ok != true || label.text.trim().isEmpty) return;

    // Токен: 32 случайных байта, в базу уходит только sha256.
    final raw = const Uuid().v4() + const Uuid().v4();
    final token = 'nxs_r_${base64Url.encode(utf8.encode(raw)).replaceAll('=', '')}';
    final hash = sha256.convert(utf8.encode(token)).toString();
    final id = const Uuid().v4();
    final expires = DateTime.now().toUtc().add(Duration(days: days));
    final list = [
      for (final t in tables.text.split(','))
        if (t.trim().isNotEmpty) t.trim()
    ];
    try {
      await _auth.rest('POST', 'readers', body: {
        'id': id,
        'kind': kind,
        'label': label.text.trim(),
        'token_hash': hash,
        'expires_at': expires.toIso8601String(),
      });
      await _auth.rest('POST', 'contracts', body: {
        'reader_id': id,
        'space': _presets[kind]!.space,
        'tables': list,
        'period_days': 90,
        'instructions': '',
      });
      if (!mounted) return;
      await _showToken(token);
      _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Не удалось создать: {e}', {'e': '$e'}))));
    }
  }

  Future<void> _showToken(String token) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Токен читателя')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Показываем один раз — в базе лежит только хеш.'),
              style: Theme.of(ctx).textTheme.bodySmall),
          const SizedBox(height: 8),
          SelectableText(token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(tr('Скопировать')),
          ),
        ],
      ),
    );
  }

  Future<void> _revoke(String id) async {
    try {
      await _auth.rest('PATCH', 'readers?id=eq.$id',
          body: {'revoked_at': DateTime.now().toUtc().toIso8601String()});
      _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Не удалось отозвать: {e}', {'e': '$e'}))));
    }
  }

  String _kindTitle(String k) => switch (k) {
        'coach' => tr('Тренер'),
        'doctor' => tr('Врач'),
        _ => tr('Другое'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(tr('Доступ читателям'), style: theme.textTheme.titleMedium),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(
                    16, topInset + GlassHeader.height + 12, 16, 32),
                children: [
                  Text(
                    tr('Выдайте временный токен тренеру или врачу: он открывает '
                        'только разрешённые данные и отзывается в один клик.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!, style: theme.textTheme.bodySmall),
                      ),
                    ),
                  if (_readers.isEmpty && _error == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(tr('Пока никому не выдан доступ'),
                          style: theme.textTheme.bodySmall),
                    ),
                  for (final r in _readers)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                            r['kind'] == 'doctor'
                                ? Icons.medical_information_outlined
                                : Icons.sports_outlined,
                            color: cs.primary),
                        title: Text('${r['label']}'),
                        subtitle: Text(
                            '${_kindTitle('${r['kind']}')} · ${r['revoked_at'] != null ? tr('отозван') : tr('до {d}', {'d': '${r['expires_at']}'.split('T').first})}'),
                        trailing: r['revoked_at'] != null
                            ? null
                            : IconButton(
                                tooltip: tr('Отозвать'),
                                icon: const Icon(Icons.block),
                                onPressed: () => _revoke('${r['id']}'),
                              ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _create,
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(tr('Выдать доступ')),
                  ),
                ],
              ),
      ),
    );
  }
}
