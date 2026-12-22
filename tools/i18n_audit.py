#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Аудит переводов Nexus.

Ищет без чтения кода глазами:
 1) ключи tr('...') из lib/**, которых нет в i18n/<lang>.json;
 2) подозрительные русские строки в UI (Text('...'), labelText:, hintText:,
    title:, subtitle:), не обёрнутые в tr().

Запуск:  python tools/i18n_audit.py [--lang uk] [--limit 40] [--only 1|2]
Выход: 0 — чисто, 1 — есть находки.
"""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding='utf-8')
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB = os.path.join(ROOT, 'lib')
I18N = os.path.join(ROOT, 'i18n')

# Dart-литерал (одиночные/двойные кавычки, с экранированиями)
STR_RE = re.compile(r"'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\"", re.S)
# tr('...' '...') — соседние литералы склеиваются, в т.ч. через перенос строки
TR_RE = re.compile(
    r"\btr\(\s*((?:(?:'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\")\s*)+)", re.S
)


def tr_key(literals_src):
    """Склеить соседние Dart-литералы из аргумента tr()."""
    parts = []
    for m in STR_RE.finditer(literals_src):
        s = m.group(0)
        parts.append(dart_string(s[1:-1]))
    return ''.join(parts)
# строки не должны быть ключами-аргументами tr(); ищем «голые» русские литералы
CYR = re.compile(r'[А-Яа-яЁё]')
UI_PROP_RE = re.compile(
    r"(?:Text\(\s*|(?:labelText|hintText|tooltip|title|subtitle|semanticsLabel|label)\s*:\s*)"
    r"(['\"])((?:\\.|(?!\1).){1,300}?)\1",
    re.S,
)


def dart_string(s):
    return s.replace('\\n', '\n').replace("\\'", "'").replace('\\"', '"')


def walk():
    for base, _, files in os.walk(LIB):
        for f in files:
            if f.endswith('.dart'):
                yield os.path.join(base, f)


def main():
    lang = 'uk'
    args = sys.argv[1:]
    if '--lang' in args:
        lang = args[args.index('--lang') + 1]
    only = None
    if '--only' in args:
        only = int(args[args.index('--only') + 1])
    limit = 40
    if '--limit' in args:
        limit = int(args[args.index('--limit') + 1])

    dict_path = os.path.join(I18N, lang + '.json')
    if not os.path.exists(dict_path):
        # встроенные языки (en/de/zh) лежат в assets/i18n/
        dict_path = os.path.join(ROOT, 'assets', 'i18n', lang + '.json')
    data = json.load(open(dict_path, encoding='utf-8'))
    print('dictionary: %s' % os.path.relpath(dict_path, ROOT))
    missing = {}
    suspicious = {}

    for p in walk():
        src = open(p, encoding='utf-8').read()
        for m in TR_RE.finditer(src):
            key = tr_key(m.group(1))
            if key not in data and CYR.search(key):
                missing.setdefault(key, set()).add(os.path.relpath(p, ROOT))
        for m in UI_PROP_RE.finditer(src):
            s = dart_string(m.group(2))
            if not CYR.search(s) or len(s) < 2:
                continue
            # уже в tr(...) — перед строкой стоит tr(
            pre = src[max(0, m.start() - 40):m.start(1)]
            # уже внутри tr(...) — в т.ч. когда строка перенесена на новую строку
            if re.search(r'tr\(\s*$', src[:m.start(1)]):
                continue
            # строка-ключ внутри tr("..."): тоже покрыта
            suspicious.setdefault(s, set()).add(os.path.relpath(p, ROOT))

    print('== %s: tr()-ключей без перевода: %d ==' % (lang, len(missing)))
    for k in sorted(missing, key=lambda x: (-len(missing[x]), x))[:limit]:
        print('  %-70s %s' % (k.replace('\n', ' '), ', '.join(sorted(missing[k])[:2])))
    print('== %s: русские строки в UI без tr(): %d ==' % (lang, len(suspicious)))
    for k in sorted(suspicious, key=lambda x: (-len(suspicious[x]), x))[:limit]:
        print('  %-70s %s' % (k.replace('\n', ' '), ', '.join(sorted(suspicious[k])[:2])))

    if only == 1 and not missing:
        return 0
    if only == 2 and not suspicious:
        return 0
    return 1 if (missing or suspicious) else 0


if __name__ == '__main__':
    sys.exit(main())
