#!/bin/zsh
# MCP 服务冒烟测试：在临时模板库里走一遍 初始化 → 列出 → 新建 → 查看 → 修改 → 删除 → 恢复
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="${1:-.build/debug/geosketch-mcp}"
export GEOSKETCH_HOME="$(mktemp -d)"
# 设置写到单独的偏好域，测完删掉，不碰自己的设置
export GEOSKETCH_DEFAULTS="local.geosketch.smoke$$"
trap 'rm -rf "$GEOSKETCH_HOME"; defaults delete "$GEOSKETCH_DEFAULTS" >/dev/null 2>&1 || true; sleep 1; rm -f "$HOME/Library/Preferences/$GEOSKETCH_DEFAULTS.plist"' EXIT

python3 - "$BIN" <<'PY'
import base64, json, os, subprocess, sys
p = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
n = 0
def rpc(method, params=None, notify=False):
    global n
    msg = {"jsonrpc": "2.0", "method": method}
    if params is not None: msg["params"] = params
    if not notify:
        n += 1; msg["id"] = n
    p.stdin.write(json.dumps(msg, ensure_ascii=False) + "\n"); p.stdin.flush()
    if notify: return None
    r = json.loads(p.stdout.readline())
    assert r["id"] == n, r
    return r
def call(tool, **args):
    r = rpc("tools/call", {"name": tool, "arguments": args})["result"]
    text = r["content"][0]["text"]
    print(f"\n=== {tool} {'(isError)' if r['isError'] else ''}\n{text}")
    return r["isError"], text

init = rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "smoke", "version": "1"}})
assert init["result"]["protocolVersion"] == "2025-06-18"
rpc("notifications/initialized", notify=True)
tools = [t["name"] for t in rpc("tools/list")["result"]["tools"]]
print("tools:", tools)
assert rpc("ping")["result"] == {}
assert rpc("nope")["error"]["code"] == -32601

err, _ = call("list_templates", category="平面几何")
err, text = call("get_template", template="三角形外接圆"); assert not err and "perpendicularBisector" in text
script = """A = point(-2, 0)
B = point(2, 0)
P = point(0, 6)
c = circle(A, B)
t = tangent(c, P)
t2 = tangent(c, P, 1)
T1 = tangentPoint(t)
T2 = tangentPoint(t2)"""
err, text = call("validate_script", script=script); assert not err and "所有对象都能作出" in text
err, text = call("create_template", name="切线测试", category="新分类", script=script, favorite=True); assert not err
err, text = call("list_templates", favorites_only=True); assert "切线测试" in text
err, text = call("update_template", template="切线测试", script=script + "\nk = segment(T1, T2) [dash=dashed]", name="圆的切线"); assert not err
err, text = call("get_template", template="圆的切线"); assert "k = segment(T1, T2) [dash=dashed]" in text
err, text = call("create_template", name="坏脚本", script="A = point(0, 0)\nc = circle(A, B)"); assert err and "第 2 行" in text
err, text = call("update_template", template="三角形", script="A = point(0,0)\nB = point(3,0)\nC = point(0,4)\np = polygon(A, B, C)"); assert not err
err, text = call("list_templates", category="平面几何"); assert "内置·已修改" in text
err, text = call("delete_template", template="三角形"); assert "恢复默认" in text
err, text = call("delete_template", template="圆的切线"); assert "废纸篓" in text
err, text = call("restore_template"); assert "圆的切线" in text
tid = text.split("id: ")[1].strip()
err, text = call("restore_template", id=tid); assert not err
err, text = call("set_favorite", template="圆的切线", favorite=False); assert not err

# 看图、导出、文件、增量修改、测量
def raw(tool, **args): return rpc("tools/call", {"name": tool, "arguments": args})["result"]
home = os.environ["GEOSKETCH_HOME"]
r = raw("preview", script="S = solid(pyramid, sides=3)\nM = midpoint(B, C)\nd = segment(P, M)")
img = [c for c in r["content"] if c["type"] == "image"][0]
png = base64.b64decode(img["data"]); assert png[:4] == b"\x89PNG" and len(png) > 5000 and img["mimeType"] == "image/png"
r = raw("preview", template="三棱锥"); assert not r["isError"] and len(r["content"]) == 2
r = raw("preview", script="A = (0,0)", template="三棱锥"); assert r["isError"]
r = raw("preview", script="A = (0,0)\nB = foo(A)"); assert r["isError"] and "第 2 行" in r["content"][0]["text"]
f = home + "/图 1.geosketch"
err, _ = call("create_sketch", path=f, script="A = (0, 0)\nB = (4, 0)\nC = (1, 3)\np = polygon(A, B, C)\nh = foot(C, A, B)"); assert not err
err, text = call("create_sketch", path=f, script="A = (0, 0)"); assert err and "已存在" in text
err, text = call("create_sketch", path="rel.geosketch", script="A = (0, 0)"); assert err and "绝对路径" in text
err, text = call("create_sketch", path=home + "/a.txt", script="A = (0, 0)"); assert err and "扩展名" in text
err, text = call("create_sketch", path=home + "/没有/a.geosketch", script="A = (0, 0)"); assert err and "文件夹不存在" in text
err, text = call("edit_objects", path=f, set="B = (6, 0)\nk = circle(A, B) [color=red]", rename=[{"from": "h", "to": "H"}]); assert not err and "修改：B" in text and "新增：k" in text
before = open(f).read()
err, text = call("edit_objects", path=f, remove=["A"], set="Z = (1, 1)"); assert err and "依赖" in text and open(f).read() == before
err, text = call("edit_objects", path=f, remove=["k"]); assert not err
err, text = call("read_sketch", path=f); assert "B = point(6, 0)" in text and "k = circle" not in text and "H = foot(C, A, B)" in text
err, text = call("measure", path=f, expressions=["len(A,C)", "area(p)"]); assert "\\sqrt{10}" in text and "area(p) = 9" in text
err, text = call("update_sketch", path=f, script="A = (0, 0)\nB = (3, 4)\ns = segment(A, B)"); assert not err and "备份" in text
assert len(os.listdir(home + "/Backups")) == 3
for fmt, ext, magic in [("png", "png", b"\x89PNG"), ("pdf", "pdf", b"%PDF"), ("tikz", "tex", b"%")]:
    out = home + "/out." + ext
    err, text = call("export_figure", path=f, format=fmt, output=out); assert not err and open(out, "rb").read().startswith(magic)
    err, text = call("export_figure", path=f, format=fmt, output=out); assert err and "已存在" in text
err, text = call("export_figure", script="A = (0,0)\nB = (1,2)\ns = segment(A,B)", format="tikz"); assert "begin{tikzpicture}" in text
err, text = call("export_figure", path=f, format="png"); assert err
err, text = call("edit_objects", template="三角形", set="A = (0, 9)"); assert not err and "内置" in text
err, text = call("delete_template", template="三角形"); assert "恢复默认" in text
# 设置、快捷键、工作区
err, text = call("get_settings"); assert not err and "labelAuto = true" in text
err, text = call("update_settings", changes={"labelLines": True, "newBackground": "#FFF0E0"}); assert not err and "false → true" in text
err, text = call("get_settings"); assert "labelLines = true（默认 false）" in text and "#FFF0E0" in text
err, text = call("update_settings", changes={"labelLines": 5}); assert err
err, text = call("update_settings", reset=["all"]); assert not err
err, text = call("set_shortcut", action="tool:divide", combo="cmd+shift+k"); assert not err
err, text = call("get_settings"); assert "tool:divide" in text
err, text = call("set_shortcut", restore_all=True); assert not err
err, text = call("change_workspace", action="create", name="立体课", tools=["point", "segment", "立体图形", "section"], use=True); assert not err and "正在使用" in text
err, text = call("change_workspace", action="update", workspace="立体课", add=["midpoint"]); assert not err and "中点" in text
err, text = call("list_workspaces"); assert "立体课" in text and "全部工具" in text
err, text = call("change_workspace", action="delete", workspace="立体课"); assert not err and "立体课（" not in text
p.stdin.close(); p.wait()
print("\nALL OK")
PY
