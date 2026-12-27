// 独立的 MCP 服务 geosketch-mcp.exe 的全部工具（用例见 web/tests/mcp-cases.cjs），分几路同时跑：
// node windows/tests/mcp.cjs [存图片的文件夹]
// GEOSKETCH_MCP：怎样启动它，JSON 数组；GEOSKETCH_MCP_DIR：测试用的文件夹 [这边的写法, Windows 的写法]。
// NO_MP4=1：不试写 MP4（Wine 里没有做完这个功能）。在 Mac 上用 Wine：GEOSKETCH_MCP='["run.sh","C:\\\\K\\\\geosketch-mcp.exe"]' GEOSKETCH_MCP_DIR='["…/drive_c/T","C:\\\\T"]'
const { spawn } = require('child_process'), fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert')
const command = JSON.parse(process.env.GEOSKETCH_MCP || JSON.stringify([path.join(__dirname, '../../build/windows-mcp/geosketch-mcp.exe')]))
const [here, there] = JSON.parse(process.env.GEOSKETCH_MCP_DIR || JSON.stringify([os.tmpdir(), os.tmpdir()])), win = there.includes('\\') ? '\\' : '/'
const cases = require('../../web/tests/mcp-cases.cjs'), parts = Number(process.env.PARTS || 5)
const one = async part => {
  const dir = path.join(here, `mcp 测试 ${process.pid}-${part}`), name = there + win + path.basename(dir)
  fs.mkdirSync(dir, { recursive: true })
  // 参数里的路径换成 Windows 的写法
  const out = v => typeof v === 'string' ? v.startsWith(dir) ? name + v.slice(dir.length).replace(/\//g, win) : v : Array.isArray(v) ? v.map(out) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, out(x)])) : v
  const child = spawn(command[0], command.slice(1), { env: { ...process.env, GEOSKETCH_HOME: name }, stdio: ['pipe', 'pipe', 'ignore'] })
  let n = 0, last = ''; const waiting = new Map(), times = []
  child.on('exit', c => { for (const [, f] of waiting) f({ error: '服务退出了 ' + c + '：' + last }); waiting.clear() })
  require('readline').createInterface({ input: child.stdout }).on('line', l => { const m = JSON.parse(l); waiting.get(m.id)?.(m); waiting.delete(m.id) })
  const rpc = (method, params) => new Promise(ok => {
    const id = ++n, text = JSON.stringify({ jsonrpc: '2.0', id, method, params: out(params) }), from = Date.now(); last = text.slice(0, 400)
    const t = setTimeout(() => { waiting.delete(id); ok({ error: '60 秒没有回答' }) }, 60000)
    waiting.set(id, m => { clearTimeout(t); times.push(Date.now() - from); ok(m) }); child.stdin.write(text + '\n')
  })
  try {
    if (!part) {
      const init = (await rpc('initialize', { protocolVersion: '2025-06-18' })).result
      assert(init.protocolVersion === '2025-06-18' && init.instructions.includes('Windows'))
      assert.equal((await rpc('nope')).error.code, -32601)
      assert.deepEqual((await rpc('prompts/list')).result.prompts.map(p => p.name), ['draw', 'redraw', 'explain'])
    }
    await cases.run({ rpc, dir, can: { images: true, mp4: !process.env.NO_MP4 }, out: part ? null : process.argv[2], part, parts })
    // 设置、模板存成了文件，画板窗口才看得到
    assert(fs.readdirSync(path.join(dir, 'Settings')).includes('templates.json'))
    const log = fs.readFileSync(path.join(dir, 'mcp.log'), 'utf8'), bad = log.split('\n').filter(l => /出错|没有画出来|没有存下来/.test(l))
    console.log(`第 ${part + 1} 路：${n} 次，中间值 ${times.sort((a, b) => a - b)[n >> 1]} 毫秒`, bad.length ? '\n记录里的问题：\n' + bad.slice(0, 8).join('\n') : '')
    return bad.length
  } catch (e) { console.error(`第 ${part + 1} 路`, e, '\n最后一条', last); return 1 }
  finally { child.stdin.end(); child.kill(); await new Promise(r => setTimeout(r, 300)); if (!process.env.KEEP) fs.rmSync(dir, { recursive: true, force: true }) }
}
Promise.all(Array.from({ length: parts }, (_, i) => one(i))).then(c => { const bad = c.some(x => x); if (!bad) console.log('全部通过'); process.exit(bad ? 1 : 0) })
