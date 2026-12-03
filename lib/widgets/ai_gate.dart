import 'package:flutter/widgets.dart';

import '../core/module/module_gate.dart';
import '../services/modules_settings.dart';

/// Включён ли модуль «Ассистент ИИ». Выключен — все кнопки и блоки с ИИ скрыты
/// (везде, где они есть), остаётся ручной режим.
bool aiModuleOn(BuildContext context) =>
    ModuleGate.isOnContext(context, AppModule.assistant);
