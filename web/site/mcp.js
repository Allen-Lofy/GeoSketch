import { loadKernel, call, hooks } from './host.js'

// GeoSketch.exe --mcp 的后台页面（没有界面）：桌面程序把每条 JSON-RPC 消息发过来，内核算好再发回去
const PRE = 'geosketch.', view = window.chrome.webview, prefs = {}
for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (k.startsWith(PRE)) prefs[k.slice(PRE.length)] = localStorage.getItem(k) }
hooks.store = (k, v) => v === null ? localStorage.removeItem(PRE + k) : localStorage.setItem(PRE + k, v)
// 工具要等文件读写完才能接着算，所以用同步的接口（windows/Mcp.cs）
hooks.file = q => view.hostObjects.sync.files.Do(q)
addEventListener('storage', e => { if (e.key?.startsWith(PRE)) call('stored', { k: e.key.slice(PRE.length), v: e.newValue }) })

view.addEventListener('message', ({ data }) => {
  let out
  try { out = call('mcp', { v: data }) } catch (e) {
    let id = null; try { id = JSON.parse(data).id ?? null } catch { }
    out = id === null ? '' : JSON.stringify({ jsonrpc: '2.0', id, error: { code: -32603, message: '内核出错：' + (e.message || e) } })
  }
  view.postMessage({ reply: out })
})
try {
  await MathJax.startup.promise
  await loadKernel('geo.wasm', prefs)
  view.postMessage({ ready: true })
} catch (e) { view.postMessage({ failed: String(e.message || e) }) }
