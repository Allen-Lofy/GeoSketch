# 把程序、界面打成一个 zip：解压就能用
import os, sys, zipfile
B = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
bin_, site = os.path.join(B, 'windows-bin'), os.path.join(B, 'web-dist')
files = {}
for n in ('GeoSketch.exe', 'GeoSketch.exe.config', 'Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'wsd-header.bin'):
    files[n] = os.path.join(bin_, n)
for n, d in (('geosketch-mcp.exe', 'windows-mcp'), ('geosketch-kernel.dll', 'windows-kernel')):
    files[n] = os.path.join(B, d, n)
loader = [os.path.join(d, 'WebView2Loader.dll') for d, _, f in os.walk(bin_) if 'WebView2Loader.dll' in f and 'x64' in d]
files['WebView2Loader.dll'] = loader[0]
# 脚本按 web/site 里有的全收：漏一个，界面就打不开
scripts = sorted(n for n in os.listdir(os.path.join(here, '..', 'web', 'site')) if n.endswith('.js'))
for n in (*scripts, 'index.html', 'style.css', 'icon.png', 'geo.wasm'):
    files['site/' + n] = os.path.join(site, n)
vendor = os.path.join(site, 'vendor')
for d, _, names in os.walk(vendor):   # 含 vendor/mathlive（可视化公式输入）和它的字体
    for n in names:
        p = os.path.join(d, n)
        files['site/vendor/' + os.path.relpath(p, vendor).replace(os.sep, '/')] = p
for n in ('LICENSE', 'LICENSE-ADDITIONAL.md', 'THIRD-PARTY-NOTICES.md'):
    files[n + ('' if '.' in n else '.txt')] = os.path.join(here, '..', n)
pkg = os.path.join(B, 'nuget', 'microsoft.web.webview2')
pkg = os.path.join(pkg, sorted(os.listdir(pkg))[-1])
for n in ('LICENSE.txt', 'NOTICE.txt'):
    files['WebView2-' + n] = os.path.join(pkg, n)
files['使用说明.txt'] = os.path.join(here, '使用说明.txt')
# 双击就能用的 MCP 检查
files['检查 MCP.bat'] = os.path.join(here, '检查 MCP.bat')
version = sys.argv[2] if len(sys.argv) > 2 else ''
out = os.path.join(B, 'GeoSketch-Windows' + ('-' + version if version else '') + '.zip')
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for n, p in sorted(files.items()):
        z.write(p, 'GeoSketch/' + n)
for n, p in sorted(files.items()):
    print(f'{os.path.getsize(p):>10}  {n}')
print(out, os.path.getsize(out))
