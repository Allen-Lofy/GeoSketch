// 先运行 web/build.sh，再用装有 Playwright 和 Chrome 的 Node 环境执行 node web/tests/interaction.cjs。
// 在独立页面截获写入，不改系统剪贴板。单文件版走浏览器接口，多文件版走 Windows 的 JS 接口。
const assert = require('node:assert/strict')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { chromium } = require('playwright')
const site = path.resolve(__dirname, '../../build/web-dist')
const modKey = process.platform === 'darwin' ? 'Meta' : 'Control'   // 兼容 Playwright 1.40（尚无 ControlOrMeta）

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

// 显示条件：拖滑块，条件成立就显示，不成立就隐藏；撤销也跟着变
async function checkShowWhen(page) {
  const got = await page.evaluate(() => {
    geo.call('new')
    geo.call('script', { v: 'a = slider(1, 0, 5, 0, 0, 0)\nP = (1, 1) [showWhen="a>2"]' })
    const r = document.querySelector('canvas').getBoundingClientRect(), out = []
    const look = () => { const o = JSON.parse(geo.call('save')).objects, v = o.find(x => x.name === 'a').definition.slider.value; out.push([v > 2, !o.find(x => x.name === 'P').hidden]) }
    const drag = (from, to) => { const y = r.height / 2; geo.X.mouse(0, r.width / 2 + from, y, 0, 1, 0); geo.X.mouse(1, r.width / 2 + to, y, 0, 1, 0); look(); geo.X.mouse(2, r.width / 2 + to, y, 0, 1, 0); look() }
    look(); drag(32, 130); drag(130, 20); geo.call('undo'); look(); geo.call('new')
    return out
  })
  assert.deepEqual(got, [false, true, true, false, false, true].map(x => [x, x]))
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
    await field.press(modKey + '+a')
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
  await field.press(modKey + '+a')
  await text('copy')
  await field.press('Enter')
  await field.waitFor({ state: 'detached' })
  await canvas.click({ position: b })
  await open()
  await text('paste')
  assert.deepEqual(await read(), ['b34e91', 'b34e91'])
  await field.press(modKey + '+a')
  await text('cut')
  assert.equal(await field.inputValue(), '')
  await field.pressSequentially('abc')
  assert.deepEqual(await read(), ['b34e91', 'aabbcc'])
  await field.press(modKey + '+a')
  await field.pressSequentially('#16b8d4')
  assert.deepEqual(await read(), ['b34e91', '16b8d4'])
  await field.press(modKey + '+z')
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
  // 在转过 30° 的图上取色、单击擦图、框选留空、裁剪，再核对导出位图。
  const side = page.locator('#picture-editor'), canvas = page.locator('#picture-canvas')
  const open = async () => {
    await page.locator('#p-i').getByText('编辑图片…', { exact: true }).click()
    await canvas.waitFor()
  }
  await open()
  const use = text => side.getByText(text, { exact: true }).click()
  const r = await canvas.boundingBox()
  const scale = Math.min((r.width - 56) / (180 * Math.sqrt(3) + 90), (r.height - 56) / (180 + 90 * Math.sqrt(3)))
  const at = (x, y) => {
    const u = (x - 0.5) * 360 * scale, v = (y - 0.5) * 180 * scale
    return [r.x + r.width / 2 + u * Math.sqrt(3) / 2 - v / 2, r.y + r.height / 2 - u / 2 - v * Math.sqrt(3) / 2]
  }
  async function drag(x, y, a, b) {
    await page.mouse.move(...at(x, y)); await page.mouse.down()
    await page.mouse.move(...at(a, b), { steps: 6 }); await page.mouse.up()
  }
  const picture = () => page.evaluate(() => JSON.parse(geo.call('save')).objects[0].definition.image._0)
  await use('钢笔')
  await drag(0.25, 0.18, 0.7, 0.18)
  await use('取消')
  assert.ok(!(await picture()).patches)
  await open()
  await use('钢笔')
  await drag(0.25, 0.18, 0.7, 0.18)
  await use('荧光笔')
  await drag(0.22, 0.5, 0.75, 0.5)
  await use('撤销')
  await use('重做')
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/picture-ink-' + native + '.png' })
  await use('橡皮擦')
  await use('吸管')
  await page.mouse.click(...at(0.08, 0.84))
  await page.mouse.click(...at(0.58, 0.8))
  assert.ok(!(await picture()).patches, '草稿未提前写回')
  await use('完成')
  const [pen, marker, dot] = (await picture()).patches
  assert.ok(pen.color.a === 1 && marker.color.a > 0 && marker.color.a < 0.5)
  await open()
  assert.ok(dot.color.r > 0.95 && dot.color.b < 0.4, '旋转后的吸管取到黄色')
  await use('自动取色')
  await use('换字')
  await drag(0.204, 0.34, 0.84, 0.6)
  await page.locator('#sheet-ok').click()
  await page.locator('#modal').waitFor({ state: 'hidden' })
  await use('裁剪')
  await drag(0.1, 0.1, 0.9, 0.9)

  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/picture-edit-' + native + '.png' })
  await use('完成')
  assert.equal((await picture()).patches.length, 4)
  assert.ok(Math.abs((await picture()).crop.lo.x - 0.1) < 0.01)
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
    const png = image.getAttribute('xlink:href')
    return { matrix, emf: !!copy.emf, png, signature: png.startsWith('data:image/png;base64,iVBOR') }
  }, native)
  assert.equal(result.emf, native)
  assert.ok(result.signature)
  const bytes = Buffer.from(result.png.split(',')[1], 'base64')
  assert.ok(Math.abs(bytes.readUInt32BE(16) - 288) <= 3 && Math.abs(bytes.readUInt32BE(20) - 144) <= 3)
  await open()
  await use('恢复原图')
  await use('换字')
  await drag(0.204, 0.34, 0.84, 0.6)
  await page.waitForFunction(() => document.activeElement.matches('#sheet-rows math-field[data-ready], #sheet-rows textarea'))
  await page.keyboard.type('ABC')
  await page.keyboard.press('Enter')
  await page.locator('#modal').waitFor({ state: 'hidden' })
  await use('完成')
  assert.ok(!(await picture()).crop && (await picture()).patches.length === 1)
  const [img, label] = await page.evaluate(() => JSON.parse(geo.call('save')).objects)
  assert.equal(label.imageOwner, img.id)
  assert.equal(label.label.text, 'ABC')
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

// 样式：属性栏的按钮整块换、撤销；单独改过的留着；顶栏菜单；存成新样式后设置里能调
async function checkBoardStyles(page) {
  await page.evaluate(() => { geo.call('new'); geo.call('script', { v: 'A = (0,0)\nB = (3,0)\ns = segment(A,B)\nt = segment(A,B) [color=#FF0000, width=5]' }) })
  await page.mouse.click(640, 660)
  const look = () => page.evaluate(() => { const o = JSON.parse(geo.call('save')).objects, g = n => o.find(x => x.name === n).style; return { dot: g('A').showDot, s: g('s').lineWidth, t: g('t').lineWidth } })
  const was = await look()
  await page.locator('#p-i .chip', { hasText: '试卷' }).click()
  assert.deepEqual(await look(), { dot: false, s: 1.6, t: 5 })
  await page.locator('#p-i .chip.on', { hasText: '试卷' }).waitFor()
  await page.click('#b-undo'); assert.deepEqual(await look(), was)
  await page.click('#b-style'); await page.locator('.menu .mt', { hasText: '投影' }).first().click()
  assert.equal((await look()).s, 3.2)
  await page.click('#b-style'); await page.getByText('把这块画板存成新样式').click()
  await page.locator('#prefs-nav button.on', { hasText: '样式' }).waitFor()
  await page.locator('#prefs-rows button', { hasText: '都不填充' }).click()
  await page.click('#prefs-ok')
  await page.locator('#p-i .chip.on', { hasText: '我的样式' }).waitFor()
  await page.evaluate(() => { geo.call('settingsPage', { x: 9 }); geo.call('openSettings'); geo.call('resetPage'); geo.call('saveSettings'); geo.call('settingsPage', { x: 0 }); geo.call('new') })
}

// 展开属性栏里的一栏（已经开着就不动）
async function openFold(page, name) {
  const b = page.locator('#p-i h3.fold button', { hasText: name }); await b.waitFor()
  if (await b.getAttribute('aria-expanded') === 'false') await b.click()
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
  await openFold(page, '父对象和子对象')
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
  await page.locator('#canvas').click({ button: 'right', position: { x: 120, y: 140 } })
  await page.locator('.menu .mt', { hasText: '适应窗口' }).waitFor()
  await page.keyboard.press('Escape')
  const before = await bar(); assert.equal(before.length, 31)
  await page.locator('#palette button[data-t="text"]').click({ button: 'right' })
  assert.equal(await page.locator('.menu .mt', { hasText: '编辑三维工具栏' }).count(), 0)      // 点在工具上只有和它有关的
  assert.equal(await page.locator('.menu .mt', { hasText: '去掉' }).count(), 0)               // 平时去不掉，免得误点
  await page.locator('.menu .mt', { hasText: '管理工具栏' }).click(); await page.locator('#managebar').waitFor()
  await page.click('#palette [data-t="text"] .minus'); await page.locator('#managebar .pool button').waitFor()
  await page.locator('#managebar button', { hasText: '完成' }).click(); await page.locator('#managebar').waitFor({ state: 'detached' })
  await page.locator('#palette button[data-t="text"]').waitFor({ state: 'detached' })
  await page.evaluate(() => document.getElementById('palette').dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: 40, clientY: 200 })))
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

// 输入区：一行一个；粘贴多行；点开一行改；滑块；撤销；批量
async function checkInputArea(page) {
  const area = page.locator('#input'), objs = () => page.evaluate(() => JSON.parse(geo.call('save')).objects)
  const count = n => page.waitForFunction(n => JSON.parse(geo.call('save')).objects.length === n, n)
  const ready = s => page.waitForFunction(s => { const m = document.querySelector(s); return m?.dataset.ready && document.activeElement === m }, s)
  const NEW = '#input [data-key=new] math-field', shot = n => process.env.SHOTS && page.screenshot({ path: `${process.env.SHOTS}/in-${n}.png` })
  const fresh = async () => { const h = page.locator('#input .in-tex.hint'); await (await h.count() ? h : page.locator(NEW)).click(); await ready(NEW) }
  await page.evaluate(() => geo.call('new'))
  if (await area.isVisible()) { await page.click('#b-input'); await area.waitFor({ state: 'hidden' }) }
  await page.click('#b-input'); await ready(NEW)   // 空画板：打开就能写
  // 真的一个键一个键打进公式框
  for (const [keys, kind] of [['y=x^2', 'function'], ['x=2', 'implicit'], ['P=(0,3)', 'freePoint'], ['a=1', 'slider'], ['y=a*sin(x)', 'function'], ['正方形ABCD', 'polygon'], ['r=1+cos(θ)', 'polarCurve'], ['circle(A,B)', 'circle']]) {
    const before = (await objs()).length
    await page.keyboard.type(keys, { delay: 5 })
    await page.waitForFunction(() => { const s = geo.call('state', { p: [0, 0] }).input; return s.new && !s.problem }, null, { timeout: 4000 }).catch(async () => { throw new Error(keys + '：' + JSON.stringify(await page.evaluate(() => [document.querySelector('#input [data-key=new] math-field').value, geo.call('state', { p: [0, 0] }).input.problem]))) })
    await page.keyboard.press('Enter')
    await page.waitForFunction(n => JSON.parse(geo.call('save')).objects.length > n, before)
    const made = (await objs()).slice(before).map(o => Object.keys(o.definition)[0])
    assert.ok(made.some(k => k === kind || kind === 'implicit'), `${keys} → ${made}`)
    await page.waitForFunction(s => document.querySelector(s)?.value === '' && document.activeElement === document.querySelector(s), NEW)   // 接着写下一行
  }
  await shot('typed')
  // 写到一半：说清楚哪里不对，回车不丢字；撤销先不要正在打的字
  let n = (await objs()).length
  await page.keyboard.type('y=x+y(Q)', { delay: 5 }); await area.getByText('画板上没有叫 Q 的点').waitFor()
  await page.keyboard.press('Enter'); await page.waitForTimeout(100)
  assert.equal((await objs()).length, n); assert.ok(await page.locator(NEW).evaluate(m => m.value.length > 3))
  await page.click('#b-undo'); await area.getByText('画板上没有叫 Q 的点').waitFor({ state: 'hidden' })
  assert.equal((await objs()).length, n)
  // 粘贴多行：对的画出来，错的标红，一步撤销
  const paste = t => page.evaluate(t => { const d = new DataTransfer(); d.setData('text/plain', t); document.querySelector('#input [data-key=new] [data-f]').dispatchEvent(new ClipboardEvent('paste', { clipboardData: d, bubbles: true, composed: true, cancelable: true })) }, t)
  await page.evaluate(() => geo.call('new')); await fresh()
  await paste('y=ax^2-2x-1\ny=x-1\nP=(0,3)\nx^2/9+y^2/4=1\ny=sqrt(x-1')
  await area.getByText('5 行：画出 4 个，1 行要改').waitFor(); await area.getByText('少一个右括号').waitFor(); await count(5)
  // 改好那一行
  await area.locator('.in-row.wrong .in-tex').click(); await ready('#input .in-row.wrong math-field')
  await page.keyboard.type('y=x+5', { delay: 5 }); await page.keyboard.press('Enter'); await count(6)
  await area.locator('.in-row.wrong').waitFor({ state: 'detached' })
  await page.evaluate(() => { geo.call('undo'); geo.call('undo') }); await count(0)
  // 点一行在原处改；定义域、焦点；画布上的预览不进撤销，点画布就用上
  await fresh(); await paste('y=x^2-1\nx^2/9+y^2/4=1'); await count(2)
  await area.locator('.in-row .in-tex').first().click(); await ready('#input .in-row.open .in-head math-field')
  await area.getByText('零点').waitFor(); await area.getByText('极小值点').waitFor(); await shot('open')
  await area.getByLabel('x 到').or(area.locator('.in-box').nth(1)).first().click(); await page.keyboard.type('2'); await page.keyboard.press('Enter')
  await page.waitForFunction(() => JSON.stringify(JSON.parse(geo.call('save')).objects[0].definition).includes('2'))
  await area.locator('.in-row .in-tex').last().waitFor()
  await area.locator('.in-row').nth(1).locator('.in-tex').click(); await area.getByRole('button', { name: '焦点', exact: true }).click(); await count(4)
  await area.getByRole('button', { name: '焦点', exact: true }).click(); await count(2)
  // 圆点：显示、隐藏
  const dot = area.locator('.in-row .in-dot').first(); await dot.click()
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects[0].hidden); await dot.click()
  await page.waitForFunction(() => !JSON.parse(geo.call('save')).objects[0].hidden)
  // “＋”菜单、批量输入
  await area.locator('.in-plus').click(); await page.getByRole('menuitem', { name: '分段函数' }).click(); await count(3); await shot('piece')
  await area.locator('[data-menu=more]').click(); await page.getByRole('menuitem', { name: '批量输入…' }).click()
  await page.waitForFunction(() => document.activeElement?.matches('.in-batch textarea'))
  await page.keyboard.type('a=2\ny=ax'); await area.getByRole('button', { name: '画出来' }).click(); await count(5)
  // 滑块在行里拖
  await area.locator('input[type=range]').evaluate(i => { i.value = 3; i.dispatchEvent(new Event('input', { bubbles: true })) })
  await page.waitForFunction(() => JSON.stringify(JSON.parse(geo.call('save'))).includes('"value":3'))
  // 五十行粘贴不卡
  await page.evaluate(() => geo.call('new')); await fresh()
  const t = Date.now(); await paste(Array.from({ length: 50 }, (_, i) => i % 10 === 9 ? 'y=(x' : `y=x^2-${i}x`).join('\n')); await count(45)
  const used = Date.now() - t; assert.ok(used < 4000, '粘贴 50 行 ' + used); await shot('fifty')
  await page.evaluate(() => geo.call('new')); await page.click('#b-input'); await area.waitFor({ state: 'hidden' })
}

// 输入区和工具分开；按类别显示；网格工具；自定义工具和插件
async function checkGroupFeatures(page, native) {
  const canvas = page.locator('#canvas'), pick = t => page.click(`#palette [data-t="${t}"]`)
  const objects = () => page.evaluate(() => JSON.parse(geo.call('save')).objects)
  const kinds = async () => (await objects()).map(o => Object.keys(o.definition)[0])
  await page.evaluate(() => geo.call('new'))
  const field = '#input [data-key=new] math-field', focused = () => page.waitForFunction(s => { const m = document.querySelector(s); return m?.dataset.ready && document.activeElement === m }, field)
  await pick('function')   // 等于新写一行 y=
  await focused()
  await page.keyboard.type('x+1', { delay: 20 })
  // 换工具：输入区不动，写对了的先用上
  await pick('point')
  await page.locator('#palette [data-t="point"].on').waitFor()
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 1)
  assert.ok(await page.locator('#input').isVisible())
  // 画布上按 Esc 只退出工具；光标在框里时点一下画布，单字母快捷键就归画布
  await page.keyboard.press('Escape')
  assert.ok(await page.locator('#input').isVisible())
  await page.locator('#input .in-tex.hint').click(); await focused()
  await canvas.click({ position: { x: 60, y: 60 } })
  await page.keyboard.press('p')
  await page.locator('#palette [data-t="point"].on').waitFor()
  await page.click('#b-input')
  await page.locator('#input').waitFor({ state: 'hidden' })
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
  await focused()
  const write = async v => { await page.locator(field).evaluate(m => { m.focus(); m.executeCommand('selectAll') }); await page.keyboard.type(v, { delay: 20 }) }
  await write('y=x+y(Q)')
  await page.locator('#input').getByText('画板上没有叫 Q 的点').waitFor()
  await write('y=5x+y(A)-x(A)')
  await page.locator('#input').getByText('画板上没有叫 Q 的点').waitFor({ state: 'hidden' })
  await page.keyboard.press('Enter')
  await page.waitForFunction(() => JSON.parse(geo.call('save')).objects.length === 2)
  await page.click('#b-input'); await page.locator('#input').waitFor({ state: 'hidden' })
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
  await page.locator('#modal').getByText('20 → 21').waitFor()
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

// 吸附落点：线段从圆心拉到离圆 -9…9 像素内落到圆上；20 像素外和按住暂停吸附键（Mac 为 Alt、Windows 为 Shift）离圆 4 像素都是自由点
async function checkSnapLanding(browser, page, native) {
  const runOn = async (p, pauseKey, zooms, onlyPause = false) => {
    const box = await p.locator('#canvas').boundingBox()
    const reset = async zoom => {
      await p.evaluate(z => {
        geo.call('new')
        geo.call('script', { v: 'O = point(0, 0)\nc = circleRadius(O, "3")' })
        geo.call('run', { v: 'cmd:standardView' })
        geo.call('zoomTo', { x: z })
      }, zoom)
      await p.click('#palette [data-t="segment"]')
      return p.evaluate(() => {
        const [qx, qy] = geo.call('where', { v: 'O' })
        const scale = JSON.parse(geo.call('save')).view.scale
        return { qx, qy, rPx: 3 * scale }
      })
    }
    const drawTo = async (geom, angle, dp, holdKey = null) => {
      const ox = box.x + geom.qx, oy = box.y + box.height - geom.qy
      const dist = geom.rPx + dp
      const tx = ox + Math.cos(angle) * dist, ty = oy - Math.sin(angle) * dist
      await p.mouse.click(ox, oy)
      if (holdKey) await p.keyboard.down(holdKey)
      try {
        await p.mouse.move(tx, ty)
        await p.mouse.click(tx, ty)
      } finally {
        if (holdKey) await p.keyboard.up(holdKey)
      }
      return p.evaluate(() => {
        const objs = JSON.parse(geo.call('save')).objects
        const seg = objs.find(o => o.definition.lineThrough)
        const end = objs.find(o => o.id === seg?.definition.lineThrough.b)
        const [, , wx, wy] = end ? geo.call('where', { v: end.name }) : []
        return { def: end ? Object.keys(end.definition)[0] : '', dist: end ? Math.hypot(wx, wy) : NaN }
      })
    }
    const cases = [[-9, 0.35], [-4, 1.2], [0, 2.35], [5, 3.85], [9, 5.25]]
    for (const zoom of zooms) {
      if (!onlyPause) {
        for (const [dp, angle] of cases) {
          const g = await reset(zoom)
          const got = await drawTo(g, angle, dp)
          assert.equal(got.def, 'pointOnCircle', `缩放 ${zoom}% 偏移 ${dp}px 应吸到圆上`)
          assert.ok(Math.abs(got.dist - 3) < 1e-6, `缩放 ${zoom}% 偏移 ${dp}px 距离偏差：${got.dist}`)
        }
        for (const [dp, angle] of [[22, 0.8], [-22, 2.1]]) {
          const g = await reset(zoom)
          const got = await drawTo(g, angle, dp)
          assert.equal(got.def, 'freePoint', `缩放 ${zoom}% 偏移 ${dp}px 应是自由点`)
          assert.ok(Math.abs(got.dist - 3) > 0.2, `缩放 ${zoom}% 偏移 ${dp}px 不应贴到圆上：${got.dist}`)
        }
      }
      for (const [dp, angle] of [[4, 1.45], [-4, 4.45]]) {
        const g = await reset(zoom)
        const got = await drawTo(g, angle, dp, pauseKey)
        assert.equal(got.def, 'freePoint', `缩放 ${zoom}% 按 ${pauseKey} 偏移 ${dp}px 应是自由点`)
        assert.ok(Math.abs(got.dist - 3) > 0.03, `缩放 ${zoom}% 按 ${pauseKey} 偏移 ${dp}px 不应贴到圆上：${got.dist}`)
      }
    }
  }
  // 当前页模拟 Win32（默认暂停吸附键为 Shift）
  await runOn(page, 'Shift', [100, 140])
  await page.evaluate(() => { geo.call('new'); geo.call('run', { v: 'cmd:standardView' }) })
  // Mac 平台下默认暂停吸附键为 Alt（⌥）
  const ctx = await browser.newContext({ viewport: { width: 1420, height: 900 }, deviceScaleFactor: 1.25 })
  const macPage = await ctx.newPage()
  macPage.setDefaultTimeout(7000)
  await macPage.addInitScript(() => {
    if (window !== window.top) return
    localStorage.clear()
    localStorage.setItem('geosketch-intro-shown', '1'); localStorage.setItem('geosketch.guideShown', '{"v":"layout-1"}')
    Object.defineProperty(navigator, 'platform', { value: 'MacIntel' })
  })
  try {
    if (native) {
      await macPage.route('https://geosketch.test/**', r => r.fulfill({ path: path.join(windowsSite, new URL(r.request().url()).pathname) }))
      await macPage.goto('https://geosketch.test/index.html')
    } else await macPage.goto(pathToFileURL(path.join(site, 'GeoSketch.html')).href)
    await macPage.waitForFunction(() => window.geo)
    await runOn(macPage, 'Alt', [100, 140], true)
  } finally { await ctx.close() }
}


// 重排后的界面：新用户的默认、全部工具面板（搜索、拖进工具栏、换工作区）、更多、右侧栏折叠和模板页
// 从旧版升级来的：先问要不要换成“标准”，再走引导；第二次打开不再出现
async function checkUpgrade(browser) {
  for (const yes of [true, false]) {
    const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } }), page = await ctx.newPage()
    await page.addInitScript(() => { if (window === window.top && !localStorage.getItem('geosketch-intro-shown')) { localStorage.setItem('geosketch-intro-shown', '1') } })
    const open = async () => { await page.goto(pathToFileURL(path.join(site, 'GeoSketch.html')).href); await page.waitForFunction(() => window.geo && !document.getElementById('app').hidden) }
    const ws = () => page.evaluate(() => geo.call('workspaces').find(w => w[2] === '1')[1])
    await open(); assert.equal(await ws(), '常用')
    await page.locator('.g-card b', { hasText: '界面重新排过了' }).waitFor()
    if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/w-ask.png' })
    await page.getByRole('button', { name: yes ? '换成标准模式' : '保持原来的' }).click()
    await page.locator('.g-card b', { hasText: '选工具' }).waitFor(); assert.equal(await ws(), yes ? '标准模式' : '常用')
    await page.getByRole('button', { name: '跳过' }).click(); await page.locator('#guide').waitFor({ state: 'detached' })
    await open(); await page.waitForTimeout(300)
    assert.equal(await page.locator('#guide').count(), 0); assert.equal(await ws(), yes ? '标准模式' : '常用')
    await ctx.close()
  }
}

// “构造”“变换”两个菜单；单栏：一格一组，停上去往右展开剩下的，点了就换成它；窗口矮了不用滚动
async function checkMenusAndSingle(page, native) {
  const menu = page.locator('.menu'), cells = () => page.locator('#palette button').evaluateAll(l => l.map(b => b.dataset.t)), fly = page.locator('.fly'), tool = () => page.evaluate(() => geo.call('state', { p: [0, 0] }).tool)
  const shot = async n => { if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/' + n + (native ? '-win' : '') + '.png' }) }
  await page.click('#menus [data-m="构造"]'); await menu.waitFor(); await shot('bar-menu')
  assert.deepEqual((await menu.locator('.mt').allInnerTexts()).slice(0, 5), ['展开成浮窗', '中点', '等分点', '交点', '垂线']); assert.ok(await menu.locator('.mi path, .mi circle').count() > 10)
  await page.hover('#menus [data-m="变换"]'); await menu.locator('.mt', { hasText: '自由变换' }).waitFor(); assert.equal(await menu.count(), 1); assert.equal(await page.locator('#menus .open').innerText(), '变换')
  await page.click('#menus [data-m="变换"]'); assert.equal(await menu.count(), 0); assert.equal(await page.locator('#menus .open').count(), 0)
  await page.click('#menus [data-m="构造"]'); await menu.locator('.mt', { hasText: '平行线' }).click(); assert.equal(await tool(), 'parallel')
  await page.locator('#b-tools.on', { hasText: '平行线' }).waitFor()
  // 单栏
  const two = await cells()
  await page.click('#palette', { button: 'right', position: { x: 60, y: 2 } }); await menu.locator('.mt', { hasText: '单栏' }).click(); await page.locator('#tools.one').waitFor()
  const one = await cells(); assert.equal(one.length, 17); assert.deepEqual(one.slice(0, 3), ['select', 'trim', 'point'])
  assert.equal(await page.locator('#tools').evaluate(e => e.offsetWidth), await page.locator('#tools.names').count() ? 62 : 48)
  await page.hover('#palette [data-t="circle"]'); await fly.waitFor(); await shot('bar-single')
  assert.deepEqual(await fly.locator('span').allInnerTexts(), ['定半径圆', '过三点圆']); assert.equal(await page.locator('.tool-hint').count(), 0)
  // 移到旁边一格换过去；经过缝隙移到展开的那一排不收起
  await page.hover('#palette [data-t="line"]'); await fly.locator('[data-t="ray"]').waitFor(); await page.hover('#palette [data-t="circle"]'); await fly.locator('[data-t="circle3"]').waitFor()
  await fly.locator('[data-t="circle3"]').hover(); await page.waitForTimeout(260); await fly.locator('[data-t="circle3"]').click()
  assert.equal(await tool(), 'circle3'); await fly.waitFor({ state: 'detached' }); await page.locator('#palette [data-t="circle3"].on').waitFor()
  await page.mouse.move(700, 400); await page.hover('#palette [data-t="ellipse"]'); await fly.waitFor(); await page.mouse.move(700, 400); await fly.waitFor({ state: 'detached' })
  // 只有一个工具的格子还是提示卡片
  await page.hover('#palette [data-t="arc"]'); await page.locator('.tool-hint').waitFor(); await page.mouse.move(700, 400)
  const size = page.viewportSize(), slack = () => page.locator('#palette').evaluate(p => p.scrollHeight - p.clientHeight)
  for (const h of [680, 720, 800, 1100]) { await page.setViewportSize({ width: 1100, height: h }); await page.waitForTimeout(80); assert.ok(await slack() <= 1, '单栏 ' + h); await shot('bar-single-' + h) }
  await page.evaluate(() => geo.call('toggleSingle')); await page.locator('#tools:not(.one)').waitFor(); assert.equal((await cells()).length, two.length)
  for (const h of [680, 720, 800]) { await page.setViewportSize({ width: 1100, height: h }); await page.waitForTimeout(80); assert.ok(await slack() <= 1, '双栏 ' + h); await shot('bar-double-' + h) }
  await page.setViewportSize(size); await page.click('#palette [data-t="select"]')
}

// Windows：第一行顶栏，第二行标签；切换、关闭、换位置、改名、拖动窗口都交给窗口那边
async function checkTabs(page) {
  const tabs = page.locator('#tabs .tab'), log = async () => page.evaluate(() => host.log.splice(0).filter(l => l[0] !== 'title' || l[1].name !== '图纸 1')), item = t => page.locator('.menu .mt', { hasText: t }).first()
  const box = q => page.locator(q).first().boundingBox(), names = () => page.locator('#tabs .tab span').allInnerTexts()
  // 按钮的大小跟着网页；引导开着时一起变暗，结束后恢复
  const start = await log(); assert.deepEqual(start[0], ['window', { op: 'scale', scale: 1.25 }]); assert.deepEqual(start.slice(1).map(l => l[1].op + l[1].v), ['dim60', 'dim0', 'dim60', 'dim0'])
  assert.deepEqual(await names(), ['圆锥曲线', '未命名', '● 导数大题']); assert.equal(await page.locator('#tabs .on').innerText().then(t => t.split('\n')[0]), '未命名')
  const h = await box('header'), t = await box('#tabs'), m = await box('main'), side = await box('#b-side')
  assert.deepEqual([h.y, h.height, t.y, t.height, m.y], [0, 42, 42, 34, 76]); assert.ok(side.x + side.width <= 1420 - 138, '给窗口按钮留的地方'); assert.ok(!await page.locator('#doc-name').isVisible())
  await tabs.nth(0).click(); assert.deepEqual(await log(), [['tab', { op: 'pick', id: 7, x: 0 }]])
  await tabs.nth(1).click(); assert.deepEqual(await log(), [])
  await tabs.nth(2).hover(); await tabs.nth(2).locator('.x').click(); await tabs.nth(0).click({ button: 'middle' }); await page.click('[aria-label="新建画板"]')
  assert.deepEqual(await log(), [['tab', { op: 'close', id: 3 }], ['tab', { op: 'close', id: 7 }], ['tab', { op: 'new' }]])
  // 拖第一张到最后：松手才说，并切过去
  const a = await tabs.nth(0).boundingBox(), c = await tabs.nth(2).boundingBox()
  await page.mouse.move(a.x + 30, a.y + 12); await page.mouse.down(); await page.mouse.move(a.x + 80, a.y + 12); await page.mouse.move(c.x + c.width - 5, c.y + 12, { steps: 4 }); assert.deepEqual(await log(), [])
  await page.mouse.up(); assert.deepEqual(await log(), [['tab', { op: 'move', id: 7, to: 2 }], ['tab', { op: 'pick', id: 7, x: 0 }]]); assert.deepEqual(await names(), ['未命名', '● 导数大题', '圆锥曲线'])
  // 改名：双击自己；Esc 不改；别的标签不能改
  await tabs.nth(0).dblclick(); const input = page.locator('#tabs input'); await input.fill('外接圆'); await input.press('Enter')
  assert.deepEqual(await log(), [['title', { name: '外接圆', changed: false }]]); assert.equal(await page.locator('#doc-name').inputValue(), '外接圆'); assert.equal((await names())[0], '外接圆')
  await tabs.nth(0).click({ button: 'right' }); await item('改名').click(); await input.fill('不要'); await input.press('Escape'); assert.equal((await names())[0], '外接圆'); assert.equal((await log()).length, 0)
  await tabs.nth(1).click({ button: 'right' }); assert.equal(await item('改名').count(), 0); await item('移到新窗口').click(); await tabs.nth(1).click({ button: 'right' }); await item('关闭其他画板').click()
  assert.deepEqual(await log(), [['tab', { op: 'detach', id: 3 }], ['tab', { op: 'closeOthers', id: 3 }]])
  // 空处：拖动、双击、右键归窗口；按钮、标签上不算
  for (const y of [20, 60]) { await page.mouse.move(700, y); await page.mouse.down(); await page.mouse.move(702, y); await page.mouse.move(712, y + 3); await page.mouse.move(730, y); await page.mouse.up() }
  await page.mouse.dblclick(700, 20); await page.mouse.click(700, 60, { button: 'right' })
  assert.deepEqual(await log(), [['window', { op: 'drag' }], ['window', { op: 'drag' }], ['window', { op: 'zoom' }], ['window', { op: 'menu' }]]); assert.equal(await page.locator('.menu').count(), 0)
  await page.mouse.move(60, 20); await page.mouse.down(); await page.mouse.move(120, 20, { steps: 3 }); await page.mouse.up(); await page.keyboard.press('Escape'); await page.mouse.move(700, 400); assert.deepEqual(await log(), [])
  // 很多张：左右滚，自己这张露出来，有“全部画板”
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/tabs-3.png' })
  await page.evaluate(() => { host.list = Array.from({ length: 40 }, (_, i) => ({ id: i === 33 ? 1 : 100 + i, title: i === 33 ? '外接圆' : '画板 ' + (i + 1), changed: i % 9 === 0 })); host.send() })
  assert.equal(await tabs.count(), 40); const on = await box('#tabs .on'), all = await box('[aria-label="全部画板"]')
  assert.ok(on.x >= 0 && on.x + on.width <= all.x + 1 && all.x + all.width < 1420 - 40, JSON.stringify([on, all]))
  if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/tabs-40.png' })
  await page.click('[aria-label="全部画板"]'); assert.equal((await log())[0][1].op, 'list')
  await page.mouse.move(400, 60); await page.mouse.wheel(0, -5000); await page.waitForTimeout(60); assert.equal(await page.locator('.tabs-row').evaluate(e => e.scrollLeft), 0)
  await page.evaluate(() => { host.list = [{ id: 1, title: '未命名', changed: false }]; host.send(); document.getElementById('doc-name').value = '未命名' })
  assert.equal(await tabs.count(), 1); assert.ok(!await page.locator('[aria-label="全部画板"]').isVisible())
}

async function checkLayout(page, native) {
  const bar = () => page.locator('#palette button').evaluateAll(l => l.map(b => b.dataset.t)), item = t => page.locator('.menu .mt', { hasText: t }).first()
  const visible = id => page.locator('#' + id).isVisible(), ws = () => page.evaluate(() => geo.call('workspaces').find(w => w[2] === '1')[1])
  let first = await bar()
  assert.equal(await ws(), '标准模式'); assert.equal(first.length, 22); assert.deepEqual(first.slice(0, 4), ['trim', 'select', 'ellipse', 'point'])
  assert.equal(await page.locator('#palette [data-t="segment"] .tname').innerText(), '线段')
  for (const id of ['b-motion', 'b-help']) assert.ok(!await visible(id), id)
  // 新用户：六步引导，不问工作区；演示时工具栏临时换成“立体几何”，演示完换回来，设置没动
  const card = page.locator('.g-card b'), next = () => page.locator('.g-card .primary').click()
  assert.equal(await card.innerText(), '选工具，到画布上点'); await page.locator('.g-pop').waitFor()
  await next(); await page.locator('.g-card b', { hasText: '直接写式子' }).waitFor()
  await next(); await page.locator('.g-snap').waitFor(); await next(); await page.locator('#guide .tool-hint').waitFor()
  await next(); await page.locator('#palette [data-t="section"]').waitFor(); assert.ok(await visible('toolpanel')); await page.locator('#palette [data-t="triangleCenters"]').waitFor()
  await page.keyboard.press('ArrowRight'); await page.locator('.g-card b', { hasText: '放进试卷' }).waitFor(); assert.ok(!await visible('toolpanel'))
  await next(); await page.locator('#guide').waitFor({ state: 'detached' }); await page.waitForTimeout(60)
  assert.deepEqual(await bar(), first); assert.equal(await ws(), '标准模式')
  assert.equal(await page.evaluate(() => geo.call('guide').length), 0)                 // 看过就不再来
  await page.click('#b-more'); await item('新手引导').click(); await page.locator('#guide').waitFor(); await page.keyboard.press('Escape'); await page.locator('#guide').waitFor({ state: 'detached' })
  await page.locator('#blank').waitFor()
  if (native) await checkTabs(page)
  await checkMenusAndSingle(page, native)
  await page.evaluate(() => geo.call('workspace', { v: 'builtin.basic' })); await page.locator('#palette [data-t="midpoint"]').waitFor()
  first = await bar(); assert.equal(first.length, 16)
  // 搜索，回车就用；不在工具栏里的工具写在最下面
  await page.click('#b-tools'); await page.fill('#tp-q', '轨迹'); await page.keyboard.press('Enter')
  assert.ok(!await visible('toolpanel')); await page.locator('#b-tools.on', { hasText: '轨迹' }).waitFor()
  await page.click('#palette [data-t="select"]')
  // Esc 先清空搜索，再收起；点外面也收起
  await page.click('#b-tools'); await page.fill('#tp-q', '没有这个'); await page.locator('#tp-list .cap').waitFor()
  await page.keyboard.press('Escape'); assert.equal(await page.locator('#tp-list h3').count(), 6)
  await page.keyboard.press('Escape'); assert.ok(!await visible('toolpanel'))
  await page.click('#b-tools'); await page.mouse.click(1000, 300); assert.ok(!await visible('toolpanel'))
  // 平时拖不动；管理工具栏时拖到“中点”右半边，放在它后面；右键去掉；恢复
  await page.click('#b-tools'); assert.ok(!await page.locator('#tp-list [data-t="solid"]').evaluate(b => b.draggable)); await page.click('#tp-manage'); await page.locator('#managebar').waitFor(); await page.locator('#tp-list [data-t="solid"]').dragTo(page.locator('#palette [data-t="midpoint"]'), { targetPosition: { x: 40, y: 20 } })
  await page.locator('#palette [data-t="solid"]').waitFor()
  let now = await bar(); assert.equal(now.indexOf('solid'), now.indexOf('midpoint') + 1); assert.ok(await visible('toolpanel'))
  await page.locator('#tp-list [data-t="solid"].pinned').click({ button: 'right' }); await item('从工具栏去掉').click()
  await page.locator('#palette [data-t="solid"]').waitFor({ state: 'detached' })
  await page.locator('#tp-ws .chip', { hasText: '新建' }).click(); assert.equal(await ws(), '我的工作区')
  page.once('dialog', d => d.accept())
  await page.locator('#tp-ws .chip.on').click({ button: 'right' }); await item('删除').click()
  await page.locator('#tp-ws .chip', { hasText: '简洁' }).click()
  await page.locator('#tp-list [data-t="solid"]').click({ button: 'right' }); await item('放进工具栏').click(); await page.locator('#palette [data-t="solid"]').waitFor()
  await page.locator('#tp-ws .chip.on', { hasText: '简洁' }).click({ button: 'right' }); await item('恢复').click(); await page.locator('#palette [data-t="solid"]').waitFor({ state: 'detached' })
  await page.click('#tp-names'); await page.locator('.tname').first().waitFor({ state: 'hidden' }); await page.click('#tp-names')
  await page.locator('#managebar button', { hasText: '完成' }).click(); await page.locator('#managebar').waitFor({ state: 'detached' }); assert.ok(!await visible('toolpanel')); assert.deepEqual(await bar(), first)
  // 单击空白处，在画板属性里开关坐标轴、网格，各管各的；全关了再开不会多出一套
  const sw = n => page.locator('#p-i .tog', { hasText: n }).filter({ hasNotText: '对齐' }).locator('input').first(), axes = () => page.evaluate(() => [...document.querySelectorAll('#p-i .tog')].filter(x => /^(坐标轴|网格)/.test(x.textContent)).map(x => x.querySelector('input').checked).join())
  assert.equal(await axes(), 'false,false')
  await sw('网格').click(); await page.locator('#blank').waitFor({ state: 'hidden' }); assert.equal(await axes(), 'false,true')
  await sw('坐标轴').click(); await page.waitForTimeout(60); assert.equal(await axes(), 'true,true')
  await sw('网格').click(); await page.waitForTimeout(60); assert.equal(await axes(), 'true,false')
  await sw('坐标轴').click(); await page.waitForTimeout(60); assert.equal(await axes(), 'false,false')
  await sw('坐标轴').click(); await page.waitForTimeout(60); assert.equal(await axes(), 'true,false')
  // 更多：模板；右侧栏标题跟着换
  await page.click('#b-more'); assert.equal(await item('坐标系').count(), 0); await page.keyboard.press('Escape')
  await page.evaluate(() => geo.call('new'))
  await page.click('#b-more'); await item('模板').click(); await page.locator('#side-title', { hasText: '模板' }).waitFor()
  await page.click('#side-back'); await page.locator('#side-title', { hasText: '画板' }).waitFor()
  await page.locator('#p-i .item', { hasText: '模板' }).click(); await page.click('#side-back')
  await page.evaluate(() => { geo.call('new'); geo.call('script', { v: 'A = (0,0)\nB = (4,0)\nC = (1,3)\nt = polygon(A,B,C)' }) })
  await page.mouse.click(1000, 850); await page.keyboard.press('Control+a'); await page.locator('#side-title', { hasText: '选中了 4 个' }).waitFor()
  const fold = page.locator('#p-i h3.fold button', { hasText: '隐藏、锁定' })
  assert.equal(await page.locator('#p-i .row', { hasText: '显示条件' }).count(), 0)
  await fold.click(); await page.locator('#p-i .row', { hasText: '显示条件' }).waitFor()
  await fold.click(); await page.locator('#p-i .row', { hasText: '显示条件' }).waitFor({ state: 'detached' })
  // 输入：开、关输入区
  await page.click('#b-input'); await page.locator('#input').waitFor(); await page.click('#b-input'); await page.locator('#input').waitFor({ state: 'hidden' })
  assert.deepEqual(await page.locator('#menus button').allInnerTexts(), ['文件', '编辑', '显示', '构造', '变换', '插件', '帮助'])
  await page.click('#menus [data-m="编辑"]'); await item('隐藏和显示').waitFor(); await page.keyboard.press('Escape')
  // 后面的检查用“常用”、每个工具一格
  await page.evaluate(() => { geo.call('new'); geo.call('workspace', { v: 'builtin.common' }); geo.call('toggleFolded') })
  await page.locator('#palette [data-t="rotate"]').waitFor()
}

async function checkBatch23(page, native) {
  const canvas = page.locator('#canvas'), hint = page.locator('.tool-hint')
  const segment = page.locator('#palette [data-t="segment"]')
  const item = text => page.locator('.menu .mt', { hasText: text })
  const shot = async (name, clip) => {
    if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/' + name + '-' + (native ? 'dark' : 'light') + '.png', clip })
  }
  await page.emulateMedia({ colorScheme: native ? 'dark' : 'light' })
  await segment.hover()
  assert.equal(await hint.count(), 0)
  await hint.waitFor()
  assert.match(await hint.innerText(), /依次点击两点/)
  const box = await hint.boundingBox(), bar = await page.locator('#palette').boundingBox()
  assert.ok(box.x >= bar.x + bar.width)
  await shot('card', { x: 0, y: Math.max(0, box.y - 54), width: 391, height: 275 })
  await page.locator('#palette [data-t="point"]').hover()
  await hint.locator('b', { hasText: '点' }).waitFor({ timeout: 500 })
  await page.mouse.down()
  assert.equal(await hint.count(), 0)
  await page.mouse.up()
  await page.mouse.move(1,1)
  const assign = async v => {
    await page.evaluate(v => {
      geo.call('openSettings')
      geo.call('assign', { k: 'tool:midpoint', v })
      geo.call('saveSettings')
    }, v)
    await page.waitForTimeout(150)
  }
  await assign('opt+shift+j')
  const midpoint = page.locator('#palette [data-t="midpoint"]')
  await midpoint.evaluate(b => {
    const buttons = [...document.querySelectorAll('#palette button')]
    buttons[buttons.indexOf(b) - 1].focus()
  })
  await page.keyboard.press('Tab')
  await hint.waitFor()
  assert.match(await hint.innerText(), /Alt\+Shift\+J/)
  await segment.click()
  await canvas.click({ position: { x: 200, y: 340 } })
  await canvas.click({ position: { x: 600, y: 340 } })
  await page.locator('#palette [data-t="select"]').click()
  await canvas.click({ button: 'right', position: { x: 400, y: 340 } })
  await shot('right')
  await item('线段 AB').waitFor()
  assert.match(await item('中点').innerText(), /Alt\+Shift\+J/)
  await item('图形变换').hover()
  await item('旋转').waitFor()
  await shot('segment-menu')
  await item('中点').click()
  assert.equal((await page.evaluate(() => geo.call('names'))).length, 4)
  await assign('')
  await midpoint.hover()
  await hint.waitFor()
  assert.equal(await hint.locator('span').count(), 0)
  await assign(null)
  await page.mouse.move(1,1)
  await page.evaluate(() => geo.call('new'))
  await page.emulateMedia({ colorScheme: 'light' })
}

async function checkBatch24(page) {
  const side = page.locator('#side')
  const script = 'A=(-3,-2)\nB=(3,-2)\nC=(2,2)\nD=(-3,2)\np=polygon(A,B,C,D) [fill=0.12,width=2]'
  assert.equal(await page.evaluate(v => geo.call('script', { v }), script), '')
  await page.locator('#canvas').click()
  const button = name => side.getByRole('button', { name, exact: true }).first()
  const info = () => page.evaluate(() => JSON.parse(geo.call('save')).objects.find(o => o.name === 'p').polygonInfo)
  await button('修改 AB').click(); await page.waitForFunction(() => document.activeElement.matches('#p-i .value input'))
  await side.getByRole('textbox', { name: 'AB', exact: true }).fill('5')
  await page.keyboard.press('Enter')
  await button('隐藏已标出的边长').waitFor()
  assert.deepEqual((await info()).marked, [0])
  await side.locator('h3.fold button', { hasText: '内角' }).click()
  await button('修改 ∠A').click(); await page.waitForFunction(() => document.activeElement.matches('#p-i .value input')); await page.keyboard.press('Escape'); await side.locator('.value input').waitFor({ state: 'detached' })
  await button('修改 ∠A').click()
  await side.getByRole('textbox', { name: '∠A', exact: true }).fill('75')
  await button('确定').click()
  await button('隐藏已标出的内角').waitFor()
  assert.deepEqual((await info()).marked, [0, -1])
  assert.equal(await button('修改 AB').getAttribute('aria-description'), '5')
  await button('锁定 AB').click()
  await button('解锁 AB').waitFor()
  assert.equal((await info()).locks.length, 1)
  await button('解锁 AB').click()
  await side.locator('select[aria-label="设为特殊图形"]').selectOption({ label: '矩形' })
  await side.locator('select[aria-label="设为 · 矩形"]').waitFor()
  assert.equal((await info()).shape, 'rectangle')
  await page.evaluate(() => geo.call('new'))
}

async function check(browser, native) {
  const page = await browser.newPage({ viewport: { width: 1420, height: 900 }, deviceScaleFactor: 1.25 })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.setDefaultTimeout(7000)
  await page.addInitScript(win => {
    if (window !== window.top) return // 假剪贴板和偏好只注入画板，沙盒子页面不能访问存储
    if (win) localStorage.setItem('geosketch.aiConfig', JSON.stringify({ v: btoa(JSON.stringify({ provider: 'custom', entries: { custom: { key: '', model: 'fake', baseURL: 'http://127.0.0.1:9/v1', vision: true } }, confirms: true })) }))
    Object.defineProperty(navigator, 'platform', { value: 'Win32' })
    window.copies = []
    // 桌面端的窗口：三张画板，网页是第二张；操作都记下来
    const host = window.host = { log: [], list: [{ id: 7, title: '圆锥曲线', changed: false }, { id: 1, title: '未命名', changed: false }, { id: 3, title: '导数大题', changed: true }], now: 1, send() { geoNative.onboards({ list: this.list.map(b => ({ ...b })), now: this.now, x: 0 }) } }
    if (win) window.geoNative = { window: async a => { host.log.push(['window', a]); return true }, tab: async a => { if (a.op === 'state') return { list: host.list, now: host.now, x: null }; host.log.push(['tab', a]); return true }, slot: 1, version: '0.4.2-dev+test.1224', title(a) { host.log.push(['title', a]) }, write: async r => { copies.push([r.png, r.flat]); (window.vectors ??= []).push(r.svg); (window.emfs ??= []).push(!!r.emf) } }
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
  if (!native) await checkUpgrade(browser)
  await checkLayout(page, native)
  await checkBatch23(page, native)
  await checkBatch24(page)
  await checkWheel(page)
  await checkSnapLanding(browser, page, native)
  await checkRotationInput(page)
  await checkColorInput(page, native)
  await checkImageAngle(page, native)
  if (!native) await checkSpaceToolbar(page)   // Windows 上新建三维画板由桌面程序开标签页，这里没有
  await checkCopyPart(page)
  if (native) await checkEE(page)
  await checkBoardStyles(page)
  await checkSegmentHover(page)
  assert.equal(await page.evaluate(() => geo.call('script', { v: 'A = (-2,0)\nB = (2,0)\ns = segment(A,B)\nC = midpoint(A,B)' })), '')
  const canvas = page.locator('#canvas')
  await canvas.click()
  const row = page.locator('#p-i .item').first()
  const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done()))))
  await openFold(page, '父对象和子对象')
  for (const label of ['父对象', '子对象']) {
    await page.locator('#p-i .cap').filter({ hasText: label + '（' }).waitFor()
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
  // 慢慢打字：框不动、不丢光标，画布不闪白
  await page.click('[data-t=function]')
  await page.waitForFunction(() => { const m = document.querySelector('#input [data-key=new] math-field'); return m?.dataset.ready && document.activeElement === m })
  await frames()
  await page.evaluate(() => {
    const m = document.querySelector('#input [data-key=new] math-field'), c = document.querySelector('#canvas'), y = m.getBoundingClientRect().y, stats = { blank: 0, moved: 0, lost: 0 }
    const observer = new ResizeObserver(() => { if (!c.getContext('2d').getImageData(5, 5, 1, 1).data[3]) stats.blank++ }); observer.observe(c)
    let frame
    const sample = () => { if (!m.isConnected || document.activeElement !== m) stats.lost++; if (Math.abs(m.getBoundingClientRect().y - y) > 1) stats.moved++; frame = requestAnimationFrame(sample) }
    sample()
    window.stopSampling = () => { observer.disconnect(); cancelAnimationFrame(frame); return stats }
  })
  await page.keyboard.type('x+2+x+3', { delay: 90 }); await frames()
  assert.deepEqual(await page.evaluate(() => stopSampling()), { blank: 0, moved: 0, lost: 0 })
  await page.keyboard.press('Escape'); await page.click('#b-input'); await page.locator('#input').waitFor({ state: 'hidden' })
  await checkInputArea(page)
  await checkShowWhen(page)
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
  // ONLY=web、ONLY=win：只跑一种，两种可以同时跑；ONLY=input：只查输入区
  const only = process.env.ONLY
  if (only === 'input') {
    const page = await browser.newPage({ viewport: { width: 1280, height: 860 } }); page.setDefaultTimeout(7000)
    await page.addInitScript(() => { localStorage['geosketch-intro-shown'] = '1'; localStorage['geosketch.guideShown'] = '{"v":"layout-1"}' })
    try { await page.goto('file://' + require('path').resolve(__dirname, '../../build/web-dist/GeoSketch.html')); await page.waitForFunction(() => window.geo); await checkInputArea(page); console.log('输入区 通过') } finally { await browser.close() }
    return
  }
  try { if (only !== 'win') await check(browser, false); if (only !== 'web') await check(browser, true) }
  finally { await Promise.race([browser.close(), new Promise(r => setTimeout(r, 3000))]) }   // 两份同时跑时，关浏览器偶尔等不到回音
  process.exit(0)
})().catch(e => { console.error(e); process.exit(1) })
