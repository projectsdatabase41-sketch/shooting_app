import os, sys, json, base64, wave, struct, urllib.request

KEY = os.environ['OR_KEY']
MODEL = 'openai/gpt-audio-mini'
RATE = 24000
OUT = os.path.dirname(os.path.abspath(__file__))

import time
def tts(text, voice='nadine'):
    body = {'model': 'heygen/heygen-voice-1-turbo:free', 'input': text, 'voice': voice, 'response_format': 'pcm'}
    for attempt in range(5):
        req = urllib.request.Request('https://openrouter.ai/api/v1/audio/speech', data=json.dumps(body).encode(),
                                     headers={'Authorization': 'Bearer ' + KEY, 'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code == 429:
                time.sleep(5 * (attempt + 1)); continue
            raise
    raise SystemExit('лимит запросов')

def trim(pcm, thr=300, keep_ms=15):
    s = struct.unpack('<%dh' % (len(pcm) // 2), pcm)
    a = next((i for i, v in enumerate(s) if abs(v) > thr), 0)
    b = next((i for i in range(len(s) - 1, -1, -1) if abs(s[i]) > thr), len(s) - 1)
    k = RATE * keep_ms // 1000
    a, b = max(0, a - k), min(len(s), b + k)
    return s[a:b]

def join(parts, overlap_ms=40):
    n = RATE * overlap_ms // 1000
    out = list(parts[0])
    for p in parts[1:]:
        p = list(p)
        k = min(n, len(out), len(p))
        for i in range(k):
            t = i / k
            out[len(out) - k + i] = int(out[len(out) - k + i] * (1 - t) + p[i] * t)
        out += p[k:]
    return out

def save(name, samples):
    with wave.open(os.path.join(OUT, name), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(struct.pack('<%dh' % len(samples), *samples))
    print(name, round(len(samples) / RATE, 2), 'c')

NAME = 'Бурлуцкий Сергеу'
# 1. на одном дыхании: вся фраза одной генерацией
save('1_one_breath.wav', trim(tts('Лидирует %s. Сто пять целых девять десятых.' % NAME)))
# 2. склейка: имя + отдельные слова (как в приложении сейчас)
words = ['Лидирует %s.' % NAME, 'сто', 'пять', 'целых', 'девять', 'десятых']
save('2_stitched_words.wav', join([trim(tts(w)) for w in words]))
# 3. склейка крупными кусками: имя + «сто пять целых» + «девять десятых»
chunks = ['Лидирует %s.' % NAME, 'Сто пять целых', 'девять десятых.']
save('3_stitched_chunks.wav', join([trim(tts(c)) for c in chunks]))
