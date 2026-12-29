// 先运行 web/build.sh，再用装有 Playwright 和 Chrome 的 Node 环境执行 node web/tests/interaction.cjs。
// 在独立页面截获写入，不改系统剪贴板。单文件版走浏览器接口，多文件版走 Windows 的 JS 接口。
const assert = require('node:assert/strict')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { chromium } = require('playwright')
const site = path.resolve(__dirname, '../../build/web-dist')

// 可把 Windows 包解压后的 site 目录作为参数，直接检查随包发布的脚本和内核。
const windowsSite = process.argv[2] ? path.resolve(process.argv[2]) : site

// 导出 PDF：汉字、公式里的汉字、颜色、虚线、填充都不出错
async function checkPDF(page, native) {
  const wait = native ? null : page.waitForEvent('download')
  const got = await page.evaluate(async native => {
    let file; if (native) geoNative.exportFile = async f => { file = f; return true }
    geo.call('script', { v: 'f = function("x^2")\ng = function("x+2")\nr = region(f, g, -1, 2)\nA = point(0, 1)\nB = point(2, 0)\ns = segment(A, B) [dash=dashed]\nT = text(1, 3) [label="如图，\\color{red}{\\vec{a}} 的值为 \\text{最大}"]' })
    geo.call('run', { v: 'cmd:exportPDF' }); return file
  }, native)
  const file = await wait, b = native ? Buffer.from(got.data, 'base64') : require('node:fs').readFileSync(await file.path())
  assert.equal((got?.name ?? file.suggestedFilename()).slice(-4), '.pdf'); assert.ok(b.length > 3000 && b.subarray(0, 5).toString() === '%PDF-' && b.includes('/Subtype/Image') && b.subarray(-6).toString() === '%%EOF\n')
  await page.evaluate(() => geo.call('new'))
}

// 插件里的程序：装的时候要允许，填参数，作图，导出，读文件；死循环停得下来，出不去
async function checkPluginCommands(page) {
  const side = page.locator('#side'), modal = page.locator('#modal'), names = () => page.evaluate(() => JSON.parse(geo.call('save')).objects.map(o => o.name))
  const install = async (code, ok = '安装') => {
    assert.equal(await page.evaluate(v => { const r = geo.call('installPlugin', { v }); geo.call('state', { p: [0, 0] }); return r }, code), '')
    await modal.getByText('看程序').waitFor()
    assert.ok(await page.locator('#sheet-ok').isDisabled(), '没勾允许不能装')
    await modal.locator('.tog', { hasText: '允许运行' }).locator('input').click()
    await modal.getByRole('button', { name: ok, exact: true }).click()
    await modal.waitFor({ state: 'hidden' })
  }
  const menu = async t => { await page.locator('#menus button', { hasText: '插件' }).click(); if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-menu.png' }); await page.getByText(t, { exact: true }).last().click() }
  await page.evaluate(() => { geo.call('new'); geo.call('input', { v: 'A = (0, 0)' }) })
  await install(`// @name 一圈点
// @help 围着选中的点放一圈
// @param n:int 6 1..50 个数
function run(geo) {
  const [a] = geo.selected('point')
  if (!a) throw new Error('先选中一个点')
  return Array.from({ length: geo.params.n }, (_, i) => geo.unique('A') + ' = (' + geo.num(a.x + Math.cos(i)) + ', ' + geo.num(a.y + Math.sin(i)) + ')').join('\\n')
}`)
  await menu('一圈点…')
  await modal.locator('input').first().fill('0')
  await modal.getByText('不能小于 1').waitFor()
  assert.ok(await page.locator('#sheet-ok').isDisabled())
  await modal.locator('input').first().fill('5')
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-run.png' })
  await page.locator('#sheet-ok').click()
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 6)
  assert.deepEqual(await names(), ['A', 'A1', 'A2', 'A3', 'A4', 'A5'])
  await page.evaluate(() => geo.call('undo'))
  // 别处（MCP、别的窗口）改了“显示右侧属性栏”，开着的窗口马上跟着变
  for (const on of [false, true]) {
    await page.evaluate(on => dispatchEvent(new StorageEvent('storage', { key: 'geosketch.appSettings', newValue: JSON.stringify({ v: btoa(JSON.stringify({ showInspector: on })) }) })), on)
    await page.waitForFunction(on => document.getElementById('side').hidden === !on, on, { timeout: 3000 })
  }
  assert.deepEqual(await names(), ['A'], '一次运行是一步撤销')
  // 出不去、停得下来，之后还能用
  await install(`// @name 试试外面
async function run() {
  const open = []
  const t = async (n, f) => { try { await f(); open.push(n) } catch {} }
  await t('fetch', () => fetch('https://example.com/', { mode: 'no-cors' }))
  await t('自己', () => fetch(location.href))
  await t('import', () => importScripts('https://example.com/a.js'))
  await t('socket', () => new Promise((ok, no) => { const s = new WebSocket('wss://example.com/'); s.onopen = ok; s.onerror = no }))
  await t('db', () => new Promise((ok, no) => { const d = indexedDB.open('x'); d.onsuccess = ok; d.onerror = no }))
  for (const n of ['window', 'document', 'localStorage', 'geoNative', 'chrome']) if (typeof globalThis[n] !== 'undefined') open.push(n)
  throw new Error('通的有' + open.length + '个' + open)
}`)
  await menu('试试外面')
  await page.evaluate(() => geo.call('tool', { v: 'custom' }))
  await side.getByText('通的有0个', { exact: true }).waitFor()
  await install('// @name 死循环\nfunction run() { for (;;) {} }')
  await menu('死循环')
  await side.getByText('还没算完').waitFor({ timeout: 9000 })
  // 自己写一个：写错了说明原因，存下来就能用
  await page.evaluate(() => geo.call('newPlugin'))
  await modal.locator('textarea').fill('function run() {}')
  await modal.locator('.warn', { hasText: '@name' }).waitFor()
  assert.ok(await page.locator('#sheet-ok').isDisabled())
  await modal.locator('textarea').fill("// @name 读表格\n// @kind import csv\nfunction run(geo) { return geo.file.text.trim().split('\\n').map(l => { const [n, x, y] = l.split(','); return n + ' = (' + x + ', ' + y + ')' }).join('\\n') }")
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-code.png' })
  const chooser = page.waitForEvent('filechooser')
  await page.locator('#sheet-ok').click()
  await (await chooser).setFiles({ name: 'a.csv', mimeType: 'text/csv', buffer: Buffer.from('A,1,2\nQ,3,4\n') })
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 3)
  const now = await names()
  assert.ok(now.includes('Q') && new Set(now).size === 3, String(now))
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-side.png' })
  // 导出的命令也在导出菜单里
  await install("// @name 存成文字\n// @kind export txt\nfunction run(geo) { return geo.shapes.length + ' 个图形' }")
  await page.locator('#b-export').click()
  await page.getByText('存成文字…', { exact: true }).waitFor()
  await page.keyboard.press('Escape')
  await page.evaluate(() => { for (const k of ['plugins', 'pluginValues']) localStorage.removeItem('geosketch.' + k) })
}

// 两个点之间传颜色。拦下文本剪贴板的默认动作，只在本页保存选区，不碰系统剪贴板。
async function checkColorInput(page, native) {
  const canvas = page.locator('#canvas'), field = page.locator('.menu.colors input.hex')
  const open = async () => {
    await page.locator('#p-i button.swatch[aria-label="颜色"]').click()
    await field.focus()
    await field.press('ControlOrMeta+a')
  }
  const read = () => page.evaluate(() => JSON.parse(geo.call('save')).objects.map(({ style: { color: c } }) =>
    [c.r, c.g, c.b].map(x => Math.round(x * 255).toString(16).padStart(2, '0')).join('')))
  const text = async cmd => {
    const key = { copy: 'c', cut: 'x', paste: 'v' }[cmd]
    const handled = await page.evaluate(([cmd, key]) => {
      const input = document.activeElement
      const ok = input.dispatchEvent(new KeyboardEvent('keydown', { key, ctrlKey: true, bubbles: true, cancelable: true }))
      if (!ok || !input.matches('.menu.colors input:focus')) return false
      const data = new DataTransfer()
      if (cmd === 'paste') data.setData('text/plain', window.testHex)
      if (!input.dispatchEvent(new ClipboardEvent(cmd, { clipboardData: data, bubbles: true, cancelable: true }))) return false
      if (cmd !== 'paste') window.testHex = input.value.slice(input.selectionStart, input.selectionEnd)
      if (cmd === 'paste') document.execCommand('insertText', false, data.getData('text/plain'))
      if (cmd === 'cut') document.execCommand('delete')
      return true
    }, [cmd, key])
    assert.ok(handled, cmd + ' 应留给颜色框')
  }
  await page.evaluate(() => { geo.call('new'); geo.call('tool', { v: 'point' }) })
  const a = { x: 270, y: 290 }, b = { x: 480, y: 390 }
  for (const position of [a, b]) await canvas.click({ position })
  await page.evaluate(() => geo.call('tool', { v: 'select' }))
  await canvas.click({ position: a })
  await open()
  await field.pressSequentially('b34e91', { delay: 35 })
  assert.equal((await read())[0], 'b34e91')
  await field.press('ControlOrMeta+a')
  await text('copy')
  await field.press('Enter')
  await field.waitFor({ state: 'detached' })
  await canvas.click({ position: b })
  await open()
  await text('paste')
  assert.deepEqual(await read(), ['b34e91', 'b34e91'])
  await field.press('ControlOrMeta+a')
  await text('cut')
  assert.equal(await field.inputValue(), '')
  await field.pressSequentially('abc')
  assert.deepEqual(await read(), ['b34e91', 'aabbcc'])
  await field.press('ControlOrMeta+a')
  await field.pressSequentially('#16b8d4')
  assert.deepEqual(await read(), ['b34e91', '16b8d4'])
  await field.press('ControlOrMeta+z')
  assert.ok(await field.evaluate(n => n === document.activeElement))
  assert.equal((await read()).length, 2)
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/color-' + native + '.png' })
  await field.press('Escape')
  await field.waitFor({ state: 'detached' })
  assert.equal(await page.evaluate(() => copies.length), 0)
  await page.evaluate(() => document.dispatchEvent(new ClipboardEvent('copy')))
  await page.waitForFunction(() => copies.length === 1)
  await page.evaluate(() => { copies.length = 0; window.vectors = []; window.emfs = []; geo.call('new') })
}

async function checkImageAngle(page, native) {
  // 非对称图案，截图能看出是否镜像。
  await page.evaluate(() => {
    const c = document.createElement('canvas')
    c.width = 360; c.height = 180
    const g = c.getContext('2d')
    g.fillStyle = '#21458a'; g.fillRect(0, 0, 360, 180)
    g.fillStyle = '#ffbd45'; g.fillRect(0, 0, 60, 60)
    g.fillStyle = 'white'; g.font = 'bold 36px sans-serif'; g.fillText('GeoSketch', 80, 110)
    geo.call('import', { v: c.toDataURL().split(',')[1] })
  })
  const angle = page.locator('#p-i .row', { hasText: '角度（°）' }).locator('input')
  await angle.fill('30')
  await angle.press('Enter')
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects[0]?.definition.image._0.angle === 30)
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/image-' + native + '.png' })
  // Windows 的 EMF 接收同一份 SVG，以左上、右上、左下三角确定图片的位置和方向。
  const result = await page.evaluate(win => {
    const format = v => {
      geo.call('openSettings')
      geo.call('settingsPage', { x: 4 })
      const row = geo.call('state', { p: [0, 1] }).settings.find(r => r.s === '⌘C 拷贝为')
      geo.call('act', { k: row.k, v })
      geo.call('saveSettings')
    }
    if (win) format('1')
    const copy = geo.call('copy', win ? {} : { v: 'svg' })
    if (win) format('0')
    const image = new DOMParser().parseFromString(copy.svg, 'image/svg+xml').querySelector('image')
    const matrix = image.getAttribute('transform').slice(7, -1).split(' ').map(Number)
    return { matrix, emf: !!copy.emf, png: image.getAttribute('xlink:href').startsWith('data:image/png;base64,iVBOR') }
  }, native)
  assert.equal(result.emf, native)
  assert.ok(result.png)
  const [a, b, c, d] = result.matrix
  assert.ok(a > 0 && d > 0 && Math.abs(b / a + Math.tan(Math.PI / 6)) < 1e-5)
  assert.ok(Math.abs(c / d - Math.tan(Math.PI / 6)) < 1e-5)
  await page.evaluate(() => geo.call('new'))
}

// 画出 45° 的 ang1，保持角标记选中，像录屏里那样点旋转、点顶点。
async function checkRotationInput(page) {
  const canvas = page.locator('#canvas')
  const vertex = { x: 300, y: 420 }
  await page.click('#palette [data-t="angleMark"]')
  for (const position of [{ x: 500, y: 420 }, vertex, { x: 500, y: 220 }]) await canvas.click({ position })
  await page.click('#palette [data-t="rotate"]')
  await canvas.click({ position: vertex })
  const field = page.locator('#sheet-rows input[type=text]')
  const ok = page.locator('#sheet-ok')
  await field.fill('90-')
  await page.locator('#sheet-ok:disabled').waitFor()
  await page.locator('#sheet-rows select').selectOption({ label: 'ang1 (45°)' })
  await page.locator('#sheet-rows').getByText('= 45°', { exact: true }).waitFor()
  assert.equal(await field.inputValue(), '90-ang1')
  assert.ok(await ok.isEnabled())
  await field.fill('90-ang2')
  await page.locator('#sheet-ok:disabled').waitFor()
  await field.fill('')
  await field.pressSequentially('90-ang1', { delay: 40 })
  await ok.click()
  await page.locator('#modal').waitFor({ state: 'hidden' })
  const objects = await page.evaluate(() => JSON.parse(geo.call('save')).objects)
  const image = objects.find(o => o.name === "ang1'")
  assert.equal(image.definition.transformed.transform.rotate.angle, '90-ang1')
  await page.evaluate(() => geo.call('new'))
}

// 用 Windows 的剪贴板接口检查 SDE，标尺和复制都不应改动几何对象。
async function checkEE(page) {
  const result = await page.evaluate(() => {
    const error = geo.call('script', { v: 'ax = axes()\nA = (1,1)' })
    const before = geo.call('save')
    const unit = geo.call('eeImportUnit')
    const full = geo.call('tikzTex')
    geo.call('openSettings')
    geo.call('settingsPage', { x: 4 })
    const rows = geo.call('state', { p: [0, 1] }).settings
    const set = (s, v) => geo.call('act', { k: rows.find(r => r.s === s).k, v })
    set('单位', '2')
    set('每个数学单位', '20')
    set('⌘C 拷贝为', '3')
    geo.call('saveSettings')
    geoNative.tikzToWsd = async r => { window.eeTex = r.tikz; return 'test' }
    geoNative.writeSde = async r => { window.eeCopy = r; return true }
    document.dispatchEvent(new ClipboardEvent('copy'))
    return { error, before, unit, full, custom: geo.call('eeImportUnit') }
  })
  assert.equal(result.error, '')
  assert.equal(result.unit, 4000)
  assert.ok(result.full.includes('x=28.3465bp'))
  assert.equal(result.custom, 8000)
  await page.waitForFunction(() => window.eeCopy)
  // 选中了就只拷所选；剪切拷的也是剪掉的那些，不是剩下的
  const whole = await page.evaluate(() => eeTex); assert.ok(whole.includes('eeaxes'))
  for (const kind of ['copy', 'cut']) {
    const [x, y, before] = await page.evaluate(() => {
      geo.call('script', { v: 'ax = axes()\nA = point(1, 1) [label="A"]\nB = point(3, 2) [label="B"]' })
      const s = JSON.parse(geo.call('save')), v = s.view, c = document.querySelector('#canvas').getBoundingClientRect()
      return [c.left + c.width / 2 + (3 - v.center.x) * v.scale, c.top + c.height / 2 - (2 - v.center.y) * v.scale, s.objects.length]
    })
    await page.mouse.click(x, y)
    const n = [await page.evaluate(() => geo.call('state', { p: [1, 0] }).selected), before]
    assert.equal(n[0], 1, '没选中 B')
    await page.evaluate(kind => { window.eeCopy = null; window.eeTex = ''; document.dispatchEvent(new ClipboardEvent(kind)) }, kind)
    await page.waitForFunction(() => window.eeCopy)
    const [tex, left] = await page.evaluate(() => [eeTex, JSON.parse(geo.call('save')).objects.length])
    assert.ok(tex.includes('$B$') && !tex.includes('$A$') && !tex.includes('eeaxes'), kind + ' 拷的不是所选：' + tex)
    assert.equal(left, kind === 'cut' ? n[1] - 1 : n[1])
    await page.waitForTimeout(600)   // 别和下一次点击凑成双击
  }
  await page.evaluate(v => { geo.call('load', { v }); window.eeCopy = null; document.dispatchEvent(new ClipboardEvent('copy')) }, result.before)
  await page.waitForFunction(() => window.eeCopy)
  const copy = await page.evaluate(() => {
    const after = geo.call('save')
    geo.call('resetPage')
    geo.call('saveSettings')
    geo.call('settingsPage', { x: 0 })
    geo.call('new')
    return { after, tex: eeTex, data: eeCopy, unit: geo.call('eeImportUnit') }
  })
  assert.deepEqual(JSON.parse(copy.after), JSON.parse(result.before))
  assert.ok(copy.tex.includes('x=56.6929bp') && copy.tex.includes('\\eeaxes[') && copy.tex.includes('{O}|{x}|{y}'))
  assert.equal(copy.data.wsd, 'test')
  assert.equal(copy.unit, 4000)
}

// 录屏里的操作：画完线段保持原工具，滚到属性栏底部，鼠标依次停在 A、B、A。
// 画布上的点可能一直高亮，但属性行在重建后的第一帧会失去 :hover，须逐帧检查行本身。
async function checkSegmentHover(page) {
  await page.click('#palette [data-t="segment"]')
  const canvas = page.locator('#canvas')
  await canvas.click({ position: { x: 304, y: 366 } })
  await canvas.click({ position: { x: 565, y: 316 } })
  const panel = page.locator('#p-i')
  const rows = panel.locator('button.item')
  await rows.nth(1).waitFor()
  await panel.evaluate(el => { el.scrollTop = el.scrollHeight })
  for (const i of [0, 1, 0]) {
    const row = rows.nth(i)
    const name = i === 0 ? 'A' : 'B'
    assert.equal(await row.locator('b').textContent(), name)
    await row.hover({ position: { x: 65, y: 16 } })
    const result = await row.evaluate(async el => {
      const color = getComputedStyle(el).backgroundColor
      let lost = 0
      for (let frame = 0; frame < 60; frame++) {
        await new Promise(requestAnimationFrame)
        if (!el.isConnected || !el.matches(':hover') || getComputedStyle(el).backgroundColor !== color) lost++
      }
      return lost
    })
    assert.equal(result, 0, '父对象 ' + name + ' 悬停时行背景闪烁')
  }
  await page.click('#palette [data-t="select"]')
}

// 鼠标滚轮：一格一档，以光标为中心；Windows 显示缩放 150% 时 deltaY 是 66.67，也要认得出。触控板双指仍是平移
async function checkWheel(page) {
  const zoom = () => page.evaluate(() => geo.call('state', { p: [0, 0] }).zoom)
  const box = await page.locator('#canvas').boundingBox()
  const roll = (deltaY, wheelDeltaY, deltaX = 0) => page.evaluate(([deltaY, wheelDeltaY, deltaX, x, y]) => {
    const e = new WheelEvent('wheel', { deltaY, deltaX, clientX: x, clientY: y, bubbles: true, cancelable: true })
    Object.defineProperty(e, 'wheelDeltaY', { value: wheelDeltaY })
    document.getElementById('canvas').dispatchEvent(e)
    return new Promise(done => setTimeout(done, 120))
  }, [deltaY, wheelDeltaY, deltaX, box.x + 300, box.y + 200])
  assert.equal(await zoom(), 100)
  await page.mouse.move(box.x + 300, box.y + 200)
  await page.mouse.wheel(0, -100)
  await page.waitForFunction(() => geo.call('state', { p: [0, 0] }).zoom === 110)
  await page.waitForTimeout(120)
  await roll(-200 / 3, 120); assert.equal(await zoom(), 120, '显示缩放 150% 时滚轮也要能缩放')
  await roll(200 / 3, -120); assert.equal(await zoom(), 110)
  await roll(-13, 39); await roll(-40, 120, 3); assert.equal(await zoom(), 110, '触控板双指滑动不缩放')
  await roll(100, -120); assert.equal(await zoom(), 100)
  await page.evaluate(() => geo.call('run', { v: 'cmd:standardView' }))
  // 点百分比直接输入：比划条的 10% 小、比 1000% 大的也行，全角数字也认，乱填不动
  const type = async t => { await page.click('#zoom'); await page.keyboard.insertText(t); await page.keyboard.press('Enter'); return zoom() }
  for (const [t, want] of [['8', 8], ['80%', 80], ['８５', 85], ['1500', 1500], ['1', 4], ['abc', 4], ['100', 100]]) assert.equal(await type(t), want, '缩放输入 ' + t)
  await page.evaluate(() => geo.call('run', { v: 'cmd:standardView' }))
}

// 三维画板：⌘C 只拷所选的，带图片；粘回来加进当前场景。TikZ 窗口默认只要所选
async function checkCopyPart(page) {
  const r = await page.evaluate(() => {
    const count = () => JSON.parse(geo.call('save')).space.scenes.map(s => s.objects.length)
    geo.call('newSpace')
    geo.call('pasteSpace', { v: 'A = point3(0,0,0)\nB = point3(6,0,0)\ns = segment3(A,B)' })
    geo.call('pasteSpace', { v: 'C = point3(0,0,3)\nD = point3(0,2,3)\nt = segment3(C,D)' })
    const out = {}, part = geo.call('copy', {})
    out.part = [part.png.length, JSON.parse(part.objects).script ?? '']
    out.code = geo.call('spaceExport', { v: 'tikz' })
    geo.call('pasteSpace', { v: part.objects }); out.pasted = count()
    const cut = geo.call('copy', { f: true }); out.cut = [!!cut.objects, count()]
    const whole = geo.call('copy', { v: 'scene' }); out.whole = [whole.png.length, JSON.parse(whole.objects).script ?? '']
    geo.call('pasteSpace', { v: whole.objects }); out.scenes = count()
    geo.call('new')
    geo.call('script', { v: 'A = point(1, 1) [label="A"]\nB = point(3, 2) [label="B"]' })
    const code = () => geo.call('state', { p: [1, 0] }).sheet.rows.filter(r => JSON.stringify(r).includes('tikzpicture')).map(r => JSON.stringify(r)).join()
    geo.call('selectAll'); geo.call('run', { v: 'cmd:exportTikZ' }); out.all = code(); geo.call('sheetCancel'); geo.call('new')
    return out
  })
  assert.ok(r.part[0] > 500 && r.part[1].includes('C = ') && !r.part[1].includes('A = '), JSON.stringify(r.part))
  assert.ok(r.code.includes('(C)') || r.code.includes('draw')); assert.ok(!r.code.includes('coordinate (A)'))
  assert.deepEqual(r.pasted, [9]); assert.deepEqual(r.cut, [true, [6]]); assert.ok(r.whole[0] > r.part[0] / 4 && r.whole[1] === '')
  assert.deepEqual(r.scenes, [6, 6]); assert.ok(r.all.includes('$A$') && r.all.includes('$B$'))
}

// 三维工具栏：右键打开设置，拖工具换组、隐藏，保存后左边跟着变；二维的不受影响
async function checkSpaceToolbar(page) {
  const shot = async n => { if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/' + n + '.png' }) }
  const bar = () => page.locator('#palette button').evaluateAll(l => l.map(b => b.dataset.t).filter(Boolean))
  const open = async n => { await page.locator('#menus button', { hasText: '文件' }).click(); await page.getByText(n, { exact: true }).last().click(); await page.waitForTimeout(150) }
  const flat = await bar()
  await open('新建三维画板')
  await page.locator('#palette button[data-t="net"]').waitFor()
  const before = await bar(); assert.equal(before.length, 31)
  await page.locator('#palette button[data-t="text"]').click({ button: 'right' })
  await page.getByText('在工具栏中隐藏“LaTeX 文本”').click()
  await page.locator('#palette button[data-t="text"]').waitFor({ state: 'detached' })
  await page.locator('#palette button[data-t="net"]').click({ button: 'right' })
  await page.getByText('编辑三维工具栏…').click()
  const main = page.locator('#prefs .lmain'), chip = t => page.locator(`#prefs .lchip[title="${t}"]`)
  await main.waitFor()
  assert.equal(await main.locator('.lhead input').first().inputValue(), '点线面')
  assert.equal(await page.locator('#prefs .lall .lchip').count(), 1)              // 刚隐藏的在“未用的工具”里
  assert.ok(await page.locator('#prefs .lchip svg').evaluateAll(l => l.every(s => s.innerHTML.length > 10)), '有工具没有图标')
  await shot('space-prefs')
  await chip('展开图').dragTo(chip('外接球')); await chip('射线').dragTo(page.locator('#prefs .lall'), { targetPosition: { x: 40, y: 60 } })
  await page.waitForFunction(() => document.querySelectorAll('#prefs .lall .lchip').length === 2)
  await page.click('#prefs-ok')
  await page.waitForFunction(() => !document.querySelector('#palette button[data-t="ray"]'))
  const after = await bar()
  assert.equal(after.length, 29); assert.equal(after.indexOf('net') + 1, after.indexOf('circumsphere')); assert.ok(!after.includes('text'))
  await shot('space-bar')
  assert.ok(await page.locator('#prefs').isHidden()); await open('新建')
  await page.waitForFunction(() => document.querySelector('#palette button[data-t="ellipse"], #palette button[data-t="iterate"]'))
  assert.deepEqual(await bar(), flat)
  await open('新建三维画板')
  await page.locator('#palette button[data-t="net"]').waitFor(); assert.deepEqual(await bar(), after)
  await open('新建')
}

// 三维模板：放进场景 → 存成自己的 → 编辑写回 → 放进二维画板；二维画板里带“三维”标记，平面模板不在三维画板里列出
async function checkSpaceTemplates(page) {
  const r = await page.evaluate(() => {
    const st = () => geo.call('state', { p: [1, 0] })
    const cards = () => st().templates.filter(r => r.t === 'card')
    const card = n => cards().find(r => r.s === n)
    const press = k => geo.call('act', { k, v: '' })
    const out = {}
    geo.call('newSpace')
    out.names = cards().map(r => r.s)
    press(card('线面角').k)
    out.first = st().objects
    press(card('二面角').k)
    out.second = st().objects
    geo.call('undo')
    out.undone = st().objects
    press(card('线面角').o.find(x => x.s.startsWith('编辑模板')).k)
    out.editing = [st().is3D, st().objects, !!st().banner]
    press(card('线面垂直').k)
    geo.call('bannerOK')
    out.badge = card('线面角').u
    press(card('线面角').o.find(x => x.s.includes('恢复')).k)
    geo.call('sheetOK')
    out.restored = card('线面角').u
    geo.call('new')
    out.flat = [st().is3D, card('线面角').u, cards().some(r => r.s === '坐标系')]
    press(card('线面角').k)
    out.inserted = st().hint
    out.figure = st().objects
    const panel = geo.call('state', { p: [0, 0] }), rows = panel.inspector ?? panel.rows ?? []
    const button = rows.flatMap(r => [r, ...(r.o ?? [])]).find(r => (r.s ?? r.l ?? '').includes?.('转为平面图形'))
    out.keys = button ? null : JSON.stringify(Object.keys(panel)).slice(0, 900) + JSON.stringify(rows.slice(-6))
    if (button) press(button.k)
    out.flat2 = [st().objects, st().hint]
    geo.call('undo')
    out.back = st().objects
    geo.call('new')
    return out
  })
  assert.equal(r.names.length, 11); assert.ok(!r.names.includes('坐标系'))
  assert.ok(r.first > 3 && r.second > r.first); assert.equal(r.undone, r.first)
  assert.deepEqual(r.editing, [true, r.first, true])
  assert.equal(r.badge, '已修改'); assert.equal(r.restored, '')
  assert.deepEqual(r.flat, [false, '三维', true]); assert.match(r.inserted, /已放进三维图/)
  assert.equal(r.keys, null)
  assert.ok(r.flat2[0] > 10, String(r.flat2)); assert.match(r.flat2[1], /已转为平面图形/); assert.equal(r.back, r.figure)
}

// Windows 版：三维画板里也有 AI 助手。模型是假的（window.fakeAI 依次给出工具调用），走完一次提问、录视频、撤销
async function checkSpaceAssistant(page) {
  await page.evaluate(() => {
    const calls = [
      ['canvas_edit', { set: 'A = point3(0,0,0)\nB = point3(2,0,0)\nC = point3(0,2,0)\nP = point3("x(A)","y(A)",2)\ng = polygon3(A,B,C) [fill=0, width=0]\nc = pyramidFrom(g, P)' }],
      ['canvas_motion', { objects: [{ name: '视角', seconds: 0.5 }] }], ['canvas_look', {}], ['canvas_record', {}],
    ]
    window.asked = []
    geoNative.http = async r => {
      const b = JSON.parse(r.body), n = b.messages.filter(m => m.role === 'tool').length, c = calls[n]
      asked.push(b)
      const delta = c ? { tool_calls: [{ index: 0, id: 'c' + n, type: 'function', function: { name: c[0], arguments: JSON.stringify(c[1]) } }] } : { content: '画好了' }
      geoNative.onhttp({ rid: r.rid, line: 'data: ' + JSON.stringify({ choices: [{ delta }] }) })
      geoNative.onhttp({ rid: r.rid, line: 'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}' })
      geoNative.onhttp({ rid: r.rid, line: 'data: [DONE]' })
      return { status: 200, body: '' }
    }
    geo.call('newSpace')
  })
  // 快捷键和“显示”菜单走同一个请求：开、关、再用图标打开
  await page.keyboard.press('Control+k')
  await page.locator('.ai-ex').first().waitFor({ timeout: 5000 })
  await page.evaluate(() => geo.call('run', { v: 'cmd:assistant' }))
  await page.locator('.ai-ex').first().waitFor({ state: 'hidden', timeout: 5000 })
  await page.click('#b-ai')
  assert.deepEqual(await page.locator('.ai-ex').count(), 3)
  assert.match(await page.locator('.ai-ex').nth(1).textContent(), /二面角/)
  await page.fill('#ai-text', '画一个三棱锥，让视角转一圈')
  await page.press('#ai-text', 'Enter')
  await page.locator('.ai-reply').getByText('画好了').waitFor({ timeout: 30000 })
  const r = await page.evaluate(() => ({ st: geo.call('state', { p: [0, 0] }), first: asked[0], tools: asked.at(-1).messages.filter(m => m.role === 'tool').map(m => m.content) }))
  assert.equal(r.st.objects, 6)
  assert.ok(r.st.motion, '运动控制台应打开')
  assert.match(r.first.messages[0].content, /pyramidFrom/)
  assert.match(r.first.messages.at(-1).content, /\[当前画板\] 三维/)
  assert.ok(r.first.tools.some(t => t.function.name === 'canvas_motion'))
  assert.equal(r.tools.length, 4)
  assert.ok(r.tools.every(t => !t.startsWith('失败')), r.tools.join('\n'))
  assert.match(r.tools[3], /动的是 视角/)
  assert.equal(await page.locator('.ai-video video').count(), 1)
  if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT })
  await page.getByText('撤销这次修改').click()
  assert.equal(await page.evaluate(() => geo.call('state', { p: [0, 0] }).objects), 0)
  // 回到平面画板：换成平面的工具和例子，⌘K / 图标照常
  await page.evaluate(() => geo.call('new'))
  await page.click('#ai-new')
  assert.match(await page.locator('.ai-ex').first().textContent(), /外接圆/)
  await page.click('#ai-close')
}

// 曲线面板和工具分开；按类别显示；网格工具；自定义工具和插件
async function checkGroupFeatures(page, native) {
  const canvas = page.locator('#canvas'), pick = t => page.click(`#palette [data-t="${t}"]`)
  const objects = () => page.evaluate(() => JSON.parse(geo.call('save')).objects)
  const kinds = async () => (await objects()).map(o => Object.keys(o.definition)[0])
  await page.evaluate(() => geo.call('new'))
  await pick('function')
  await page.locator('#curve').waitFor()
  // 换工具：面板不动，两个按钮各亮各的
  await pick('point')
  await page.locator('#palette [data-t="point"].on').waitFor()
  const cls = t => page.locator(`#palette [data-t="${t}"]`).getAttribute('class')
  assert.ok(await page.locator('#curve').evaluate(c => !c.classList.contains('parked') && c.offsetHeight > 150))
  assert.deepEqual([await cls('function'), await cls('point')], ['open', 'on'])
  // 收成一行还能写；画布上按 Esc 只退出工具
  await page.click('#curve-park')
  await page.waitForFunction(() => document.querySelector('#curve.parked math-field[data-ready]'))
  const parked = () => page.locator('#curve').evaluate(c => [c.offsetHeight, c.querySelector('math-field').offsetWidth])
  assert.ok((await parked())[0] < 64 && (await parked())[1] > 300, '收成一行 ' + await parked())
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-row.png' })
  await page.keyboard.press('Escape')
  assert.ok(await page.locator('#curve').isVisible())
  await page.locator('#curve math-field').evaluate(m => { m.focus(); m.executeCommand('selectAll') })
  await page.keyboard.type('x+1', { delay: 20 })
  await page.keyboard.press('Enter')
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 1)
  await page.locator('#curve-ok').getByText('新建下一条').waitFor()
  await page.click('#curve-park')
  await page.waitForFunction(() => document.querySelector('#curve:not(.parked) math-field[data-ready]'))
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/c-full.png' })
  // 光标在式子框里时点一下画布，单字母快捷键就归画布；F 是面板的开关
  await page.locator('#curve math-field').first().evaluate(m => m.focus())
  await canvas.click({ position: { x: 60, y: 60 } })
  await page.keyboard.press('p')
  await page.locator('#palette [data-t="point"].on').waitFor()
  assert.ok(await page.locator('#curve').isVisible())
  await page.keyboard.press('f')
  await page.locator('#curve').waitFor({ state: 'hidden' })
  await page.locator('#palette [data-t="point"].on').waitFor()
  assert.equal((await kinds()).length, 1)
  await pick('grid')
  await canvas.click({ position: { x: 200, y: 500 } })
  assert.ok((await kinds()).includes('grid'))
  const layer = await page.evaluate(() => geo.call('layers'))
  assert.ok(layer.length >= 2 && JSON.stringify(layer).includes('坐标系和网格'))

  // 式子里用点的坐标：拖动 A，曲线跟着变；没有的点要说清楚
  await page.evaluate(() => geo.call('new'))
  await pick('point')
  await canvas.click({ position: { x: 300, y: 300 } })
  await pick('function')
  await page.waitForFunction(() => document.querySelector('#curve math-field[data-ready]'))
  const write = async t => {
    await page.locator('#curve math-field').first().evaluate(m => { m.focus(); m.executeCommand('selectAll') })
    await page.keyboard.type(t, { delay: 20 })
  }
  await write('y=x+y(Q)')
  await page.locator('#curve').getByText('画板上没有叫 Q 的点').waitFor()
  await write('y=5x+y(A)-x(A)')
  await page.locator('#curve').getByText('画板上没有叫 Q 的点').waitFor({ state: 'hidden' })
  await page.click('#curve-ok')
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 2)
  await page.click('#curve-cancel')
  await pick('select')
  const shot = () => canvas.screenshot({ clip: undefined })
  const before = await shot()
  await page.mouse.move(...await canvas.boundingBox().then(b => [b.x + 300, b.y + 300]))
  await page.mouse.down()
  await page.mouse.move(...await canvas.boundingBox().then(b => [b.x + 420, b.y + 200]), { steps: 6 })
  await page.mouse.up()
  const after = await shot()
  assert.ok(!before.equals(after))
  if (process.env.SHOTS) { require('fs').writeFileSync(process.env.SHOTS + '/fa.png', before); require('fs').writeFileSync(process.env.SHOTS + '/fb.png', after) }

  await page.evaluate(() => geo.call('new'))
  const plugin = name => JSON.stringify({ name: '测试插件', tools: [{ name, inputs: ['A', 'B'], script: 'A=(0,0)\nB=(2,0)\nM=midpoint(A,B)\nc=circle(M,A)' }] })
  assert.ok(await page.evaluate(() => geo.call('installPlugin', { v: '{}' })), '不是插件的文件要报错')
  // 装之前先列出里面有什么；装好后工具栏上有它自己的按钮
  assert.equal(await page.evaluate(v => geo.call('installPlugin', { v }), plugin('中点圆')), '')
  await page.locator('#modal').getByText('中点圆').waitFor()
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/p-install.png' })
  await page.locator('#modal').getByRole('button', { name: '安装', exact: true }).click()
  await page.locator('#palette [data-t^="plugin:"].on').waitFor()
  assert.ok(await page.locator('#palette [data-t^="plugin:"] svg').evaluate(s => s.childElementCount >= 3), '图标按作出来的图画')
  await canvas.click({ position: { x: 300, y: 300 } })
  await canvas.click({ position: { x: 420, y: 300 } })
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 4)
  // 参数：填错了说明原因，填对了下一次就用上；带的设置可以一起改
  const withParams = JSON.stringify({ name: '测试插件', version: '2', tools: [{ name: '定长圆', inputs: ['A'], script: 'A=(0,0)\nc=circleRadius(A,"@r")', params: [{ name: 'r', title: '半径', value: 2, max: 9 }] }], preset: { settings: { labelSize: 21 } } })
  assert.equal(await page.evaluate(v => geo.call('installPlugin', { v }), withParams), '')
  await page.locator('#modal').getByText('16 → 21').waitFor()
  await page.locator('#modal').getByRole('button', { name: '更新', exact: true }).click()
  await page.locator('#modal').waitFor({ state: 'hidden' })
  assert.equal(await page.locator('#palette [data-t^="plugin:"]').count(), 1)
  const radius = page.locator('#side .row', { hasText: '半径' }).locator('input')
  await radius.fill('99')
  await page.locator('#side').getByText('不能大于 9').waitFor()
  await radius.fill('3')
  await page.locator('#side').getByText('恢复默认值').waitFor()
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/p-tool.png' })
  await canvas.click({ position: { x: 600, y: 200 } })
  await page.waitForFunction(() => geo.call('save').includes('"radius":"3"') || /"radius"\s*:\s*"3"/.test(geo.call('save')))
  // 停用后按钮没了，移除后彻底没了
  await page.evaluate(() => geo.call('tool', { v: 'custom' }))
  await page.locator('#side .tog', { hasText: '测试插件' }).locator('input').click()
  await page.waitForFunction(() => !document.querySelector('#palette [data-t^="plugin:"]'))
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/p-manage.png' })
  await page.locator('#side').getByText('移除“测试插件”').click()
  await page.locator('#side').getByText('移除“测试插件”').waitFor({ state: 'hidden' })

  // 坐标写成式子的点；按条件显示
  await page.evaluate(() => { geo.call('new'); geo.call('input', { v: 'a = slider(1, 0, 5)' }); geo.call('input', { v: 'P = point("a+1", "2") [showWhen="a > 3"]' }) })
  assert.ok((await objects()).find(o => o.name === 'P').hidden)
  await page.evaluate(() => geo.call('input', { v: 'P = point("a+1", "2") [showWhen="a > 0"]' }))
  assert.ok(!(await objects()).find(o => o.name === 'P').hidden)
  await page.evaluate(() => geo.call('new'))

  if (!native) return
  // 检查更新：只提示，链接固定指向 GitHub 的发布页
  let tag = 'v9.0.1'
  await page.route('https://api.github.com/**', r => r.fulfill({ json: { tag_name: tag, html_url: 'https://example.com/' }, headers: { 'access-control-allow-origin': '*' } }))
  const menu = async () => { await page.getByRole('button', { name: '帮助', exact: true }).click(); await page.getByText('检查更新…', { exact: true }).click() }
  await menu()
  await page.locator('#update').getByText('GeoSketch 9.0.1 可以更新了').waitFor()
  assert.equal(await page.locator('#update a').getAttribute('href'), 'https://github.com/Allen-Lofy/GeoSketch/releases/tag/v9.0.1')
  await page.locator('#update').getByText('跳过这一版').click()
  await page.locator('#update').waitFor({ state: 'hidden' })
  tag = 'v0.4.2'
  const said = page.waitForEvent('dialog').then(async d => { const m = d.message(); await d.accept(); return m })
  await menu()
  assert.ok((await said).startsWith('已经是最新版'))
}

async function check(browser, native) {
  const page = await browser.newPage({ viewport: { width: 1420, height: 900 }, deviceScaleFactor: 1.25 })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.setDefaultTimeout(7000)
  await page.addInitScript(win => {
    if (window !== window.top) return // 假剪贴板和偏好只注入画板，沙盒子页面不能访问存储
    localStorage.setItem('geosketch-intro-shown', '1')
    if (win) localStorage.setItem('geosketch.aiConfig', JSON.stringify({ v: btoa(JSON.stringify({ provider: 'custom', entries: { custom: { key: '', model: 'fake', baseURL: 'http://127.0.0.1:9/v1', vision: true } }, confirms: true })) }))
    Object.defineProperty(navigator, 'platform', { value: 'Win32' })
    window.copies = []
    if (win) window.geoNative = { slot: 1, version: '0.4.2-dev+test.1224', title() {}, write: async r => { copies.push([r.png, r.flat]); (window.vectors ??= []).push(r.svg); (window.emfs ??= []).push(!!r.emf) } }
    else Object.defineProperty(navigator, 'clipboard', { value: { async write([item]) {
      const reader = new FileReader()
      reader.onload = () => copies.push([reader.result.split(',')[1]])
      reader.readAsDataURL(await item.getType('image/png'))
    } } })
  }, native)
  if (native) {
    await page.route('https://geosketch.test/**', r => r.fulfill({ path: path.join(windowsSite, new URL(r.request().url()).pathname) }))
    await page.goto('https://geosketch.test/index.html')
  } else await page.goto(pathToFileURL(path.join(site, 'GeoSketch.html')).href)
  await page.waitForFunction(() => window.geo)
  await checkWheel(page)
  await checkRotationInput(page)
  await checkColorInput(page, native)
  await checkImageAngle(page, native)
  if (!native) await checkSpaceToolbar(page)   // Windows 上新建三维画板由桌面程序开标签页，这里没有
  await checkCopyPart(page)
  if (native) await checkEE(page)
  await checkSegmentHover(page)
  assert.equal(await page.evaluate(() => geo.call('script', { v: 'A = (-2,0)\nB = (2,0)\ns = segment(A,B)\nC = midpoint(A,B)' })), '')
  const canvas = page.locator('#canvas')
  await canvas.click()
  const row = page.locator('#p-i .item').first()
  const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done()))))
  for (const label of ['父对象', '子对象']) {
    await page.locator('#p-i h3').filter({ hasText: label }).waitFor()
    await row.scrollIntoViewIfNeeded()
    await page.mouse.move(10, 10)
    await frames()
    // 统计非白色像素的深度，允许重复绘制时抗锯齿有少量舍入差别。
    const picture = () => canvas.evaluate(c => {
      // 在副本上读像素，反复读取主画布会让 Chrome 中途切换绘制后端。
      const copy = document.createElement('canvas')
      copy.width = c.width; copy.height = c.height
      const ctx = copy.getContext('2d', { willReadFrequently: true })
      ctx.drawImage(c, 0, 0)
      const pixels = ctx.getImageData(0, 0, c.width, c.height).data
      let ink = 0
      for (let i = 0; i < pixels.length; i += 4) ink += 765 - pixels[i] - pixels[i + 1] - pixels[i + 2]
      return ink / 765
    })
    const before = await picture()
    await row.hover()
    await frames()
    const highlight = await picture()
    assert.ok(Math.abs(highlight - before) > 10, label + '应高亮')
    const node = await row.elementHandle()
    for (let i = 0; i < 5; i++) {
      await frames()
      assert.ok(await node.evaluate(n => n.isConnected))
      assert.ok(Math.abs(await picture() - highlight) < 2, label + '高亮应保持')
    }
    await page.mouse.move(10, 10)
    await frames()
    assert.ok(Math.abs(await picture() - before) < 2, label + '移出应清除高亮')
    if (label === '父对象') await row.click()
  }
  await page.evaluate(() => document.dispatchEvent(new ClipboardEvent('copy')))
  await page.waitForFunction(() => copies.length === 1)
  await page.evaluate(() => geo.call('escape'))
  await page.click('#b-export')
  await page.locator('.menu .mt').getByText('拷贝', { exact: true }).click()
  await page.waitForFunction(() => copies.length === 2)
  const sizes = (await page.evaluate(() => copies)).map(group => group.map(data => {
    const png = Buffer.from(data, 'base64')
    assert.equal(png.toString('ascii', 37, 41), 'pHYs')
    assert.equal(png.readUInt32BE(41), Math.round(432 / 0.0254))
    assert.equal(png.readUInt32BE(45), png.readUInt32BE(41))
    return [png.readUInt32BE(16), png.readUInt32BE(20)]
  }))
  assert.ok(sizes[1][0][0] > sizes[0][0][0])
  if (native) {
    const views = await page.evaluate(() => vectors.map(svg => {
      const doc = new DOMParser().parseFromString(svg, 'image/svg+xml')
      return doc.documentElement.getAttribute('viewBox')?.split(' ').slice(2).map(Number)
    }))
    for (const [i, [png, flat]] of sizes.entries()) {
      assert.deepEqual(png, flat)
      assert.deepEqual(views[i], png.map(n => n / 6))
    }
    // 默认拷 PNG：不能要求画 EMF，否则 Windows 端只放 EMF，从 Word 里拷回来就不能编辑了
    assert.deepEqual(await page.evaluate(() => emfs), [false, false], '拷 PNG 时不要 EMF')
    assert.ok(await page.evaluate(async () => {
      const { find } = await import('./pixels.js')
      const result = await find(new Blob([Uint8Array.from(atob(copies[1][1]), c => c.charCodeAt(0))]))
      return JSON.parse(result).objects.length === 4
    }), '高清 PNG 仍能还原画板')
    const bitmap = await page.evaluate(() => {
      const c = document.createElement('canvas')
      c.getContext('2d').fillRect(0, 0, 30, 30)
      geo.call('import', { v: c.toDataURL().split(',')[1] })
      const r = geo.call('copy')
      return !!r.png && !r.svg
    })
    assert.ok(bitmap, '含导入位图时使用 PNG')
  }
  await page.click('[data-t=function]')
  // 第一种的名字是排好的公式
  await page.locator('#curve .seg button.on svg[aria-label="y=f(x)"]').waitFor()
  for (const mode of ['参数方程', '分段']) {
    await page.locator('#curve button').getByText(mode, { exact: true }).click()
    await page.locator('#curve .seg button.on').getByText(mode, { exact: true }).waitFor()
    await page.waitForFunction(() => document.querySelector('#curve math-field') && !document.querySelector('#curve math-field:not([data-ready])'))
    const field = page.locator('#curve math-field').first()
    await field.evaluate(m => { m.focus(); m.executeCommand('selectAll') })
    await frames()
    await page.evaluate(() => {
      const fields = [...document.querySelectorAll('#curve math-field')], m = fields[0]
      const c = document.querySelector('#canvas')
      const y = m.getBoundingClientRect().y
      const stats = { blank: 0, moved: 0, lost: 0 }
      const observer = new ResizeObserver(() => {
        if (!c.getContext('2d').getImageData(5, 5, 1, 1).data[3]) stats.blank++
      })
      observer.observe(c)
      let frame
      function sample() {
        if (fields.some(f => !f.isConnected) || document.activeElement !== m) stats.lost++
        if (Math.abs(m.getBoundingClientRect().y - y) > 1) stats.moved++
        frame = requestAnimationFrame(sample)
      }
      sample()
      window.stopSampling = () => { observer.disconnect(); cancelAnimationFrame(frame); return stats }
    })
    await page.keyboard.type(mode === '参数方程' ? 't+2+t+3' : 'x+2+x+3', { delay: 90 })
    await frames()
    assert.deepEqual(await page.evaluate(() => stopSampling()), { blank: 0, moved: 0, lost: 0 }, mode)
  }
  await checkPDF(page, native)
  await checkPluginCommands(page)
  await checkGroupFeatures(page, native)
  await checkSpaceTemplates(page)
  if (native) await checkSpaceAssistant(page)
  else assert.ok(await page.locator('#b-ai').isHidden())
  assert.deepEqual(errors, [])
  console.log(native ? 'Windows 接口' : '单文件版', sizes, '通过')
  await page.close()
}

;(async () => {
  const browser = await chromium.launch({ channel: 'chrome' })
  try { await check(browser, false); await check(browser, true) }
  finally { await browser.close() }
})().catch(e => { console.error(e); process.exitCode = 1 })
