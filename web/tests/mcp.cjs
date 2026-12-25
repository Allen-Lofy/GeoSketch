// Windows 版 MCP 的后台页面：用假的桌面程序接口（读写文件走同步请求）把工具走一遍
// NODE_PATH=…/node_modules node web/tests/mcp.cjs [存图片的文件夹]
const { chromium } = require('playwright'), http = require('http'), fs = require('fs'), path = require('path'), os = require('os'), assert = require('assert')
const cases = require('./mcp-cases.cjs')
const site = path.join(__dirname, '../../build/web-dist'), out = process.argv[2]
const types = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html' }
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'geosketch mcp ')), backups = path.join(dir, 'Backups')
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
      case 'app': return { path: 'C:\\GS\\GeoSketch.exe' }
      case 'backups': return { path: backups }
      case 'timestamp': return { path: '20261224-210000' }
    }
    return { error: '不认识的操作 ' + op }
  } catch (e) { return { error: e.message } }
}
;(async () => {
  const srv = http.createServer((q, r) => {
    if (q.url === '/file') { let b = ''; q.on('data', d => b += d); return q.on('end', () => r.end(JSON.stringify(file(JSON.parse(b))))) }
    const f = path.join(site, decodeURIComponent(q.url.split('?')[0]))
    if (!fs.existsSync(f)) { r.writeHead(404); return r.end() }
    r.writeHead(200, { 'content-type': types[path.extname(f)] || 'application/octet-stream' }); r.end(fs.readFileSync(f))
  }).listen(0)
  await new Promise(d => srv.on('listening', d))
  const url = `http://127.0.0.1:${srv.address().port}/`
  const b = await chromium.launch({ channel: 'chrome' }), ctx = await b.newContext(), p = await ctx.newPage()
  p.on('pageerror', e => console.log('页面出错', e.message))
  let got; const next = () => new Promise(r => got = r)
  await p.exposeFunction('hostPost', m => got?.(m))
  await p.addInitScript(() => {
    const on = []
    window.chrome.webview = { addEventListener: (_, f) => on.push(f), postMessage: m => window.hostPost(m),
      hostObjects: { sync: { files: { Do: q => { const x = new XMLHttpRequest(); x.open('POST', '/file', false); x.send(q); return x.responseText } } } } }
    window.toPage = s => on.forEach(f => f({ data: s }))
  })
  const start = next(); await p.goto(url + 'mcp.html'); const boot = await start
  assert(boot.ready, JSON.stringify(boot))
  let n = 0
  const raw = async s => { const w = next(); await p.evaluate(s => window.toPage(s), s); return (await w).reply }
  const rpc = async (method, params) => { const r = JSON.parse(await raw(JSON.stringify({ jsonrpc: '2.0', id: ++n, method, params }))); assert.equal(r.id, n); return r }
  const call = async (name, args = {}) => { const r = (await rpc('tools/call', { name, arguments: args })).result; assert(!r.isError, r.content[0].text); return r.content[0].text }

  // 协议
  const init = (await rpc('initialize', { protocolVersion: '2025-06-18' })).result
  assert(init.protocolVersion === '2025-06-18' && init.instructions.includes('Windows') && !init.instructions.includes('read_images'))
  assert.equal(await raw('{"jsonrpc":"2.0","method":"notifications/initialized"}'), '')
  assert.equal(JSON.parse(await raw('不是 JSON')).error.code, -32700)
  assert.equal(JSON.parse(await raw('{"jsonrpc":"2.0","id":"甲","method":"ping"}')).id, '甲')
  assert.equal((await rpc('nope')).error.code, -32601)
  const tools = (await rpc('tools/list')).result.tools.map(t => t.name)
  console.log('工具：', tools.join(' '))
  assert(tools.includes('draw_figures') && !tools.some(t => ['read_images', 'compare_images', 'export_animation'].includes(t)))
  assert.deepEqual((await rpc('prompts/list')).result.prompts.map(p => p.name), ['draw', 'explain'])
  assert((await rpc('prompts/get', { name: 'draw', arguments: { task: '画圆' } })).result.messages[0].content.text.includes('画圆'))

  // 存了 .geosketch 就告诉模型程序在哪；只存图片不说
  const where = 'C:\\GS\\GeoSketch.exe', tri = [{ name: '开', script: cases.tri }]
  assert((await call('create_sketch', { path: path.join(dir, '开.geosketch'), script: cases.tri })).includes(where))
  assert((await call('draw_figures', { figures: tri, output_dir: path.join(dir, '开一'), formats: ['png', 'geosketch'] })).includes(where))
  assert(!(await call('draw_figures', { figures: tri, output_dir: path.join(dir, '开二') })).includes(where))

  // 开着的窗口：MCP 改的设置、模板、工作区马上看到，而且不会写回旧的
  const win = await ctx.newPage(); await win.goto(url + 'index.html'); await win.waitForFunction(() => window.geo && geo.call('save'))
  await cases.run({ rpc, dir, mac: false, out })
  await call('create_template', { name: '窗口看得到', script: cases.tri })
  await call('change_workspace', { action: 'create', name: '窗口工作区', tools: ['点'] })
  await call('update_settings', { changes: { snapStrength: 2 } })
  await win.waitForTimeout(400)
  const seen = await win.evaluate(() => JSON.stringify([geo.call('state', { p: [1, 0] }), geo.call('workspaces')]))
  assert(seen.includes('窗口看得到'), '开着的窗口里没有新模板'); assert(seen.includes('窗口工作区'), '开着的窗口里没有新工作区')
  assert((await call('get_settings')).includes('snapStrength = 2（'), '设置被窗口写回去了')
  await b.close(); srv.close(); fs.rmSync(dir, { recursive: true })
  console.log('\n全部通过')
})().catch(e => { console.error(e); process.exit(1) })
