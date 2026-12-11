# 把网页版合成一个文件：双击就能打开，不用联网、不用服务器
import base64, gzip, re, subprocess, sys, tempfile, os
d = sys.argv[1]
read = lambda n: open(os.path.join(d, n), encoding='utf-8').read()
safe = lambda s: s.replace('</script', '<\\/script').replace('<!--', '<\\!--')
h = read('index.html')
js = ''
for n in ('host.js', 'pixels.js', 'ui.js', 'assistant.js', 'video.js', 'app.js'):
    s = re.sub(r'^import .*$', '', read(n), flags=re.M)
    js += re.sub(r'^export ', '', s, flags=re.M) + '\n'
with tempfile.TemporaryDirectory() as t:
    icon = os.path.join(t, 'i.png')
    subprocess.run(['sips', '-z', '192', '192', os.path.join(d, 'icon.png'), '--out', icon], check=True, stdout=subprocess.DEVNULL)
    icon = 'data:image/png;base64,' + base64.b64encode(open(icon, 'rb').read()).decode()
wasm = base64.b64encode(gzip.compress(open(os.path.join(d, 'geo.wasm'), 'rb').read(), 9, mtime=0)).decode()
def rep(a, b):
    global h
    assert h.count(a) == 1, (a, h.count(a))
    h = h.replace(a, b)
rep('<link rel="manifest" href="manifest.json">\n', '')
rep('<link rel="icon" href="icon.png">', f'<link rel="icon" href="{icon}">')
rep('src="icon.png"', f'src="{icon}"')
rep('<link rel="stylesheet" href="style.css">', '<style>\n' + read('style.css') + '</style>')
h, k = re.subn(r"<script>\n// 从磁盘直接打开.*?</script>\n", lambda m: '', h, flags=re.S)
assert k == 1
rep('<script src="vendor/tex-svg-full.js"></script>', '<script>' + safe(read('vendor/tex-svg-full.js')) + '</script>')
rep('<script type="module" src="app.js"></script>', f'''<script id="wasm" type="text/plain">{wasm}</script>
<script>window.GEO_WASM = async () => {{
  const e = document.getElementById('wasm'), b = Uint8Array.from(atob(e.textContent), c => c.charCodeAt(0)); e.remove()
  return new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer()
}}</script>
<script type="module">
{safe(js)}</script>''')
h = h.replace('<!doctype html>', '<!doctype html>\n<!-- GeoSketch 网页版（单文件）。许可证见 https://github.com/Allen-Lofy/GeoSketch ；内含 MathJax 3.2.2（Apache License 2.0） -->', 1)
open(os.path.join(d, 'GeoSketch.html'), 'w', encoding='utf-8').write(h)
