import numpy as np
src=open('gen_hg.py',encoding='utf-8').read().split("NAME = ")[0]
exec(src)

def wsola(x, f, win=1024, hop_out=256, tol=256):
    """Ускорение в f раз с сохранением высоты тона (WSOLA)."""
    x = x.astype(np.float64)
    hop_in = int(hop_out * f)
    w = np.hanning(win)
    n_out = int(len(x) / f) + win
    y = np.zeros(n_out + win); norm = np.zeros(n_out + win)
    pos_prev = 0
    for i in range(0, (len(x) - win - tol) // hop_in):
        ideal = i * hop_in
        if i == 0:
            best = 0
        else:
            target = x[pos_prev + hop_out: pos_prev + hop_out + win]
            lo = max(0, ideal - tol); hi = min(len(x) - win, ideal + tol)
            if hi <= lo: break
            cand = np.array([np.dot(x[c:c + win], target) for c in range(lo, hi, 8)])
            best = lo + 8 * int(np.argmax(cand))
        o = i * hop_out
        y[o:o + win] += x[best:best + win] * w
        norm[o:o + win] += w
        pos_prev = best
    norm[norm < 1e-3] = 1
    return (y / norm)[:int(len(x) / f)].astype(np.int16)

NAME = 'Бурлуцкий Сергеу'
words = ['Лидирует %s.' % NAME, 'сто', 'пять', 'целых', 'девять', 'десятых']
raw = [np.array(trim(tts(w)), dtype=np.int16) for w in words]
for f in (1.5, 2.0):
    parts = [list(wsola(r, f)) for r in raw]
    save('2_stitched_words_x%.1f.wav' % f, join(parts))
