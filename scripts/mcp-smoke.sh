#!/bin/zsh
# MCP 服务冒烟测试：在临时模板库里走一遍 初始化 → 列出 → 新建 → 查看 → 修改 → 删除 → 恢复
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="${1:-.build/debug/geosketch-mcp}"
export GEOSKETCH_HOME="$(mktemp -d)"
trap 'rm -rf "$GEOSKETCH_HOME"' EXIT

python3 - "$BIN" <<'PY'
import json, subprocess, sys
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
p.stdin.close(); p.wait()
print("\nALL OK")
PY
