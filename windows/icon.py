# 把 Mac 的图标做成 GeoSketch.ico
import os, struct, subprocess, tempfile
os.chdir(os.path.dirname(os.path.abspath(__file__)))
sizes, parts = (16, 24, 32, 48, 64, 128, 256), []
with tempfile.TemporaryDirectory() as t:
    for s in sizes:
        p = os.path.join(t, f'{s}.png')
        subprocess.run(['sips', '-z', str(s), str(s), '../Icon/icon_1024.png', '--out', p], check=True, stdout=subprocess.DEVNULL)
        parts.append(open(p, 'rb').read())
out, at = struct.pack('<HHH', 0, 1, len(sizes)), 6 + 16 * len(sizes)
for s, b in zip(sizes, parts):
    out += struct.pack('<BBBBHHII', s % 256, s % 256, 0, 0, 1, 32, len(b), at)
    at += len(b)
open('GeoSketch.ico', 'wb').write(out + b''.join(parts))
