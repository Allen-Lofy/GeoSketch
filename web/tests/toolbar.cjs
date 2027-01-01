// 第 27 批：浮窗、两边拖宽、只看画布、管理工具栏。先运行 web/build.sh；SHOTS=文件夹 存截图。
const { chromium } = require('playwright'), path = require('path'), { pathToFileURL } = require('url'), out = process.env.SHOTS
let bad = 0
;(async () => {
  const b = await chromium.launch({ channel: 'chrome' }), ok = (n, v) => { if (!v) bad++; console.log(v ? 'ok  ' : 'FAIL', n) }
  const mk = async (w, h, o = {}) => { const c = await b.newContext({ viewport: { width: w, height: h }, colorScheme: o.dark ? 'dark' : 'light' }); const p = await c.newPage(); p.setDefaultTimeout(8000); p.on('pageerror', e => { bad++; console.log('ERR', e.message) }); p.on('dialog', d => d.accept())
    await p.addInitScript(win => { if (window !== top) return; localStorage['geosketch-intro-shown'] ??= '1'; localStorage['geosketch.guideShown'] ??= '{"v":"layout-1"}'; if (!win) return; Object.defineProperty(navigator, 'platform', { value: 'Win32' })
      const L = [{ id: 1, title: '图纸 1' }, { id: 3, title: '图纸 2' }]; window.geoNative = { slot: 1, first: true, name: '图纸 1', version: '0.5.4', title() {}, theme: async () => {}, window: async () => {}, tab: async () => ({ list: L, now: 1, x: null }), newWindow: async () => {} } }, !o.web)
    await p.goto(pathToFileURL(path.join(__dirname, '../../build/web-dist/GeoSketch.html')).href); await p.waitForFunction(() => window.geo && !document.getElementById('app').hidden)
    await p.waitForTimeout(250); await p.keyboard.press('Escape'); await p.evaluate(([ws, one, d3]) => { geo.call('workspace', { v: ws }); if (one) geo.call('toggleSingle'); d3 ? geo.call('newSpace') : geo.call('script', { v: 'A = (-1,3)\nB = (-3,-1)\nC = (3,-1)\nt = polygon(A,B,C)\nk = circle3(A,B,C)' }) }, [o.ws ?? 'builtin.standard', o.one, o.d3]); await p.waitForTimeout(400); return p }
  const shot = async (p, n) => { if (out) await p.screenshot({ path: out + '/' + n + '.png' }) }
  const S = p => p.evaluate(() => geo.call('state', { p: [0, 0] })), lay = async p => JSON.stringify((await S(p)).manage.sections)
  const drag = async (p, from, to, x = .5, y = .5) => { const a = await p.locator(from).boundingBox(), c = await p.locator(to).boundingBox(); await p.mouse.move(a.x + a.width / 2, a.y + a.height / 2); await p.mouse.down(); await p.mouse.move(a.x + a.width / 2 + 9, a.y + a.height / 2 + 4); await p.mouse.move(c.x + c.width * x, c.y + c.height * y, { steps: 4 }); await p.mouse.move(c.x + c.width * x + 1, c.y + c.height * y); await p.mouse.up(); await p.waitForTimeout(120) }
  const float = async (p, m) => { await p.click(`#menus [data-m=${m}]`); await p.click('.menu >> text=展开成浮窗'); await p.waitForTimeout(150) }
  const box = (p, s) => p.locator(s).boundingBox()
  await Promise.all([
    (async () => { const p = await mk(1280, 800); await float(p, '构造'); await float(p, '变换'); await shot(p, 'w-float')
      const g = await box(p, '.float[data-m=构造] .grip'); await p.mouse.move(g.x + 20, g.y + 20); await p.mouse.down(); await p.mouse.move(g.x + 2000, g.y + 2000, { steps: 4 }); await p.mouse.up(); await p.waitForTimeout(150)
      const f = await box(p, '.float[data-m=构造]'), w = await box(p, '#wrap'); ok('拖到右下角停在画布里', f.x + f.width <= w.x + w.width && f.y + f.height <= w.y + w.height && f.y > w.y + w.height - f.height - 20)
      await p.setViewportSize({ width: 900, height: 620 }); await p.waitForTimeout(250); const f2 = await box(p, '.float[data-m=构造]'), w2 = await box(p, '#wrap'); ok('窗口变小还在画布里', f2.x >= w2.x && f2.x + f2.width <= w2.x + w2.width && f2.y + f2.height <= w2.y + w2.height); await shot(p, 'w-float-900')
      ok('刚拖过的在上面', await p.evaluate(() => [...document.querySelectorAll('.float')].at(-1).dataset.m) === '构造')
      await p.click('.float[data-m=构造] button[data-t=perpBisector]'); ok('点工具', await p.evaluate(() => geo.call('state', { p: [0, 0] }).tool) === 'perpBisector')
      await p.click('.float[data-m=构造] .x'); await p.waitForTimeout(100); ok('收起', await p.locator('.float').count() === 1)
      await p.setViewportSize({ width: 760, height: 560 }); await p.waitForTimeout(250); const f3 = await box(p, '.float'), s3 = await box(p, '#side'); ok('760 宽时不被右侧栏挡住', f3.x + f3.width <= s3.x); await shot(p, 'w-float-760') })(),
    (async () => { const p = await mk(1280, 800, { dark: true, web: true }); await p.click('#b-input'); await p.waitForTimeout(250); const s0 = await box(p, '#side'); ok('打开输入区，画布够宽，右侧栏还在', !!s0)
      await shot(p, 'w-input')
      const g = await box(p, '#input-grip'); await p.mouse.move(g.x + 4, 400); await p.mouse.down(); await p.mouse.move(g.x + 150, 400, { steps: 5 }); await p.mouse.up(); await p.waitForTimeout(150)
      const i = await box(p, '#input'); ok('输入区拖宽 ' + i.width, i.width > 380); await shot(p, 'w-input-wide')
      await p.mouse.move(i.x + i.width, 400); await p.mouse.dblclick(i.x + i.width, 400); await p.waitForTimeout(150); ok('双击恢复', (await box(p, '#input')).width === 288)
      const q = await box(p, '#side-grip'); await p.mouse.move(q.x + 4, 400); await p.mouse.down(); await p.mouse.move(q.x - 100, 400, { steps: 5 }); await p.mouse.up(); await p.waitForTimeout(150); ok('右侧栏拖宽 ' + (await box(p, '#side')).width, (await box(p, '#side')).width > 380)
      await p.reload(); await p.waitForFunction(() => window.geo && !document.getElementById('app').hidden); await p.waitForTimeout(300); ok('重新打开记得宽度', (await box(p, '#side')).width > 380) })(),
    (async () => { const p = await mk(1100, 720); ok('窄窗口右侧栏在', await p.isVisible('#side')); await p.click('#b-input'); await p.waitForTimeout(300); ok('打开输入区收起右侧栏', !await p.isVisible('#side')); await p.click('#b-input'); await p.waitForTimeout(300); ok('关掉再放回来', await p.isVisible('#side'))
      await p.keyboard.press('Control+Alt+f'); await p.waitForTimeout(250); ok('只看画布', !await p.isVisible('#tools') && !await p.isVisible('#status') && !await p.isVisible('#side')); await shot(p, 'w-bare')
      await p.keyboard.press('Escape'); await p.waitForTimeout(200); ok('Esc 回来', await p.isVisible('#tools') && await p.isVisible('#side'))
      await p.click('#menus [data-m=显示]'); await p.waitForTimeout(150); await shot(p, 'w-menu') })(),
    (async () => { const p = await mk(1280, 800)
      await p.click('#palette [data-t=circle]', { button: 'right' }); await p.waitForTimeout(100); const t = await p.locator('.menu').innerText(); ok('平时右键没有“去掉”', !t.includes('去掉') && t.includes('管理工具栏')); await p.click('.menu >> text=管理工具栏…'); await p.waitForTimeout(250)
      await shot(p, 'm-std'); const was = await lay(p)
      await p.click('#palette .locked[data-t=circle]'); ok('固定的格子点不掉', await lay(p) === was); ok('有提示', (await S(p)).hint.includes('固定'))
      await p.fill('#tp-q', '中点'); await p.waitForTimeout(100); await drag(p, '#tp-list [data-t=midpoint]', '#palette .cell[data-t=slider]', .2); ok('拖到自选最前', JSON.parse(await lay(p))[2][0][0] === 'midpoint')
      await drag(p, '#palette .cell[data-t=midpoint]', '#palette .locked[data-t=circle]'); ok('拖不进固定部分', JSON.parse(await lay(p))[2].flat().includes('midpoint'))
      await p.click('#managebar >> text=恢复原样'); await p.waitForTimeout(150); ok('恢复原样', await lay(p) === was)
      await p.click('#managebar >> text=撤销'); await p.waitForTimeout(150); ok('恢复也能撤销', JSON.parse(await lay(p))[2].flat().includes('midpoint'))
      await p.click('#managebar >> text=另存一套'); await p.waitForTimeout(200); ok('另存后都能改', await p.locator('#palette .locked').count() === 0); await shot(p, 'm-copy')
      await p.keyboard.press('Escape'); await p.waitForTimeout(150); ok('Esc 完成', !(await S(p)).manage && !await p.isVisible('#toolpanel')) })(),
    (async () => { const p = await mk(1280, 800, { ws: 'builtin.common', web: true }); await p.click('#b-tools'); await p.waitForTimeout(100); await shot(p, 'm-panel'); await p.click('#tp-manage'); await p.waitForTimeout(250); const was = await lay(p), groups = JSON.parse(was)
      // 故意去掉五个，再一个个拖回原位
      const gone = [[0, 1], [0, 3], [1, 0], [2, 2], [4, 3]].map(([s, g]) => ({ s, g, t: groups[s][g] }))
      for (const x of gone) { await p.hover(`#palette [data-t=${x.t[0]}]`); await p.click(`#palette [data-t=${x.t[0]}] .minus`) }
      await p.waitForTimeout(150); ok('去掉五格', JSON.parse(await lay(p)).flat(2).length === groups.flat(2).length - gone.flatMap(x => x.t).length); await shot(p, 'm-gone')
      for (const x of gone) { const next = groups[x.s].slice(x.g + 1).find(g => !gone.some(y => y.t[0] === g[0] && gone.indexOf(y) > gone.indexOf(x)))
        for (const t of x.t) { await p.fill('#tp-q', ''); await p.locator(`#tp-list [data-t=${t}]`).scrollIntoViewIfNeeded(); await drag(p, `#tp-list [data-t=${t}]`, next ? `#palette .cell[data-t=${next[0]}]` : `#palette .g:nth-child(${x.s + 1}) .dropslot`, next ? .2 : .5) }
        for (const t of x.t.slice(1)) { await p.click(`#palette [data-t=${t}]`, { button: 'right' }); await p.click('.menu >> text=/收成一格/'); await p.waitForTimeout(60) } }
      ok('拖回原样', await lay(p) === was)
      await p.click('#palette [data-t=circle]', { button: 'right' }); await p.waitForTimeout(80); await shot(p, 'm-menu'); await p.click('.menu >> text=上移'); await p.waitForTimeout(120); ok('右键上移', await lay(p) !== was)
      await p.click('#managebar >> text=撤销'); await p.waitForTimeout(120); ok('撤销一步', await lay(p) === was)
      await p.click('#managebar >> text=完成'); await p.waitForTimeout(150); await p.reload(); await p.waitForFunction(() => window.geo && !document.getElementById('app').hidden); ok('重新打开不在管理中', !(await S(p)).manage) })(),
    (async () => { const p = await mk(1280, 800, { one: true, dark: true }); await p.evaluate(() => geo.call('manage', { v: '{"op":"begin"}' })); await p.keyboard.press('Shift'); await p.waitForTimeout(400); await shot(p, 'm-one')
      await drag(p, '#palette .cell[data-t=custom]', '#palette .cell[data-t=slider]', .5, .2); ok('单栏上下拖', JSON.parse(await lay(p)).at(-1)[0][0] === 'custom') })(),
    (async () => { const p = await mk(1000, 680, { d3: true }); await p.click('#menus [data-m=显示]'); await p.click('.menu >> text=管理工具栏…'); await p.waitForTimeout(250); const c = (await S(p)).manage.sections[0].at(-1); await p.click(`#palette [data-t=${c[0]}] .minus`); await p.waitForTimeout(150); ok('三维：去掉的列在上面', (await S(p)).manage.pool.length === c.length); await shot(p, 'm-3d')
      await p.click('#managebar >> text=恢复原样'); await p.waitForTimeout(150); ok('三维恢复', !(await S(p)).manage.pool.length) })(),
    (async () => { const p = await mk(800, 560, { web: true }); await p.evaluate(() => geo.call('manage', { v: '{"op":"begin"}' })); await p.keyboard.press('Shift'); await p.waitForTimeout(400); await shot(p, 'm-small')
      await p.evaluate(() => { geo.call('manage', { v: '{"op":"end"}' }); geo.call('settingsPage', { x: 7 }) }); await p.keyboard.press('Shift'); await p.waitForTimeout(150); await p.keyboard.press('Meta+,'); await p.waitForTimeout(200) })(),
  ])
  await b.close(); process.exit(bad ? 1 : 0)
})().catch(e => { console.log('ERR', e.message.split('\n').slice(0, 3).join(' ')); process.exit(1) })
