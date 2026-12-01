#!/usr/bin/env python3
"""宣传片配乐：用代码合成的原创轻音乐（无版权问题）。

    python scripts/make-bgm.py build/video/out/bgm.wav [--seconds 122]

C 大调，80 BPM（一小节 3 秒）。钢琴独奏：左手低音 + 右手四分音符分解和弦 + 中段旋律，合成混响。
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


def piano(f, dur=3.0, vel=0.6):
    """钢琴：三根略微失谐的弦（产生真钢琴的轻微拍音）、非谐泛音、
    高泛音衰减更快（余音越来越暗）、两段式衰减（击弦声 + 长余音）、琴槌噪声。
    力度越小音色越暗。"""
    t = np.arange(int(dur * SR)) / SR
    s = np.zeros_like(t)
    B = 0.00012 * (f / 260) ** 1.2                    # 非谐系数（高音弦更硬）
    d0 = 0.9 * (f / 260) ** 0.55                      # 基频衰减率：高音短、低音长
    bright = 0.45 + 0.5 * vel                         # 力度 → 亮度
    for k in range(1, 18):
        fk = f * k * np.sqrt(1 + B * k * k)
        if fk > 9000:
            break
        amp = np.exp(-(k - 1) / (2.2 * bright)) / k ** 0.6
        if k == 1 and f < 140:
            amp *= 0.45                               # 低音弦的基频本来就弱，主要靠泛音
        if k == 7 or k == 9:
            amp *= 0.3                                # 击弦点在 1/7–1/9 处，这几个泛音弱
        dk = d0 * (1 + 0.32 * (k - 1) ** 1.25)
        env = 0.72 * np.exp(-dk * t) + 0.28 * np.exp(-dk * t / 5.5)
        for cents in (-0.9, 0.0, 1.1):                # 三根弦
            ph = rng.uniform(0, 6.28)
            s += (amp / 3) * env * np.sin(2 * np.pi * fk * 2 ** (cents / 1200) * t + ph)
    # 琴槌噪声：很短、很轻
    nlen = int(0.012 * SR)
    noise = rng.standard_normal(nlen) * np.exp(-np.arange(nlen) / (0.003 * SR)) * 0.05 * vel
    sos = butter(2, [min(f * 3, 3000), min(f * 9, 9000)], "band", fs=SR, output="sos")
    s[:nlen] += sosfilt(sos, noise)
    s *= np.minimum(1, t / 0.003)
    s *= np.minimum(1, (dur - t) / 0.4)               # 松踏板，慢慢收掉
    return s * vel * 0.3


# 和弦：左手低音、分解和弦用的音（右手）
CH = {
    "C":  ("C2", ["C3", "G3", "E4", "G3"]),
    "G":  ("G2", ["B2", "D3", "G3", "D3"]),
    "Am": ("A2", ["A2", "E3", "C4", "E3"]),
    "F":  ("F2", ["F2", "C3", "A3", "C3"]),
    "Em": ("E2", ["B2", "E3", "G3", "E3"]),
    "Dm": ("D2", ["A2", "D3", "F3", "D3"]),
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
    root, arp = CH[ch]
    human = lambda: rng.uniform(-0.012, 0.012)         # 不要卡得太死

    # 左手：小节第一拍一个低音，踏板踩住到小节末
    vel_l = 0.38 if t0 < 8 else 0.44
    add(piano(hz(root), BAR + 1.2, vel_l), t0 + 0.005, pan=-0.25)

    # 右手：开场每小节两个音；之后四分音符分解和弦（导出段落只弹两个）
    if t0 < 8:
        picks = [(0, arp[2]), (2, arp[1])]
    elif 96 <= t0 < 111:
        picks = [(0, arp[1]), (2, arp[2])]
    else:
        picks = list(enumerate(arp))
    for beat, n in picks:
        vel = 0.36 + (0.06 if beat == 0 else 0) + rng.uniform(-0.04, 0.04)
        add(piano(hz(n), BAR + 0.8 - beat * BEAT, vel), t0 + beat * BEAT + 0.02 + human(), pan=-0.05 + 0.08 * beat)

    # 旋律：比伴奏稍微突出一点，但仍然轻
    if 27 <= t0 < 81:
        for k, n in enumerate(MELODY[ch]):
            if n:
                add(piano(hz(n), 2.8, 0.42 + rng.uniform(-0.03, 0.03)), t0 + k * BEAT + 0.03 + human(), pan=0.18)

# 结尾：C 大三和弦慢慢琶音上去，长长地响
end_t = len(bars) * BAR
if end_t < SECONDS:
    for k, n in enumerate(["C2", "G2", "C3", "E3", "G3", "C4", "E4"]):  # noqa
        add(piano(hz(n), 6.5, 0.42), end_t + k * 0.11, pan=-0.3 + 0.1 * k)

# 混响：两条不同的指数衰减噪声脉冲响应（左右声道），干湿混合
def ir(seed):
    r = np.random.default_rng(seed)
    t = np.arange(int(3.2 * SR)) / SR
    h = r.standard_normal(len(t)) * np.exp(-t / 0.75)
    h[: int(0.018 * SR)] = 0            # 预延迟
    sos = butter(1, 3200, "low", fs=SR, output="sos")
    return sosfilt(sos, h) / np.sqrt(np.sum(h ** 2))

wetL = fftconvolve(L, ir(1))[:N]
wetR = fftconvolve(R, ir(2))[:N]
outL = L * 0.78 + wetL * 0.40
outR = R * 0.78 + wetR * 0.40

# 高通 70 Hz：去掉低频轰鸣，小扬声器上也更干净
hp = butter(2, 70, "high", fs=SR, output="sos")
outL, outR = sosfilt(hp, outL), sosfilt(hp, outR)

# 淡入淡出
t = np.arange(N) / SR
fade = np.minimum(1, t / 1.5) * np.minimum(1, np.maximum(0, (SECONDS - t) / 4.0))
outL *= fade
outR *= fade

peak = max(np.abs(outL).max(), np.abs(outR).max())
outL, outR = outL / peak * 0.89, outR / peak * 0.89
wavfile.write(out_path, SR, (np.stack([outL, outR], axis=1) * 32767).astype(np.int16))
print(f"{out_path}: {SECONDS:.1f} s, {len(bars)} 小节，峰值归一化前 {peak:.3f}")
