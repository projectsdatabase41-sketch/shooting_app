import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../logic/copy_text.dart';
import '../widgets/app_backdrop.dart';
import '../widgets/glass_pill.dart';

/// Инструкция по необязательной локальной базе на ПК (Supabase в Docker).
/// Экран только объясняет шаги: сам стек поднимается на компьютере, телефон
/// подключается к нему по LAN/VPN через обычные поля URL/key учётной записи.
class LocalBaseHelpScreen extends StatelessWidget {
  const LocalBaseHelpScreen({super.key});

  static const _startCommands = 'cd D:\\dev\\nexus\\deploy\\local-backend\n'
      '.\\start.ps1\n'
      '# или: supabase start --ignore-health-check';

  static const _schemaCommands = 'cd D:\\dev\\nexus\\deploy\\local-backend\n'
      '.\\apply-personal-schema.ps1';

  Future<void> _copy(BuildContext context, String text, String label) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await copyText(text);
    messenger.showSnackBar(SnackBar(
      content: Text(ok
          ? tr('Скопировано: {what}', {'what': label})
          : tr('Не удалось скопировать — выделите текст вручную')),
    ));
  }

  Widget _codeBlock(BuildContext context, String text, String label) {
    final mono = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(fontFamily: 'monospace', height: 1.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText(text, style: mono),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _copy(context, text, label),
            icon: const Icon(Icons.copy, size: 16),
            label: Text(tr('Копировать')),
          ),
        ),
      ],
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final body = Theme.of(context).textTheme.bodyMedium;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(
          tr('Локальная база на ПК'),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      body: AppBackdrop(
        kind: 'settings',
        child: ListView(
          padding: EdgeInsets.fromLTRB(0, topInset + GlassHeader.height, 0, 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                tr('Необязательный вариант: личная база не в облаке, а на вашем ПК в Docker. Приложение работает с тем же SQL и входом — меняются только адрес и ключ. Сейчас локальная база не подключена; это инструкция на будущее.'),
                style: body,
              ),
            ),
            _section(context, tr('1. Что нужно на ПК'), [
              Text(tr(
                  '• Docker Desktop (запущен).\n• Supabase CLI (команда supabase должна работать в PowerShell).\n• Папка проекта: D:\\dev\\nexus\\deploy\\local-backend.')),
            ]),
            _section(context, tr('2. Запустить базу'), [
              Text(
                  tr('Откройте PowerShell в папке deploy\\local-backend и выполните:'),
                  style: body),
              const SizedBox(height: 8),
              _codeBlock(context, _startCommands, tr('команды запуска')),
              Text(
                tr('Первая загрузка образов занимает время. Если Docker Hub отвечает таймаутом, повторите запуск. Флаг --ignore-health-check не отключает безопасность — он лишь не останавливает стек из-за временно нездорового необязательного контейнера.'),
                style: body,
              ),
            ]),
            _section(context, tr('3. Применить схему Nexus (первый запуск)'), [
              Text(tr('На пустой локальной базе выполните:'), style: body),
              const SizedBox(height: 8),
              _codeBlock(
                  context, _schemaCommands, tr('команды применения SQL')),
              Text(
                tr('Скрипт берёт тот же lib/db/nexus_personal_db.sql, что и для облака. Если база уже создана, установщик откажется работать поверх существующих таблиц: для обновления применяйте только новые SQL-файлы или сначала сделайте supabase db reset (данные удалятся).'),
                style: body,
              ),
            ]),
            _section(context, tr('4. Узнать адрес и ключ'), [
              Text(tr('Выполните в той же папке:'), style: body),
              const SizedBox(height: 6),
              _codeBlock(
                  context, 'supabase status -o env', tr('просмотр ключей')),
              Text(
                tr('Нужны API_URL (по умолчанию http://127.0.0.1:54321) и ANON_KEY. На телефоне 127.0.0.1 указывает на сам телефон, поэтому вместо него укажите адрес ПК в вашей сети, например http://192.168.1.10:54321. ПК и телефон должны быть в одной Wi-Fi/локальной сети или в одном VPN.'),
                style: body,
              ),
            ]),
            _section(context, tr('5. Подключить приложение'), [
              Text(tr(
                  'Настройки → Данные и синхронизация → Учётная запись. Вставьте адрес API_URL и ключ ANON_KEY, сохраните и войдите (или создайте учётную запись). Затем откройте «Проверка базы» — она должна увидеть таблицы и функции.')),
              const SizedBox(height: 6),
              Text(
                tr('Одновременно используйте только одну базу: либо облачный проект, либо ПК. Не запускайте синхронизацию в оба адреса. Перед переключением сделайте экспорт данных. Если ПК выключен, локальная база недоступна: новые записи ждут в очереди на телефоне и уйдут после включения ПК.'),
                style: body,
              ),
            ]),
            _section(context, tr('6. Остановка, копии и безопасность'), [
              Text(
                tr('• Остановить: supabase stop (данные сохраняются в Docker-томе).\n• Полностью удалить тестовые данные: supabase stop --no-backup или supabase db reset.\n• Резервная копия: supabase db dump -f nexus-backup.sql.\n• Не открывайте порт 54321 в интернет. Снаружи дома — только VPN/WireGuard или HTTPS-прокси с аутентификацией.\n• RLS и RPC те же, что в облаке; не отключайте их.'),
                style: body,
              ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                tr('Подробная инструкция для ПК лежит в файле deploy/local-backend/README.md в проекте Nexus PC.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
