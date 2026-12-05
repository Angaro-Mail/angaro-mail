# Erzeugt die Angaro-Benachrichtigungstöne (eigene Synthese, frei verwendbar).
# Web: als MP3 ablegen (web/public/sounds/*.mp3), z. B. ffmpeg -i x.wav -ac 1 -b:a 96k x.mp3 – Apps nutzen die WAVs.
import numpy as np, wave, sys, os
SR = 44100
out = sys.argv[1]
def env(n, a=0.004, d=0.35):
    t = np.arange(n) / SR
    e = np.exp(-t / d)
    att = int(a * SR); e[:att] *= np.linspace(0, 1, att)
    return e
def note(f, dur, d=0.35, harm=((1, 1.0),), a=0.004, inharm=0.0):
    n = int(dur * SR); t = np.arange(n) / SR
    s = sum(amp * np.sin(2 * np.pi * f * h * (1 + inharm * h * h) * t) * np.exp(-t * h * 0.6 / d) for h, amp in harm)
    return s * env(n, a, d)
def seq(parts, total):
    buf = np.zeros(int(total * SR))
    for start, sig in parts:
        i = int(start * SR); buf[i:i + len(sig)] += sig[: len(buf) - i]
    return buf
def save(name, sig):
    sig = sig / (np.max(np.abs(sig)) + 1e-9) * 0.85
    fade = int(0.03 * SR); sig[-fade:] *= np.linspace(1, 0, fade)
    with wave.open(os.path.join(out, f'angaro_{name}.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((sig * 32767).astype('<i2').tobytes())
bell = ((1, 1), (2.01, .45), (3.02, .25), (4.2, .12))
save('kristall', seq([(0, note(1568, 1.2, .5, bell)), (.12, note(2093, 1.1, .45, bell)), (.24, note(2637, 1.0, .4, bell))], 1.4))
save('glocke', seq([(0, note(784, 1.6, .7, ((1, 1), (2.76, .5), (5.4, .25), (8.9, .1)))), (.05, note(392, 1.5, .8, ((1, .4),)))], 1.7))
save('tropfen', seq([(0, note(1200, .25, .07, ((1, 1), (2, .2)))), (.16, note(1800, .3, .09, ((1, 1), (2, .2))))], .55))
harp = ((1, 1), (2, .35), (3, .15))
save('harfe', seq([(i * .07, note(f, 1.0, .45, harp, a=.002)) for i, f in enumerate([523, 659, 784, 1047])], 1.3))
mar = ((1, 1), (4, .3), (9.9, .08))
save('marimba', seq([(0, note(880, .5, .12, mar)), (.14, note(1319, .6, .14, mar))], .8))
save('pling', seq([(0, note(1760, .7, .22, ((1, 1), (3, .15))))], .75))
