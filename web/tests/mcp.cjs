// Windows 内核里的 MCP 工具：在浏览器里走一遍，读写文件走同步请求（mcp-page.js），再看开着的画板窗口有没有跟着变。
// 真的 geosketch-mcp.exe 用 windows/tests/mcp.cjs 测
// NODE_PATH=…/node_modules node web/tests/mcp.cjs [存图片的文件夹]
const { chromium } = require('playwright'), http = require('http'), fs = require('fs'), path = require('path'), os = require('os'), assert = require('assert')
const cases = require('./mcp-cases.cjs')
const site = path.join(__dirname, '../../build/web-dist'), out = process.argv[2]
const types = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html', '.css': 'text/css' }
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'geosketch mcp ')), backups = path.join(dir, 'Backups')
const opened = [], store = { ready: true, all: {}, changed: [] }
function file({ op, path: p, to, data }) {   // 和 windows/McpFiles.cs 一样
  try {
    switch (op) {
      case 'absolute': return { path: p.startsWith('~/') ? path.join(os.homedir(), p.slice(2)) : p.startsWith('/') ? path.normalize(p) : null }
      case 'exists': return { yes: fs.existsSync(p) }
      case 'isDirectory': return { yes: fs.existsSync(p) && fs.statSync(p).isDirectory() }
      case 'read': return { data: fs.readFileSync(p).toString('base64') }
      case 'write': fs.writeFileSync(p, Buffer.from(data, 'base64')); return {}
      case 'makeDirectory': fs.mkdirSync(p, { recursive: true }); return {}
      case 'copy': fs.copyFileSync(p, to, fs.constants.COPYFILE_EXCL); return {}
      case 'remove': assert(path.dirname(p) === backups); fs.unlinkSync(p); return {}
      case 'list': return { list: fs.readdirSync(p).filter(n => n.endsWith('.' + to)).map(n => path.join(p, n)) }
      case 'open': opened.push(p); return p.includes('打不开') ? { error: '没有打开' } : {}
      case 'prefs': return { prefs: store.all }
      case 'store': if (data === null) delete store.all[p]; else store.all[p] = data; store.changed.push([p, data]); return {}
      case 'size': return { size: fs.statSync(p).size }
      case 'pictures': return { list: fs.readdirSync(p).filter(n => /\.(png|jpe?g|gif|bmp)$/i.test(n)).map(n => path.join(p, n)) }
      case 'backups': return { path: backups }
      case 'timestamp': return { path: '20261224-210000' }
    }
    return { error: '不认识的操作 ' + op }
  } catch (e) { return { error: e.message } }
}
;(async () => {
  const srv = http.createServer((q, r) => {
    if (q.url === '/file') { let b = ''; q.on('data', d => b += d); return q.on('end', () => r.end(JSON.stringify(file(JSON.parse(b))))) }
    if (q.url === '/mcp.html') { r.setHeader('content-type', 'text/html'); return r.end('<!doctype html><html lang="zh-CN"><meta charset="utf-8">' + /<script>MathJax=.*?<\/script>\n<script src="vendor\/tex-svg-full.js"><\/script>/s.exec(fs.readFileSync(path.join(site, 'index.html'), 'utf8'))[0] + '<script type="module" src="mcp-page.js"></script></html>') }
    if (q.url === '/mcp-page.js') { r.setHeader('content-type', 'text/javascript'); return r.end(fs.readFileSync(path.join(__dirname, 'mcp-page.js'))) }
    const f = path.join(site, decodeURIComponent(q.url.split('?')[0]))
    if (!fs.existsSync(f)) { r.writeHead(404); return r.end() }
    r.writeHead(200, { 'content-type': types[path.extname(f)] || 'application/octet-stream' }); r.end(fs.readFileSync(f))
  }).listen(0)
  await new Promise(d => srv.on('listening', d))
  const url = `http://127.0.0.1:${srv.address().port}/`
  const b = await chromium.launch({ channel: 'chrome' }), ctx = await b.newContext(), p = await ctx.newPage()
  p.on('pageerror', e => console.log('页面出错', e.message))
  await p.goto(url + 'mcp.html'); await p.waitForFunction(() => window.ready)
  let n = 0
  const raw = s => p.evaluate(s => window.toPage(s), s)
  const rpc = async (method, params) => { const r = JSON.parse(await raw(JSON.stringify({ jsonrpc: '2.0', id: ++n, method, params }))); assert.equal(r.id, n); return r }
  const call = async (name, args = {}) => { const r = (await rpc('tools/call', { name, arguments: args })).result; assert(!r.isError, r.content[0].text); return r.content[0].text }

  // 协议
  const init = (await rpc('initialize', { protocolVersion: '2025-06-18' })).result
  assert(init.protocolVersion === '2025-06-18' && init.instructions.includes('Windows') && init.instructions.includes('read_images'))
  assert.equal(await raw('{"jsonrpc":"2.0","method":"notifications/initialized"}'), '')
  assert.equal(JSON.parse(await raw('不是 JSON')).error.code, -32700)
  assert.equal(JSON.parse(await raw('{"jsonrpc":"2.0","id":"甲","method":"ping"}')).id, '甲')
  assert.equal((await rpc('nope')).error.code, -32601)
  const tools = (await rpc('tools/list')).result.tools.map(t => t.name)
  console.log('工具：', tools.join(' '))
  assert(['draw_figures', 'read_images', 'compare_images', 'export_animation'].every(t => tools.includes(t)))
  assert.deepEqual((await rpc('prompts/list')).result.prompts.map(p => p.name), ['draw', 'redraw', 'explain'])
  assert((await rpc('prompts/get', { name: 'draw', arguments: { task: '画圆' } })).result.messages[0].content.text.includes('画圆'))

  // 存了 .geosketch 就告诉模型用工具打开；只存图片不说
  const where = 'open_sketch', tri = [{ name: '开', script: cases.tri }]
  assert((await call('create_sketch', { path: path.join(dir, '开.geosketch'), script: cases.tri })).includes(where))
  assert((await call('draw_figures', { figures: tri, output_dir: path.join(dir, '开一'), formats: ['png', 'geosketch'] })).includes(where))
  assert(!(await call('draw_figures', { figures: tri, output_dir: path.join(dir, '开二') })).includes(where))

  const board = path.join(dir, '开.geosketch')
  await call('open_sketch', { path: board }); await call('open_sketch'); assert.deepEqual(opened, [board, ''])
  fs.copyFileSync(board, path.join(dir, '打不开.geosketch'))
  assert((await rpc('tools/call', { name: 'open_sketch', arguments: { path: path.join(dir, '打不开.geosketch') } })).result.isError)

  // 开着的窗口：MCP 改的设置、模板、工作区马上看到，而且不会写回旧的。桌面程序每秒看一次文件，这里直接转过去
  const win = await ctx.newPage()
  await win.exposeFunction('hostStore', (k, v) => { if (v === null) delete store.all[k]; else store.all[k] = v; store.changed.push([k, v, 'win']) })
  await win.exposeFunction('hostPrefs', () => ({ ready: store.ready, prefs: store.all }))
  await win.addInitScript(() => { window.geoNative = { slot: 1, version: '0.5.4', title() {}, theme() {}, mcpHello: async () => {}, prefs: () => hostPrefs(), fill: async () => {}, store: ({ k, v }) => hostStore(k, v) } })
  await win.goto(url + 'index.html'); await win.waitForFunction(() => window.geo && geo.call('save'))
  await cases.run({ rpc, dir, out })
  await call('create_template', { name: '窗口看得到', script: cases.tri })
  await call('change_workspace', { action: 'create', name: '窗口工作区', tools: ['点'] })
  await call('update_settings', { changes: { snapStrength: 2 } })
  assert(store.changed.length > 2 && !store.changed.some(c => c[0] === 'aiConfig'))
  for (const [k, v, by] of store.changed.splice(0)) if (by !== 'win') await win.evaluate(([k, v]) => geoNative.onstored({ k, v }), [k, v])
  await win.waitForTimeout(400); assert.deepEqual(store.changed, [], '窗口把收到的又写了回去')
  const seen = await win.evaluate(() => JSON.stringify([geo.call('state', { p: [1, 0] }), geo.call('workspaces')]))
  assert(seen.includes('窗口看得到'), '开着的窗口里没有新模板'); assert(seen.includes('窗口工作区'), '开着的窗口里没有新工作区')
  assert((await call('get_settings')).includes('snapStrength = 2（'), '设置被窗口写回去了')
  // 反过来：窗口里改了，MCP 下一次就用新的
  await p.evaluate(() => window.toPage({ stored: 'appSettings', value: null }))
  assert(!(await call('get_settings')).includes('snapStrength = 2（'), 'MCP 没有跟着窗口更新')
  await b.close(); srv.close(); fs.rmSync(dir, { recursive: true })
  console.log('\n全部通过')
})().catch(e => { console.error(e); process.exit(1) })
