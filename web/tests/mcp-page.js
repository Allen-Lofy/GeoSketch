import { loadKernel, call, hooks } from './host.js'

// 只给 mcp.cjs 用：在浏览器里跑同一个内核，当作 MCP 服务（真的服务是 windows/Mcp.cs，内核翻译成了原生代码）
hooks.file = q => { const x = new XMLHttpRequest(); x.open('POST', '/file', false); x.send(q); return x.responseText }
const ask = q => { const r = JSON.parse(hooks.file(JSON.stringify(q))); if (r.error) throw new Error(r.error); return r }
hooks.store = (k, v) => { if (k !== 'aiConfig') ask({ op: 'store', path: k, data: v }) }
window.toPage = data => data?.stored ? void call('stored', { k: data.stored, v: data.value }) : call('mcp', { v: data })
await MathJax.startup.promise
await loadKernel('geo.wasm', ask({ op: 'prefs' }).prefs)
window.ready = true
