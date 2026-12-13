# -*- coding: utf-8 -*-
"""Генерация озвучки финалов (этап 1: неизменные записи) для всех языков приложения.

  OR_KEYS=ключ1,ключ2 python tool/gen_finals_voice.py [--out ПАПКА] [--langs ru,en] [--limit N] [--workers 3]

Модель heygen/heygen-voice-1-turbo:free через OpenRouter (POST /audio/speech, формат pcm, 48 кГц).
Результат: <out>/<язык>/<id>.wav (тишина по краям обрезана) и <out>/manifest.json (id, язык, текст, файл).
Повторный запуск докачивает недостающее (готовые файлы пропускаются). Ключ только из переменной окружения.

Записи:
  cmd_*        команды и служебные фразы;
  int_000…300  «N целых» (ru/uk — со склонением; остальные — «N <запятая>»);
  ten_0…9      десятые («девять десятых» / цифра);
  bot_<шаблон>_<k>  именные фразы для ботов по умолчанию (k — номер бота).
Счёт собирается: «Лидирует {имя}.» + int_NNN + ten_D (куски склеиваются с перекрытием 40 мс).
"""
import argparse, json, os, re, struct, sys, time, wave
import urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor, as_completed

from num2words import num2words

RATE = 48000
MODEL = 'heygen/heygen-voice-1-turbo:free'
VOICE = 'nadine'
LANGS = ['ru', 'en', 'de', 'zh', 'es', 'fr', 'it', 'pt', 'pl', 'uk', 'kk', 'tr', 'ja', 'ko']
BOTS = ['Бывалый', 'Татошка', 'Кость', 'Я в свое время тоже стрельбой занимался', 'Рыцарь', 'Сахарок', 'Усталый']

CMD_IDS = ['sighting', 'load', 'start', 'stop', 'finished', 'need_result', 'miss', 'excluded', 'shootoff', 'pause', 'resume']
CMDS = {
    'ru': ['Пристрелка.', 'Заряжай.', 'Старт.', 'Стоп.', 'Финал окончен.', 'Укажите результат выстрела.', 'Промах.', 'Исключён.', 'Перестрелка.', 'Пауза.', 'Продолжаем.'],
    'en': ['Sighting shots.', 'Load.', 'Start.', 'Stop.', 'Final finished.', 'Enter the shot result.', 'Miss.', 'Disqualified.', 'Shoot-off.', 'Pause.', 'Resume.'],
    'de': ['Probeschüsse.', 'Laden.', 'Start.', 'Stopp.', 'Finale beendet.', 'Bitte Schussergebnis eingeben.', 'Fehlschuss.', 'Ausgeschlossen.', 'Stechen.', 'Pause.', 'Weiter.'],
    'zh': ['试射。', '装弹。', '开始。', '停止。', '决赛结束。', '请输入射击成绩。', '脱靶。', '已取消资格。', '决胜射击。', '暂停。', '继续。'],
    'es': ['Disparos de prueba.', 'Cargar.', 'Inicio.', 'Alto.', 'Final terminada.', 'Introduzca el resultado del disparo.', 'Fallo.', 'Excluido.', 'Desempate.', 'Pausa.', 'Continuamos.'],
    'fr': ["Tirs d'essai.", 'Chargez.', 'Départ.', 'Stop.', 'Finale terminée.', 'Saisissez le résultat du tir.', 'Manqué.', 'Exclu.', 'Barrage.', 'Pause.', 'On reprend.'],
    'it': ['Colpi di prova.', 'Caricare.', 'Via.', 'Stop.', 'Finale conclusa.', 'Inserire il risultato del colpo.', 'Mancato.', 'Escluso.', 'Spareggio.', 'Pausa.', 'Riprendiamo.'],
    'pt': ['Tiros de ensaio.', 'Carregar.', 'Iniciar.', 'Parar.', 'Final encerrada.', 'Informe o resultado do tiro.', 'Falha.', 'Excluído.', 'Desempate.', 'Pausa.', 'Continuamos.'],
    'pl': ['Strzały próbne.', 'Ładuj.', 'Start.', 'Stop.', 'Finał zakończony.', 'Wpisz wynik strzału.', 'Pudło.', 'Wykluczony.', 'Dogrywka.', 'Pauza.', 'Wznawiamy.'],
    'uk': ['Пристрілка.', 'Заряджай.', 'Старт.', 'Стоп.', 'Фінал завершено.', 'Вкажіть результат пострілу.', 'Промах.', 'Виключено.', 'Перестрілка.', 'Пауза.', 'Продовжуємо.'],
    'kk': ['Атып көру.', 'Оқтаңыз.', 'Бастаңыз.', 'Тоқтаңыз.', 'Финал аяқталды.', 'Ату нәтижесін көрсетіңіз.', 'Мүлт.', 'Шеттетілді.', 'Қосымша ату.', 'Үзіліс.', 'Жалғастырамыз.'],
    'tr': ['Deneme atışları.', 'Doldur.', 'Başla.', 'Dur.', 'Final sona erdi.', 'Atış sonucunu girin.', 'Iskaladı.', 'Diskalifiye.', 'Atış barajı.', 'Duraklat.', 'Devam ediyoruz.'],
    'ja': ['試射。', '装填。', '開始。', 'やめ。', '決勝終了。', '射撃結果を入力してください。', 'ミス。', '失格。', 'シュートオフ。', '一時停止。', '再開します。'],
    'ko': ['시사.', '장전.', '시작.', '정지.', '결승 종료.', '사격 결과를 입력하세요.', '빗나감.', '실격.', '슛오프.', '일시정지.', '재개합니다.'],
}

NAMED_IDS = ['leads', 'p2', 'p3', 'out', 'pl4', 'pl5', 'pl6', 'pl7', 'pl8']
NAMED = {
    'ru': ['Лидирует {n}.', 'Второй {n}.', 'Третий {n}.', 'Выбывает {n}.', '{n}, четвёртое место.', '{n}, пятое место.', '{n}, шестое место.', '{n}, седьмое место.', '{n}, восьмое место.'],
    'en': ['Leading {n}.', 'Second {n}.', 'Third {n}.', 'Eliminated {n}.', '{n}, fourth place.', '{n}, fifth place.', '{n}, sixth place.', '{n}, seventh place.', '{n}, eighth place.'],
    'de': ['Es führt {n}.', 'Zweiter {n}.', 'Dritter {n}.', 'Ausgeschieden {n}.', '{n}, vierter Platz.', '{n}, fünfter Platz.', '{n}, sechster Platz.', '{n}, siebter Platz.', '{n}, achter Platz.'],
    'zh': ['领先：{n}。', '第二：{n}。', '第三：{n}。', '淘汰：{n}。', '{n}，第四名。', '{n}，第五名。', '{n}，第六名。', '{n}，第七名。', '{n}，第八名。'],
    'es': ['Lidera {n}.', 'Segundo {n}.', 'Tercero {n}.', 'Eliminado {n}.', '{n}, cuarto lugar.', '{n}, quinto lugar.', '{n}, sexto lugar.', '{n}, séptimo lugar.', '{n}, octavo lugar.'],
    'fr': ['En tête, {n}.', 'Deuxième, {n}.', 'Troisième, {n}.', 'Éliminé, {n}.', '{n}, quatrième place.', '{n}, cinquième place.', '{n}, sixième place.', '{n}, septième place.', '{n}, huitième place.'],
    'it': ['In testa {n}.', 'Secondo {n}.', 'Terzo {n}.', 'Eliminato {n}.', '{n}, quarto posto.', '{n}, quinto posto.', '{n}, sesto posto.', '{n}, settimo posto.', '{n}, ottavo posto.'],
    'pt': ['Lidera {n}.', 'Segundo {n}.', 'Terceiro {n}.', 'Eliminado {n}.', '{n}, quarto lugar.', '{n}, quinto lugar.', '{n}, sexto lugar.', '{n}, sétimo lugar.', '{n}, oitavo lugar.'],
    'pl': ['Prowadzi {n}.', 'Drugi {n}.', 'Trzeci {n}.', 'Odpada {n}.', '{n}, czwarte miejsce.', '{n}, piąte miejsce.', '{n}, szóste miejsce.', '{n}, siódme miejsce.', '{n}, ósme miejsce.'],
    'uk': ['Лідирує {n}.', 'Другий {n}.', 'Третій {n}.', 'Вибуває {n}.', '{n}, четверте місце.', "{n}, п'яте місце.", '{n}, шосте місце.', '{n}, сьоме місце.', '{n}, восьме місце.'],
    'kk': ['Көшбасшы {n}.', 'Екінші {n}.', 'Үшінші {n}.', 'Шығып қалды {n}.', '{n}, төртінші орын.', '{n}, бесінші орын.', '{n}, алтыншы орын.', '{n}, жетінші орын.', '{n}, сегізінші орын.'],
    'tr': ['Lider {n}.', 'İkinci {n}.', 'Üçüncü {n}.', 'Elendi {n}.', '{n}, dördüncü sıra.', '{n}, beşinci sıra.', '{n}, altıncı sıra.', '{n}, yedinci sıra.', '{n}, sekizinci sıra.'],
    'ja': ['トップは{n}。', '2位、{n}。', '3位、{n}。', '{n}、脱落。', '{n}、4位。', '{n}、5位。', '{n}、6位。', '{n}、7位。', '{n}、8位。'],
    'ko': ['선두 {n}.', '2위 {n}.', '3위 {n}.', '탈락 {n}.', '{n}, 4위.', '{n}, 5위.', '{n}, 6위.', '{n}, 7위.', '{n}, 8위.'],
}

# слово между целой и десятой частью для языков без склонения
POINT = {'en': 'point', 'de': 'Komma', 'es': 'coma', 'fr': 'virgule', 'it': 'virgola', 'pt': 'vírgula', 'pl': 'przecinek',
         'tr': 'virgül', 'kk': 'бүтін', 'ja': '点', 'ko': '점', 'zh': '点'}
N2W = {'ru': 'ru', 'en': 'en', 'de': 'de', 'es': 'es', 'fr': 'fr', 'it': 'it', 'pt': 'pt', 'pl': 'pl', 'uk': 'uk', 'kk': 'kz', 'tr': 'tr', 'ja': 'ja', 'ko': 'ko'}


def zh_num(n):
    d = '零一二三四五六七八九'
    if n < 10: return d[n]
    if n < 20: return '十' + (d[n - 10] if n > 10 else '')
    if n < 100: return d[n // 10] + '十' + (d[n % 10] if n % 10 else '')
    h, r = divmod(n, 100)
    s = d[h] + '百'
    if r == 0: return s
    if r < 10: return s + '零' + d[r]
    if r < 20: return s + '一十' + (d[r - 10] if r > 10 else '')
    return s + d[r // 10] + '十' + (d[r % 10] if r % 10 else '')


def words(lang, n):
    return zh_num(n) if lang == 'zh' else num2words(n, lang=N2W[lang])


def fem(lang, n):
    """Число в женском роде для «целых/десятых» (ru/uk): 1 → одна, 2 → две/дві (в том числе в составных)."""
    w = words(lang, n)
    last = n % 10
    if n % 100 in (11, 12, 13, 14):
        return w
    parts = w.split(' ')
    if last == 1: parts[-1] = 'одна'
    elif last == 2: parts[-1] = 'две' if lang == 'ru' else 'дві'
    return ' '.join(parts)


def int_text(lang, n):
    if lang == 'ru':
        w = fem(lang, n); l = n % 10
        noun = 'целая' if (l == 1 and n % 100 != 11) else 'целых'
        return f'{w} {noun}'
    if lang == 'uk':
        w = fem(lang, n); l = n % 10
        noun = 'ціла' if (l == 1 and n % 100 != 11) else 'цілих'
        return f'{w} {noun}'
    sep = '' if lang in ('zh', 'ja') else ' '
    return f'{words(lang, n)}{sep}{POINT[lang]}'


def ten_text(lang, d):
    if lang == 'ru':
        w = fem(lang, d) if d else 'ноль'
        return f'{w} десятая' if d == 1 else f'{w} десятых'
    if lang == 'uk':
        w = fem(lang, d) if d else 'нуль'
        return f'{w} десята' if d == 1 else f'{w} десятих'
    return words(lang, d)


def build(lang):
    items = []
    for i, cid in enumerate(CMD_IDS):
        items.append((f'cmd_{cid}', CMDS[lang][i]))
    for n in range(0, 301):
        items.append((f'int_{n:03d}', int_text(lang, n)))
    for d in range(10):
        items.append((f'ten_{d}', ten_text(lang, d)))
    for k, name in enumerate(BOTS):
        for tid, tpl in zip(NAMED_IDS, NAMED[lang]):
            items.append((f'bot_{tid}_{k}', tpl.replace('{n}', name)))
    return items


def trim(pcm, thr=300, keep_ms=15):
    s = struct.unpack('<%dh' % (len(pcm) // 2), pcm)
    a = next((i for i, v in enumerate(s) if abs(v) > thr), 0)
    b = next((i for i in range(len(s) - 1, -1, -1) if abs(s[i]) > thr), len(s) - 1)
    k = RATE * keep_ms // 1000
    return s[max(0, a - k):min(len(s), b + k)]


def tts(keys, text):
    import random
    start = random.randrange(len(keys))
    body = json.dumps({'model': MODEL, 'input': text, 'voice': VOICE, 'response_format': 'pcm'}).encode()
    for attempt in range(8):
        req = urllib.request.Request('https://openrouter.ai/api/v1/audio/speech', data=body,
                                     headers={'Authorization': 'Bearer ' + keys[(start + attempt) % len(keys)], 'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 502, 503, 504):
                time.sleep(2 * (attempt + 1)); continue
            raise RuntimeError(f'HTTP {e.code}')
        except Exception:
            time.sleep(3 * (attempt + 1))
    raise RuntimeError('не удалось после повторов')


def job(key, out, lang, iid, text):
    path = os.path.join(out, lang, iid + '.wav')
    if os.path.exists(path):
        return iid, 'skip'
    pcm = tts(key, text)
    s = trim(pcm)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + '.part'
    with wave.open(tmp, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(struct.pack('<%dh' % len(s), *s))
    os.replace(tmp, path)
    return iid, 'ok'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default=os.path.join(os.path.expanduser('~'), 'Downloads', 'finals_voice'))
    ap.add_argument('--langs', default=','.join(LANGS))
    ap.add_argument('--limit', type=int, default=0, help='только первые N записей на язык (проба)')
    ap.add_argument('--workers', type=int, default=3)
    a = ap.parse_args()
    key = [k for k in os.environ.get('OR_KEYS', os.environ.get('OR_KEY', '')).split(',') if k]
    if not key:
        sys.exit('нужна переменная окружения OR_KEYS (ключи через запятую) или OR_KEY')
    manifest = {}
    jobs = []
    for lang in a.langs.split(','):
        items = build(lang)
        if a.limit:
            items = items[:a.limit]
        for iid, text in items:
            manifest.setdefault(lang, {})[iid] = {'text': text, 'file': f'{lang}/{iid}.wav'}
            jobs.append((lang, iid, text))
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, 'manifest.json'), 'w', encoding='utf-8') as f:
        json.dump({'model': MODEL, 'voice': VOICE, 'rate': RATE, 'items': manifest}, f, ensure_ascii=False, indent=1)
    print(f'записей: {len(jobs)}, папка: {a.out}', flush=True)
    done = failed = 0
    t0 = time.time()
    with ThreadPoolExecutor(a.workers) as ex:
        futs = {ex.submit(job, key, a.out, l, i, t): (l, i) for l, i, t in jobs}
        for fu in as_completed(futs):
            l, i = futs[fu]
            try:
                fu.result(); done += 1
            except Exception as e:
                failed += 1
                print('ОШИБКА', l, i, e, flush=True)
            if (done + failed) % 50 == 0:
                print(f'{done + failed}/{len(jobs)} за {int(time.time() - t0)} с, ошибок {failed}', flush=True)
    print(f'готово: {done}, ошибок: {failed}, {int(time.time() - t0)} с', flush=True)


if __name__ == '__main__':
    main()
