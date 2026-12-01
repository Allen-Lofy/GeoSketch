#!/usr/bin/env python3
"""宣传片配乐：用代码合成的原创轻音乐（无版权问题）。

    python scripts/make-bgm.py build/video/out/bgm.wav [--seconds 122] [--midi bgm.mid]

--midi 同时导出同一首曲子的 MIDI（每小节换一次延音踏板），可以拿到 GarageBand 等软件里换真钢琴音源。

真钢琴版的做法（宣传片现在用的就是这个）：
  1. python scripts/make-bgm.py build/video/out/bgm.wav --midi build/video/out/bgm.mid
  2. open -a GarageBand build/video/out/bgm.mid（自动用 Steinway Grand Piano），
     Share → Export Song to Disk… 导出 WAVE 到 build/video/out/bgm-piano.wav
  3. cd build/video/out && ffmpeg -i GeoSketch.mp4 -i bgm-piano.wav -map 0:v -map 1:a -c:v copy \
       -af "atrim=0:122,afade=t=in:st=0:d=0.3,afade=t=out:st=118:d=4,loudnorm=I=-22:TP=-2:LRA=7" \
       -c:a aac -b:a 192k -ar 48000 -shortest -movflags +faststart GeoSketch-配乐.mp4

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


def midi_number(note):
    """'C4' / 'F#3' → MIDI 音高（C4 = 60）"""
    names = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
    n = names[note[0]]
    rest = note[1:]
    if rest.startswith("#"):
        n += 1; rest = rest[1:]
    elif rest.startswith("b"):
        n -= 1; rest = rest[1:]
    return 12 * (int(rest) + 1) + n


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


# 所有音符（开始时间、音高、时长、力度），用于导出 MIDI
NOTES = []


def play(note, start, dur, vel, pan=0.0):
    """弹一个音：合成到音轨，同时记下来供 MIDI 导出"""
    NOTES.append((max(0.0, start), midi_number(note), dur, vel))
    add(piano(hz(note), dur, vel), start, pan=pan)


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
    play(root, t0 + 0.005, BAR + 1.2, vel_l, pan=-0.25)

    # 右手：开场每小节两个音；之后四分音符分解和弦（导出段落只弹两个）
    if t0 < 8:
        picks = [(0, arp[2]), (2, arp[1])]
    elif 96 <= t0 < 111:
        picks = [(0, arp[1]), (2, arp[2])]
    else:
        picks = list(enumerate(arp))
    for beat, n in picks:
        vel = 0.36 + (0.06 if beat == 0 else 0) + rng.uniform(-0.04, 0.04)
        play(n, t0 + beat * BEAT + 0.02 + human(), BAR + 0.8 - beat * BEAT, vel, pan=-0.05 + 0.08 * beat)

    # 旋律：比伴奏稍微突出一点，但仍然轻
    if 27 <= t0 < 81:
        for k, n in enumerate(MELODY[ch]):
            if n:
                play(n, t0 + k * BEAT + 0.03 + human(), 2.8, 0.42 + rng.uniform(-0.03, 0.03), pan=0.18)

# 结尾：C 大三和弦慢慢琶音上去，长长地响
end_t = len(bars) * BAR
if end_t < SECONDS:
    for k, n in enumerate(["C2", "G2", "C3", "E3", "G3", "C4", "E4"]):  # noqa
        play(n, end_t + k * 0.11, 6.5, 0.42, pan=-0.3 + 0.1 * k)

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


# MIDI 导出（标准 MIDI 文件，格式 0，一条音轨，钢琴）
if "--midi" in sys.argv:
    midi_path = sys.argv[sys.argv.index("--midi") + 1]
    TPB = 480                                            # 每拍 tick 数
    def tick(sec): return int(round(sec / BEAT * TPB))
    events = []                                          # (tick, 排序优先级, 字节)
    for start, pitch, dur, vel in NOTES:
        v = max(1, min(127, int(30 + vel * 80)))
        # 踏板负责延音，音符本身最多按到小节末
        bar_end = (int(start / BAR) + 1) * BAR
        off = min(start + dur, max(start + 0.3, bar_end - 0.02), SECONDS)
        events.append((tick(start), 2, bytes([0x90, pitch, v])))
        events.append((tick(off), 0, bytes([0x80, pitch, 0])))
    # 延音踏板：每小节开头稍后踩下，小节末抬起（结尾和弦一直踩着）
    t = 0.0
    while t < SECONDS:
        events.append((tick(t + 0.05), 1, bytes([0xB0, 64, 127])))
        up = t + BAR - 0.03
        if up < len(bars) * BAR:
            events.append((tick(up), 0, bytes([0xB0, 64, 0])))
        t += BAR
    events.append((tick(SECONDS), 0, bytes([0xB0, 64, 0])))
    events.sort(key=lambda e: (e[0], e[1]))

    def vlq(n):
        out = [n & 0x7F]
        n >>= 7
        while n:
            out.insert(0, (n & 0x7F) | 0x80)
            n >>= 7
        return bytes(out)

    track = bytearray()
    us = int(BEAT * 1_000_000)
    track += vlq(0) + bytes([0xFF, 0x51, 0x03]) + us.to_bytes(3, "big")          # 速度
    track += vlq(0) + bytes([0xFF, 0x58, 0x04, 4, 2, 24, 8])                       # 4/4 拍
    name = "GeoSketch Piano".encode()
    track += vlq(0) + bytes([0xFF, 0x03, len(name)]) + name
    track += vlq(0) + bytes([0xC0, 0])                                             # 原声大钢琴
    last = 0
    for tk, _, data in events:
        track += vlq(tk - last) + data
        last = tk
    track += vlq(0) + bytes([0xFF, 0x2F, 0x00])
    with open(midi_path, "wb") as fh:
        fh.write(b"MThd" + (6).to_bytes(4, "big") + (0).to_bytes(2, "big") + (1).to_bytes(2, "big") + TPB.to_bytes(2, "big"))
        fh.write(b"MTrk" + len(track).to_bytes(4, "big") + bytes(track))
    print(f"{midi_path}: {len(NOTES)} 个音符")
