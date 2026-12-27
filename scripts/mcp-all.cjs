// Mac 版 MCP 的全部工具（用例见 web/tests/mcp-cases.cjs）：先 swift build，再 node scripts/mcp-all.cjs [存图片的文件夹]
// 模板、备份在临时文件夹，设置写到单独的偏好域，不碰自己的
const { spawn, execFileSync } = require('child_process'), fs = require('fs'), os = require('os'), path = require('path')
// 画图每次要另开一次程序，慢：分成几路一起跑
const parts = 5
const one = part => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'geosketch mcp ')), domain = 'local.geosketch.mcpall' + process.pid + 'n' + part
  const child = spawn(path.join(__dirname, '../.build/debug/geosketch-mcp'), { env: { ...process.env, GEOSKETCH_HOME: dir, GEOSKETCH_DEFAULTS: domain, GEOSKETCH_MCP_TEST: '1' }, stdio: ['pipe', 'pipe', 'ignore'] })
  let n = 0, last = ''; const waiting = new Map()
  const stop = why => { for (const [, f] of waiting) f({ error: why }); waiting.clear() }
  child.on('exit', c => stop('服务退出了 ' + c + '：' + last))
  require('readline').createInterface({ input: child.stdout }).on('line', l => { const m = JSON.parse(l); waiting.get(m.id)?.(m); waiting.delete(m.id) })
  const rpc = (method, params) => new Promise(ok => {
    const id = ++n, text = JSON.stringify({ jsonrpc: '2.0', id, method, params }); last = text.slice(0, 400)
    const t = setTimeout(() => { waiting.delete(id); ok({ error: '60 秒没有回答' }) }, 60000)
    waiting.set(id, m => { clearTimeout(t); ok(m) }); child.stdin.write(text + '\n')
  })
  return require('../web/tests/mcp-cases.cjs').run({ rpc, dir, can: { images: true, mp4: true }, out: part ? null : process.argv[2], part, parts }).then(() => { return 0 }, e => { console.error(e); return 1 }).then(code => {
    child.stdin.end(); child.kill(); fs.rmSync(dir, { recursive: true, force: true })
    try { execFileSync('defaults', ['delete', domain], { stdio: 'ignore' }) } catch { }
    fs.rmSync(path.join(os.homedir(), 'Library/Preferences', domain + '.plist'), { force: true })
    return code
  })
}
Promise.all(Array.from({ length: parts }, (_, i) => one(i))).then(c => { if (!c.some(x => x)) console.log('全部通过'); process.exit(c.some(x => x) ? 1 : 0) })
