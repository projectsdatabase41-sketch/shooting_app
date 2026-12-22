import 'package:flutter/material.dart';

import '../widgets/home_tabs_bar.dart';

/// Все известные вкладки главного экрана, отдельно для каждого режима —
/// id хранится в настройках (`HomeTabsViewModel`), порядок здесь — это
/// порядок ПО УМОЛЧАНИЮ, до первой правки пользователем.
///
/// "Тренировка" и "Настройки" нельзя скрыть: без "Тренировки" негде записывать
/// выстрелы идущей тренировки (плитка открывает запущенную, а без запущенной
/// — список упражнений), а без "Настроек" скрытые вкладки стало бы
/// неоткуда вернуть (см. `SettingsModulesScreen`).
// Режимов «спортсмен / тренер» больше нет: есть набор рабочих пространств
// (вкладок), каждое принадлежит модулю; пользователь включает модули и
// расставляет их по приоритету в «Модулях». Показ вкладки определяется
// её модулем (см. `HomeShell`).
//
// 'trainings' не отдельная вкладка: «Упражнения» и «Тренировки» объединены
// в одну плитку.
const allTabIds = [
  'exercises', // модуль «Тренировки»
  'statistics', // подстраивается под роли: свои / спортсменов / оба
  'tasks', // подстраивается под роли
  'athletes', // модуль «Спортсмены»
  'assistant', // модуль «ИИ Ассистент», подстраивается под роли
  'inbox', // «Записи»: бардак как есть, ИИ раскладывает по пространствам
  'notes', // модуль «Заметки»
  'finals', // модуль «Финалы» (режим разработчика)
  'messenger', // модуль «Мессенджер»
  'drive', // модуль «Google Диск»
  'viewer', // модуль «3D-модели» (просмотр STEP/GLB)
  'news', // модуль «Новости»
  'pdf', // модуль «PDF-инструменты»
 // модуль «Сервисы»: подключение своих серверов/ИИ
  'health', // обзор пространства «Здоровье»
  'fitness', // модуль «Здоровье · нагрузка»
  'nutrition', // модуль «Питание · калории»
  'medical', // модуль «Медкарта»
  'settings',
  'homepc', // «Домашний ПК»: подключение к Nexus на ПК, чаты-задания
];

/// Нельзя скрыть: без «Настроек» вкладки неоткуда вернуть.
const unhidableTabs = {'settings'};

/// Вкладки, работающие с данными подключённых спортсменов (контекст «тренер»).
const coachTabSet = {'athletes'};

/// Префикс id вкладки сервиса в `HomeTabsViewModel.allIds` — плитки
/// сервисов (`SettingsServicesScreen`) добавляются/убираются во время
/// работы приложения, поэтому их id не входят в списки выше, а
/// домешиваются к ним по этому префиксу (см. `HomeShell._onServicesChanged`).
const serviceTabPrefix = 'service_';

/// Префикс id вкладки мини-приложения (HTML-строка `miniapps`) на главном
/// экране: плитки появляются, когда мини-приложение установлено из
/// «Настроек мини-приложений», и исчезают при удалении с устройства.
const miniAppTabPrefix = 'miniapp_';

const Map<String, HomeTabSpec> homeTabSpecs = {
  'exercises':
      HomeTabSpec(icon: Icons.gps_fixed, label: /*tr*/ 'Стрельба'),
  'statistics': HomeTabSpec(icon: Icons.bar_chart, label: /*tr*/ 'Статистика'),
  'tasks':
      HomeTabSpec(icon: Icons.assignment_outlined, label: /*tr*/ 'Задания'),
  'athletes':
      HomeTabSpec(icon: Icons.groups_outlined, label: /*tr*/ 'Спортсмены'),
  'assistant':
      HomeTabSpec(icon: Icons.auto_awesome_outlined, label: /*tr*/ 'Ассистент'),
  'inbox': HomeTabSpec(icon: Icons.inbox_outlined, label: /*tr*/ 'Записи'),
  'notes':
      HomeTabSpec(icon: Icons.sticky_note_2_outlined, label: /*tr*/ 'Заметки'),
  'finals':
      HomeTabSpec(icon: Icons.emoji_events_outlined, label: /*tr*/ 'Финалы'),
  'messenger':
      HomeTabSpec(icon: Icons.forum_outlined, label: /*tr*/ 'Мессенджер'),
  'drive':
      HomeTabSpec(icon: Icons.cloud_outlined, label: /*tr*/ 'Google Диск'),
  'viewer':
      HomeTabSpec(icon: Icons.view_in_ar_outlined, label: /*tr*/ '3D-модели'),
  'news': HomeTabSpec(icon: Icons.newspaper_outlined, label: /*tr*/ 'Новости'),
  'pdf': HomeTabSpec(
      icon: Icons.picture_as_pdf_outlined, label: /*tr*/ 'PDF-инструменты'),
  // Отзыв 14 («невидимая кнопка»): 'services' есть в allTabIds и открывает
  // экран сервисов, но описания не было — плитка рисовалась пустой, а её
  // ячейка принимала перетаскивание. Теперь у неё есть значок и подпись.
  'services': HomeTabSpec(
      icon: Icons.widgets_outlined, label: /*tr*/ 'Сервисы'),
  'homepc': HomeTabSpec(
      icon: Icons.computer_outlined, label: /*tr*/ 'Домашний ПК'),
  'health': HomeTabSpec(
      icon: Icons.monitor_heart_outlined, label: /*tr*/ 'Здоровье'),
  'medical': HomeTabSpec(
      icon: Icons.medical_information_outlined, label: /*tr*/ 'Медкарта'),
  'nutrition': HomeTabSpec(
      icon: Icons.restaurant_outlined, label: /*tr*/ 'Питание'),
  'fitness': HomeTabSpec(
      icon: Icons.monitor_heart_outlined, label: /*tr*/ 'Здоровье'),
  'settings':
      HomeTabSpec(icon: Icons.settings_outlined, label: /*tr*/ 'Настройки'),
};
