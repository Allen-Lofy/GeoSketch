#!/usr/bin/env python3
"""宣传片配乐：用代码合成的原创轻音乐（无版权问题）。

    python scripts/make-bgm.py build/video/out/bgm.wav [--seconds 122]

C 大调，80 BPM（一小节 3 秒）。柔和铺底 + 钢琴分解和弦 + 中段旋律 + 低音 + 合成混响。
段落按宣传片的分镜安排：0–8 秒开场只有铺底，结尾回到 C 淡出。
需要 numpy、scipy。
"""
import sys
import numpy as np
from scipy.signal import fftconvolve, butter, sosfilt
from scipy.io import wavfile

SR = 44100
BPM = 80
BEAT = 60 / BPM          # 0.75 s
BAR = 4 * BEAT           # 3 s

out_path = sys.argv[1] if len(sys.argv) > 1 else "bgm.wav"
SECONDS = float(sys.argv[sys.argv.index("--seconds") + 1]) if "--seconds" in sys.argv else 122.0
N = int(SECONDS * SR)
rng = np.random.default_rng(7)


def hz(note):
    """'C4' / 'F#3' → 频率"""
    names = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
    n = names[note[0]]
    rest = note[1:]
    if rest.startswith("#"):
        n += 1; rest = rest[1:]
    elif rest.startswith("b"):
        n -= 1; rest = rest[1:]
    midi = 12 * (int(rest) + 1) + n
    return 440.0 * 2 ** ((midi - 69) / 12)


L = np.zeros(N)
R = np.zeros(N)


def add(sig, start, pan=0.0, gain=1.0):
    """pan: -1 左 … 1 右（等功率）"""
    i = int(start * SR)
    if i >= N:
        return
    sig = sig[: N - i] * gain
    a = (pan + 1) * np.pi / 4
    L[i:i + len(sig)] += sig * np.cos(a)
    R[i:i + len(sig)] += sig * np.sin(a)


def piano(f, dur=2.6, vel=1.0):
    """简易钢琴：衰减的泛音叠加，轻微非谐性，起音 4 ms"""
    t = np.arange(int(dur * SR)) / SR
    s = np.zeros_like(t)
    for k in range(1, 9):
        fk = f * k * (1 + 0.0004 * k * k)
        if fk > 12000:
            break
        amp = (1 / k ** 1.6) * (0.6 if k == 2 else 1.0)
        s += amp * np.exp(-t * (1.2 + 0.9 * k) * (f / 400) ** 0.3) * np.sin(2 * np.pi * fk * t + rng.uniform(0, 6.28))
    s *= np.minimum(1, t / 0.004)
    s *= np.minimum(1, (dur - t) / 0.15)       # 尾部收掉，避免爆音
    return s * vel * 0.22


def pad(freqs, dur, attack=1.6, release=1.8):
    """柔和铺底：每个音三个略微失谐的正弦 + 2 倍频，慢起慢收，再低通"""
    t = np.arange(int(dur * SR)) / SR
    s = np.zeros_like(t)
    for f in freqs:
        for d in (-0.003, 0, 0.0035):
            ph = rng.uniform(0, 6.28)
            s += np.sin(2 * np.pi * f * (1 + d) * t + ph) + 0.18 * np.sin(4 * np.pi * f * (1 + d) * t + ph)
    env = np.minimum(1, t / attack) * np.minimum(1, np.maximum(0, (dur - t) / release))
    s *= env * (1 + 0.08 * np.sin(2 * np.pi * 0.21 * t))   # 慢慢“呼吸”
    sos = butter(2, 1800, "low", fs=SR, output="sos")
    return sosfilt(sos, s) * 0.035 / max(1, len(freqs) ** 0.5)


def bass(f, dur):
    t = np.arange(int(dur * SR)) / SR
    s = np.sin(2 * np.pi * f * t) + 0.25 * np.sin(4 * np.pi * f * t)
    env = np.minimum(1, t / 0.03) * np.exp(-t * 0.5) * np.minimum(1, (dur - t) / 0.2)
    return s * env * 0.11


# 和弦：低音、铺底和弦音、分解和弦用的音
CH = {
    "C":  ("C2", ["C4", "E4", "G4"], ["C3", "G3", "C4", "E4", "G4", "E4", "C4", "G3"]),
    "G":  ("G2", ["B3", "D4", "G4"], ["G2", "D3", "G3", "B3", "D4", "B3", "G3", "D3"]),
    "Am": ("A2", ["A3", "C4", "E4"], ["A2", "E3", "A3", "C4", "E4", "C4", "A3", "E3"]),
    "F":  ("F2", ["A3", "C4", "F4"], ["F2", "C3", "F3", "A3", "C4", "A3", "F3", "C3"]),
    "Em": ("E2", ["G3", "B3", "E4"], ["E2", "B2", "E3", "G3", "B3", "G3", "E3", "B2"]),
    "Dm": ("D2", ["A3", "D4", "F4"], ["D2", "A2", "D3", "F3", "A3", "F3", "D3", "A2"]),
}

# 39 小节（117 秒）+ 结尾和弦的和弦表，对应分镜：
# 0–8 开场 | 8–22 作图 | 22–34 LaTeX | 34–52 函数 | 52–66 变换 | 66–82 立体 | 82–96 高效 | 96–110 导出 | 110–122 结尾
loop = ["C", "G", "Am", "F"]
bars = []
bars += ["C", "Am", "F"]                       # 0–9 s：开场
bars += loop * 4                               # 9–57 s
bars += ["F", "G", "Em", "Am", "F", "G", "C", "C"]   # 57–81 s：中段变化
bars += loop * 2                               # 81–105 s
bars += ["C", "Am", "F", "G"]                  # 105–117 s：属和弦收住
# 117 s 起：结尾卡片出现，落到 C 和弦，余音淡出

# 中段旋律（每小节 4 拍；None 为休止），只在 27–81 秒左右出现
MELODY = {
    "C":  ["E5", None, "G5", "E5"],
    "G":  ["D5", None, "B4", "D5"],
    "Am": ["C5", None, "E5", "A5"],
    "F":  ["A5", "G5", "F5", None],
    "Em": ["G5", None, "E5", "B4"],
    "Dm": ["F5", None, "D5", "A4"],
}

for i, ch in enumerate(bars):
    t0 = i * BAR
    if t0 >= SECONDS:
        break
    root, pad_notes, arp = CH[ch]
    last = t0 + BAR >= SECONDS - 6

    # 铺底：全程
    add(pad([hz(n) for n in pad_notes], BAR + 1.8), t0, gain=1.0)

    # 低音：开场后进入
    if t0 >= 8:
        add(bass(hz(root), BAR * 0.95), t0, pan=0.0)

    # 分解和弦：开场只有每小节两个音；之后八分音符
    if t0 < 8:
        for k, n in enumerate([arp[2], arp[4]]):
            add(piano(hz(n), 3.0, 0.7), t0 + k * 2 * BEAT, pan=0.15 * (-1) ** k)
    else:
        step = BEAT / 2
        density = 8 if not (96 <= t0 < 111) else 4          # 导出段落稍微收一点
        for k in range(0, 8, 8 // density):
            n = arp[k]
            vel = 0.55 + 0.15 * (k % 4 == 0) + rng.uniform(-0.05, 0.05)
            add(piano(hz(n), 2.2, vel), t0 + k * step + rng.uniform(0, 0.008), pan=-0.35 + 0.1 * (k % 8))

    # 旋律
    if 27 <= t0 < 81:
        for k, n in enumerate(MELODY[ch]):
            if n:
                add(piano(hz(n), 2.4, 0.62), t0 + k * BEAT + 0.01, pan=0.2)

# 结尾：C 大三和弦 + 高音，长长地响
end_t = len(bars) * BAR
if end_t < SECONDS:
    for k, n in enumerate(["C3", "G3", "C4", "E4", "G4", "C5"]):
        add(piano(hz(n), 6.0, 0.6), end_t + k * 0.06, pan=-0.3 + 0.12 * k)
    add(pad([hz("C4"), hz("E4"), hz("G4")], 6.0, attack=0.4, release=4.0), end_t)
    add(bass(hz("C2"), 5.0), end_t)

# 混响：两条不同的指数衰减噪声脉冲响应（左右声道），干湿混合
def ir(seed):
    r = np.random.default_rng(seed)
    t = np.arange(int(2.4 * SR)) / SR
    h = r.standard_normal(len(t)) * np.exp(-t / 0.55)
    h[: int(0.012 * SR)] = 0            # 预延迟
    sos = butter(1, 4500, "low", fs=SR, output="sos")
    return sosfilt(sos, h) / np.sqrt(np.sum(h ** 2))

wetL = fftconvolve(L, ir(1))[:N]
wetR = fftconvolve(R, ir(2))[:N]
outL = L * 0.82 + wetL * 0.32
outR = R * 0.82 + wetR * 0.32

# 淡入淡出
t = np.arange(N) / SR
fade = np.minimum(1, t / 1.5) * np.minimum(1, np.maximum(0, (SECONDS - t) / 4.0))
outL *= fade
outR *= fade

peak = max(np.abs(outL).max(), np.abs(outR).max())
outL, outR = outL / peak * 0.89, outR / peak * 0.89
wavfile.write(out_path, SR, (np.stack([outL, outR], axis=1) * 32767).astype(np.int16))
print(f"{out_path}: {SECONDS:.1f} s, {len(bars)} 小节，峰值归一化前 {peak:.3f}")
