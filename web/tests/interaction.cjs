// 先运行 web/build.sh，再用装有 Playwright 和 Chrome 的 Node 环境执行 node web/tests/interaction.cjs。
// 在独立页面截获写入，不改系统剪贴板。单文件版走浏览器接口，多文件版走 Windows 的 JS 接口。
const assert = require('node:assert/strict')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { chromium } = require('playwright')
const site = path.resolve(__dirname, '../../build/web-dist')

// 可把 Windows 包解压后的 site 目录作为参数，直接检查随包发布的脚本和内核。
const windowsSite = process.argv[2] ? path.resolve(process.argv[2]) : site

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
    geo.call('new')
    return out
  })
  assert.equal(r.names.length, 11); assert.ok(!r.names.includes('坐标系'))
  assert.ok(r.first > 3 && r.second > r.first); assert.equal(r.undone, r.first)
  assert.deepEqual(r.editing, [true, r.first, true])
  assert.equal(r.badge, '已修改'); assert.equal(r.restored, '')
  assert.deepEqual(r.flat, [false, '三维', true]); assert.match(r.inserted, /已放进三维图/)
}

async function check(browser, native) {
  const page = await browser.newPage({ viewport: { width: 1420, height: 900 }, deviceScaleFactor: 1.25 })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.setDefaultTimeout(7000)
  await page.addInitScript(win => {
    localStorage.setItem('geosketch-intro-shown', '1')
    Object.defineProperty(navigator, 'platform', { value: 'Win32' })
    window.copies = []
    if (win) window.geoNative = { slot: 1, title() {}, write: async r => { copies.push([r.png, r.flat]); (window.vectors ??= []).push(r.svg); (window.emfs ??= []).push(!!r.emf) } }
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
  await checkSpaceTemplates(page)
  assert.deepEqual(errors, [])
  console.log(native ? 'Windows 接口' : '单文件版', sizes, '通过')
  await page.close()
}

;(async () => {
  const browser = await chromium.launch({ channel: 'chrome' })
  try { await check(browser, false); await check(browser, true) }
  finally { await browser.close() }
})().catch(e => { console.error(e); process.exitCode = 1 })
