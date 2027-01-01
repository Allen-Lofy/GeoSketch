# 把网页版合成一个文件：双击就能打开，不用联网、不用服务器
import base64, gzip, re, subprocess, sys, tempfile, os
d = sys.argv[1]
read = lambda n: open(os.path.join(d, n), encoding='utf-8').read()
safe = lambda s: s.replace('</script', '<\\/script').replace('<!--', '<\\!--')
h = read('index.html')
js = ''
# 合成一段脚本：中间几个模块各自包在函数里（内部的名字互不冲突，比如 assistant.js 和 app.js 都有 draw），只把导出的名字拿出来；
# host.js 导出的 X、mem 会在加载后改值，留在最外层；app.js 是入口，也留在最外层
modules = ('host.js', 'pixels.js', 'keypad.js', 'ui.js', 'input.js', 'problem.js', 'assistant.js', 'gif.js', 'video.js', 'plugin.js', 'tabs.js', 'floats.js', 'manage.js', 'app.js')
missing = {m for n in modules for m in re.findall(r"^import .* from '\./([\w.-]+)'", read(n), flags=re.M)} - set(modules)
assert not missing, f'单文件版漏了 {missing}：加进 modules'
for n in modules:
    s = re.sub(r'^import .*$', '', read(n), flags=re.M)
    names = re.findall(r'^export (?:const|function|async function|class) +([A-Za-z_$][\w$]*)', s, flags=re.M)
    s = re.sub(r'^export ', '', s, flags=re.M)
    if n in ('host.js', 'app.js'):
        js += s + '\n'
    else:
        js += f'const {{ {", ".join(names)} }} = (() => {{\n{s}\nreturn {{ {", ".join(names)} }}\n}})()\n'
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
# 可视化公式输入 MathLive：脚本先当文本放着，第一次用到时再运行；字体内嵌（mathlive-fonts.css 里的 --ML__static-fonts 让它不再去下载字体）
ml = os.path.join(d, 'vendor', 'mathlive')
font = lambda m: 'url(data:font/woff2;base64,' + base64.b64encode(open(os.path.join(ml, 'fonts', m.group(1)), 'rb').read()).decode() + ')'
fonts = re.sub(r'url\(fonts/([^)]+)\)', font, read('vendor/mathlive/mathlive-fonts.css'))
rep('</head>', f'<style>{fonts}</style>\n<script id="mathlive-src" type="text/plain">{safe(read("vendor/mathlive/mathlive.min.js"))}</script>\n</head>')
rep('<script type="module" src="app.js"></script>', f'''<script id="wasm" type="text/plain">{wasm}</script>
<script>window.GEO_WASM = async () => {{
  const e = document.getElementById('wasm'), b = Uint8Array.from(atob(e.textContent), c => c.charCodeAt(0)); e.remove()
  return new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer()
}}</script>
<script type="module">
{safe(js)}</script>''')
h = h.replace('<!doctype html>', '<!doctype html>\n<!-- GeoSketch 网页版（单文件）。许可证见 https://github.com/Allen-Lofy/GeoSketch ；内含 MathJax 3.2.2（Apache License 2.0）、MathLive 0.111.4（MIT License） -->', 1)
open(os.path.join(d, 'GeoSketch.html'), 'w', encoding='utf-8').write(h)
