import { loadKernel, call, X, paint, readOps, hooks, isMac, mem } from './host.js'
import { hide, find } from './pixels.js'
import { ui, keys, el, renderRows, popupMenu, closeMenus, resetThumbs, focusFirst } from './ui.js'
import { syncKeypad } from './keypad.js'
import { setupAssistant, checkModels } from './assistant.js'
import { recordVideo } from './video.js'

const $ = id => document.getElementById(id)
const PRE = 'geosketch.'
const native = window.geoNative   // Windows 桌面端（windows/bridge.js）：系统剪贴板、文件、窗口；在浏览器里没有
const prefs = {}
for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (k.startsWith(PRE)) prefs[k.slice(PRE.length)] = localStorage.getItem(k) }
hooks.store = (k, v) => { try { v === null ? localStorage.removeItem(PRE + k) : localStorage.setItem(PRE + k, v) } catch { note('浏览器的存储空间满了，这次的设置或模板没有存下来') } }
hooks.download = (n, t, b) => {
  if (native) return void native.exportFile({ name: n.replace(/^图形\./, docName() + '.'), data: b64(b) }).then(ok => ok && note('已导出')).catch(e => note('没有导出：' + e.message))
  const a = el('a'); a.href = URL.createObjectURL(new Blob([b], { type: t })); a.download = n === '图形.png' ? $('doc-name').value + '.png' : n === '图形.tex' ? $('doc-name').value + '.tex' : n; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000) }
let extraNote = '', noteAt = 0
// 运动控制台的时间轴：每帧问内核现在的时间；拖动时跳到那一刻
let tlLen = 0, tlDrag = false
function timelineTick() {
  const r = call('timeline'); tlLen = r.len
  if (!tlDrag) $('tl-bar').value = r.len > 0 ? Math.round(r.t / r.len * 1000) : 0
  $('tl-time').textContent = (tlDrag ? Number($('tl-bar').value) / 1000 * r.len : r.t).toFixed(1) + ' / ' + r.len.toFixed(1) + ' 秒'
}
$('tl-bar').addEventListener('pointerdown', () => { tlDrag = true; call('scrub', { f: true }) })
$('tl-bar').addEventListener('input', () => { if (!tlDrag) { tlDrag = true; call('scrub', { f: true }) } call('seek', { x: Number($('tl-bar').value) / 1000 * tlLen }); dirty |= 1 })
$('tl-bar').addEventListener('change', () => { if (tlDrag) { tlDrag = false; call('scrub', { f: false }); ui.changed() } })
$('tl-start').onclick = () => { call('seek', { x: 0 }); ui.changed() }
$('tl-origin').onclick = () => { call('timelineStart'); ui.changed() }
// 录 MP4（对话框里点“录制”后内核把 videoRequest 加一）；Esc 取消
let lastVideo = null, videoBusy = false, cancelVideo = false
async function startVideo() {
  if (videoBusy) return
  videoBusy = true; cancelVideo = false
  const esc = e => { if (e.key === 'Escape') cancelVideo = true }
  addEventListener('keydown', esc)
  try {
    const bytes = await recordVideo(p => { note('正在录制 MP4… ' + Math.round(p * 100) + '%（Esc 取消）'); return !cancelVideo })
    hooks.download(docName() + '.mp4', 'video/mp4', bytes)
    note('MP4 已录好（' + Math.round(bytes.length / 1024) + ' KB）')
  } catch (e) { note('没有录成：' + e.message) }
  finally { videoBusy = false; removeEventListener('keydown', esc); ui.changed() }
}
const note = s => { extraNote = s; noteAt = performance.now(); ui.changed() }

// ---------- 启动 ----------
try {
  await MathJax.startup.promise
  await loadKernel('geo.wasm', prefs)
} catch (e) { $('load-text').textContent = '打不开：' + (e.message || e) + '。请换用较新的 Chrome、Edge、Firefox 或 Safari。'; throw e }
$('app').hidden = false; $('loading').remove()
window.geo = { call, X }

// ---------- 画布 ----------
const cv = $('canvas'), ctx = cv.getContext('2d')
let W = 0, H = 0, dpr = 1, dirty = 3, state = {}
function resize() {
  const r = $('wrap').getBoundingClientRect(); dpr = window.devicePixelRatio || 1; W = r.width; H = r.height
  cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr); cv.style.width = W + 'px'; cv.style.height = H + 'px'
  X.resize(W, H); dirty |= 1
}
new ResizeObserver(resize).observe($('wrap')); resize()
hooks.redraw = () => { dirty |= 1; resetThumbs() }
ui.changed = () => { dirty |= 3 }
ui.focusCanvas = () => cv.focus({ preventScroll: true })
function draw() {
  const n = X.render(), strings = JSON.parse(new TextDecoder().decode(new Uint8Array(mem.buffer, X.outPtr(), n)))
  ctx.setTransform(dpr, 0, 0, -dpr, 0, cv.height)
  paint(ctx, readOps(X.opsCount()), strings, dpr)
}
let lastUI = 0
function loop(now) {
  dirty |= X.tick()
  if (!$('motion').hidden) timelineTick()
  if (dirty & 1) { dirty &= ~1; draw() }
  if (dirty & 2 && now - lastUI > 45) { dirty &= ~2; lastUI = now; refresh() }
  requestAnimationFrame(loop)
}

// ---------- 界面 ----------
const icons = call('icons')
icons.select = '<path d="M5 2.5v15l4-3.8 2.6 6 2.4-1.1-2.6-5.8 5.4-.4z" fill="currentColor"/>'
icons.text = '<text x="11" y="17" font-size="16" font-family="Georgia,serif" font-style="italic" font-weight="500" text-anchor="middle" fill="currentColor">Tx</text>'
const spaceIcons = call('spaceIcons')
spaceIcons.select = icons.select
spaceIcons.text = icons.text
const svg = (t, is3D = false) => `<svg viewBox="0 0 22 22" aria-hidden="true">${(is3D ? spaceIcons : icons)[t] || ''}</svg>`
ui.icon = t => svg(t, !!state.is3D)
// ---------- 外观 ----------
const systemDark = matchMedia('(prefers-color-scheme: dark)')
let appearance = ''
function applyTheme() {
  const dark = appearance === 'dark' || (appearance !== 'light' && systemDark.matches)
  document.documentElement.classList.toggle('dark', dark)
  document.body.setAttribute('theme', dark ? 'dark' : 'light')   // MathLive 补全列表的配色
  try { localStorage.setItem('geosketch-appearance', appearance || 'system') } catch { }
  native?.theme?.({ dark })   // Windows：标题栏、窗口底色跟着变
}
systemDark.addEventListener('change', () => { if (appearance === 'system') applyTheme() })

let zsDragging = false   // 正在拖缩放划条：别用四舍五入后的百分比把它拉回去
let tab = 'i', paletteSig = '', sceneSig = '', renamingScene = -1, was3D = null, sheetID = '', helpSeen = 0, aiSeen = 0, sideSeen = 0, aiCheckSeen = 0
/** 十字光标和 I 形光标自己画：黑线白边，什么底色上都看得见。
 *  Windows 自带的这两个是“反色”光标，经 WebView2 转交后会变成纯白，在白画布上看不见 */
const drawnCursors = (() => {
  const shapes = {
    crosshair: g => { g.moveTo(10.5, 1); g.lineTo(10.5, 20); g.moveTo(1, 10.5); g.lineTo(20, 10.5) },
    text: g => { g.moveTo(10.5, 3); g.lineTo(10.5, 18); g.moveTo(7, 2.5); g.lineTo(9.5, 2.5); g.moveTo(11.5, 2.5); g.lineTo(14, 2.5); g.moveTo(7, 18.5); g.lineTo(9.5, 18.5); g.moveTo(11.5, 18.5); g.lineTo(14, 18.5) },
  }
  const png = (shape, s) => {
    const c = document.createElement('canvas'); c.width = c.height = 21 * s
    const g = c.getContext('2d'); g.scale(s, s)
    for (const [w, color] of [[3, 'rgba(255,255,255,.95)'], [1, '#000']]) { g.beginPath(); shape(g); g.lineWidth = w; g.strokeStyle = color; g.lineCap = 'square'; g.stroke() }
    return `url(${c.toDataURL()})`
  }
  const out = {}
  for (const [name, shape] of Object.entries(shapes))
    out[name] = { plain: `${png(shape, 1)} 10 10, ${name}`, sharp: `image-set(${png(shape, 1)} 1x, ${png(shape, 2)} 2x, ${png(shape, 3)} 3x) 10 10, ${name}` }
  // 输入框里的 I 形光标也换掉
  const css = document.createElement('style')
  css.textContent = `input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=color]),textarea,[contenteditable]{cursor:${out.text.plain};cursor:${out.text.sharp}}`
  document.head.append(css)
  return out
})()
let cursorNow = ''
function setCursor(c) {
  if (c === cursorNow) return
  cursorNow = c
  const d = drawnCursors[c]
  if (!d) return void (cv.style.cursor = c)
  cv.style.cursor = d.plain
  cv.style.cursor = d.sharp   // 不认 image-set 的浏览器保留上一行
}
function refresh() {
  state = call('state', { p: [tab === 't' && !was3D ? 1 : 0, $('prefs').hidden ? 0 : 1] })
  const is3D = !!state.is3D
  $('app').classList.toggle('space-mode', is3D)
  if (is3D !== was3D) {
    was3D = is3D; renamingScene = -1; sceneSig = ''
    for (const b of $('menus').children) b.hidden = is3D && (b.dataset.m === '操作' || b.dataset.m === '工作区')
    if (is3D && (tab === 't' || tab === 'a')) showTab('i')
    else $('tabs').hidden = is3D || tab === 'h' || tab === 'a'
    if (tab === 'h' && !$('side').hidden) drawHelp()
  }
  const shownMap = is3D ? foldShown3D : foldShown
  // 折叠时显示的工具跟着当前工具变（用快捷键换工具时，它所在的组显示它）
  if (state.folded) for (const sec of state.sections) for (const g of sec.groups) if (g.includes(state.tool)) shownMap[g[0]] = state.tool
  const sig = JSON.stringify([is3D, state.sections, state.folded, state.folded ? shownMap : 0, is3D ? 0 : localStorage.getItem(PRE + 'shortcuts')])
  if (sig !== paletteSig) { paletteSig = sig; drawPalette() }
  for (const b of $('palette').querySelectorAll('button')) { b.classList.toggle('on', b.dataset.t === state.tool); b.setAttribute('aria-pressed', b.dataset.t === state.tool) }
  $('hint').textContent = keys(performance.now() - noteAt < 4000 && extraNote ? extraNote : state.hint); $('hint').classList.toggle('smart', state.smart); $('hint').title = $('hint').textContent
  if (state.appearance !== appearance) { appearance = state.appearance; applyTheme() }
  $('coord').hidden = is3D; $('coord').textContent = state.coord; $('zoom').textContent = state.zoom + '%'
  $('z-slider').hidden = is3D
  if (!is3D && !zsDragging) $('z-slider').value = Math.round((Math.log10(Math.min(1000, Math.max(10, state.zoom))) - 1) / 2 * 1000)
  // 三维画板：顶栏视角预设/投影、坐标轴/网格开关、画布底部场景标签
  const sp = state.space
  $('space-controls').hidden = !is3D
  $('b-3d-axes').hidden = !is3D; $('b-3d-grid').hidden = !is3D
  $('scene-tabs').hidden = !is3D; $('scene-sep').hidden = !is3D
  if (is3D && sp) {
    for (const b of $('space-presets').children) b.classList.toggle('on', b.dataset.p === sp.preset)
    const obl = sp.preset === 'oblique'
    $('space-proj').title = obl ? '斜二测本身是平行投影' : '平行投影（课本、讲义）或透视投影（近大远小，课堂演示更直观）'
    for (const b of $('space-proj').children) {
      b.classList.toggle('on', b.dataset.proj === (sp.perspective ? 'perspective' : 'parallel'))
      b.disabled = obl
    }
    $('b-3d-axes').classList.toggle('on', sp.showAxes)
    $('b-3d-axes').title = sp.showAxes ? '隐藏坐标轴' : '显示坐标轴'
    $('b-3d-grid').classList.toggle('on', sp.showGrid)
    $('b-3d-grid').title = sp.showGrid ? '隐藏 xOy 平面上的网格' : '显示 xOy 平面上的网格'
    const sSig = JSON.stringify([sp.scenes, sp.currentScene, renamingScene])
    if (sSig !== sceneSig) { sceneSig = sSig; drawSceneTabs(sp) }
  }
  $('b-undo').disabled = !state.undo; $('b-redo').disabled = !state.redo; if (lastVideo === null) lastVideo = state.videoRequest
  else if (state.videoRequest > lastVideo) { lastVideo = state.videoRequest; startVideo() }
  $('anim').hidden = is3D || !!state.motion || (!state.animating && !state.paused); $('motion').hidden = is3D || !state.motion; if (!is3D && state.motion) renderRows($('motion-rows'), state.motion); $('b-anim-pause').textContent = state.animating ? '⏸' : '▶'; $('b-anim-pause').title = state.animating ? '全部暂停（停在这里，可以撤销）' : '继续播放'; $('b-anim-step').hidden = state.animating; $('b-anim-rate').value = String(state.rate); $('b-clear').hidden = is3D || !state.traced; $('b-iter-next').hidden = is3D || !state.iterNext
  setCursor(panning ? 'grabbing' : space ? 'grab' : state.cursor)
  if (tab === 'i') renderRows($('p-i'), state.inspector)
  if (!is3D && tab === 't' && state.templates) renderRows($('p-t'), state.templates)
  if (state.settings) {
    renderRows($('prefs-rows'), state.settings)
    for (const [i, b] of [...$('prefs-nav').children].entries()) b.classList.toggle('on', i === state.settingsPage)
    $('prefs-reset').hidden = state.settingsPage > 5
    $('prefs-dirty').textContent = state.settingsDirty ? '有改动未保存' : ''; $('prefs-revert').hidden = !state.settingsDirty
  }
  $('banner').hidden = !state.banner
  if (state.banner) { $('banner-text').textContent = state.banner; $('banner-ok').textContent = state.bannerOK }
  $('cmd').hidden = is3D || !state.commandInput
  if (tab === 'h' && state.tool !== helpNow) { helpNow = state.tool; drawHelpNow(); $('p-h').scrollTop = 0 }
  if (state.help !== helpSeen) { helpSeen = state.help; toggleHelp() }
  if (state.assistant !== aiSeen) { aiSeen = state.assistant; if (ai && !is3D) toggleAI() }
  if (state.sideToggle !== sideSeen) { sideSeen = state.sideToggle; $('side').hidden = !$('side').hidden }
  if (state.aiCheck !== aiCheckSeen) { aiCheckSeen = state.aiCheck; if (ai) checkModels() }
  const bar = state.toolbar; $('b-ai').hidden = is3D || !bar.ai; $('b-export').hidden = !bar.export; $('b-help').hidden = !bar.help; $('b-motion').hidden = is3D || !bar.motion; $('b-axes').hidden = is3D || !bar.axes; $('b-axes').classList.toggle('on', !!bar.axesOn); drawTransformBar(state.transform); $('b-motion').classList.toggle('on', !!state.motion); $('b-side').hidden = !bar.side
  const s = state.sheet
  $('modal').hidden = !s
  if (s) {
    $('sheet-title').textContent = s.title; $('modal').firstElementChild.classList.toggle('wide', s.wide)
    $('sheet-cancel').hidden = s.hasCancel === false
    $('sheet-ok').textContent = s.ok; $('sheet-ok').hidden = !s.hasOK; $('sheet-ok').disabled = !s.enabled
    renderRows($('sheet-rows'), s.rows)
    if (s.id !== sheetID) { sheetID = s.id; if (!focusFirst($('sheet-rows'), 'textarea,input[type=text],math-field')) $('sheet-ok').focus() }
  } else if (sheetID) { sheetID = ''; ui.focusCanvas() }
  const c = state.curve, was = $('curve').hidden
  $('curve').hidden = is3D || !c
  if (!is3D && c) { renderRows($('curve-rows'), c.rows); $('curve-ok').disabled = !c.enabled; if (was) focusFirst($('curve-rows'), 'input[type=text],math-field') }
  syncKeypad()
  autosave()
}
let lastTab = 'i'   // 关掉说明后回到原来的页
function showTab(t) {
  if (state.is3D && (t === 't' || t === 'a')) t = 'i'
  if (t !== 'h' && t !== 'a') lastTab = t
  tab = t; $('side').hidden = false; $('tabs').hidden = !!state.is3D || t === 'h' || t === 'a'; $('help-head').hidden = t !== 'h'; $('ai-head').hidden = t !== 'a'
  for (const b of $('tabs').children) b.classList.toggle('on', b.dataset.tab === t)
  for (const k of 'itha') $('p-' + k).hidden = k !== t
  if (t === 'h') drawHelp(); if (t === 'a') ai.focus()
  dirty |= 2
}
for (const b of $('tabs').children) b.onclick = () => showTab(b.dataset.tab)
$('b-side').onclick = () => { $('side').hidden = !$('side').hidden }
const toggleHelp = () => showTab(tab === 'h' && !$('side').hidden ? lastTab : 'h')
$('b-help').onclick = toggleHelp; $('b-axes').onclick = () => { call('toggleAxes'); ui.changed() }; $('b-motion').onclick = () => { call('motionConsole'); ui.changed() }; $('help-close').onclick = () => showTab(lastTab)
// AI 助手：只在桌面版里有（要经桌面程序联网）
const ai = native ? setupAssistant(native, () => openPrefs(8)) : null
const toggleAI = () => showTab(tab === 'a' && !$('side').hidden ? lastTab : 'a')
call('platform', { v: (native ? 'Windows 版 ' + String(native.version || '') : '网页版') + '|' + navigator.userAgent })
// Giac（计算机代数系统）：Windows 版带着 site/giac（14 MB），用来给出零点、极值点、积分的精确值。
// 编译在后台，加载好以后通知内核重新算一遍；浏览器里默认不加载（加 ?giac 可以试）
async function loadGiac() {
  try {
    const r = await fetch('giac/giac.wasm'); if (!r.ok) return
    const bytes = await r.arrayBuffer()
    window.giacModule = window.Module = {
      print() {}, printErr() {},
      instantiateWasm(imports, done) { WebAssembly.instantiate(bytes, imports).then(m => done(m.instance, m.module)); return {} },
      onRuntimeInitialized() { window.giacReady = true; call('giacReady'); ui.changed() },
    }
    const s = document.createElement('script'); s.src = 'giac/giac-loader.js'; document.head.append(s)
  } catch (e) { console.log('Giac 没有加载', e) }
}
if (native || location.search.includes('giac')) setTimeout(loadGiac, 1500)
if (native) { call('native'); $('b-ai').onclick = toggleAI; $('ai-close').onclick = () => showTab(lastTab) }
const helpBody = i => { const f = document.createDocumentFragment(); for (const [tag, lines] of [['ol', i.steps], ['ul', i.tips]]) if (lines.length) { const l = el(tag); for (const t of lines) l.append(el('li', '', keys(t))); f.append(l) } return f }
/** 正在使用的工具：置顶、标蓝。换工具时只换这一块，下面展开的条目不动 */
function drawHelpNow() {
  const N = $('help-now'), i = helpNow && helpItems.flatMap(g => g.items).find(x => x.tool === helpNow)
  N.hidden = !i || helpNow === 'select' || !!$('help-q').value.trim()
  for (const b of $('help-list').querySelectorAll('[data-use]')) b.hidden = b.dataset.use === helpNow
  if (N.hidden) return
  const h = el('div', 'h-now'), t = el('div'); h.innerHTML = svg(i.icon, !!state.is3D); t.append(el('small', '', '当前工具'), el('b', '', i.title)); h.append(t)
  if (i.key) h.append(el('span', 'mk', keys(i.key)))
  N.replaceChildren(h, helpBody(i))
}
let helpItems = [], helpNow = ''
const GUIDE = 'https://github.com/Allen-Lofy/GeoSketch/blob/main/docs/入门指南.md'
/** 说明最上面的“入门”：可以收起，收起后一直收着，直到“帮助 → 入门” */
function introBox(items) {
  const d = el('details', 'intro'), s = el('summary')
  d.open = localStorage.getItem('geosketch-intro-open') !== '0'
  d.ontoggle = () => localStorage.setItem('geosketch-intro-open', d.open ? '1' : '0')
  s.innerHTML = '<i class="chev">›</i>'; s.append(el('b', '', '入门')); d.append(s)
  for (const i of items) { const t = el('div', 'h-topic'); t.append(el('b', '', i.title), helpBody(i)); d.append(t) }
  const f = el('div', 'intro-foot'), a = el('a', '', '带截图的完整指南'), c = el('button', '', '收起')
  a.href = GUIDE; a.target = '_blank'; a.rel = 'noopener'; c.onclick = () => { d.open = false }
  f.append(a, c); d.append(f); return d
}
function showIntro() { localStorage.setItem('geosketch-intro-open', '1'); $('help-q').value = ''; showTab('h'); $('p-h').scrollTop = 0 }
function drawHelp() {
  const q = $('help-q').value.trim().toLowerCase(), all = helpItems = call('help'), L = $('help-list'); L.replaceChildren()
  $('help-clear').hidden = !q
  for (const g of all) {
    const items = g.items.filter(i => !q || [i.title, ...i.steps, ...i.tips].some(s => s.toLowerCase().includes(q)))
    if (!items.length) continue
    if (g.intro && !q) { L.append(introBox(items)); continue }
    L.append(el('h3', '', g.title)); const box = el('div', 'group')
    for (const i of items) {
      if (!i.tool) { const d = el('div', 'h-topic'); d.append(el('b', '', i.title), helpBody(i)); box.append(d); continue }
      const d = el('details', 'h-tool'), s = el('summary'); d.open = !!q; s.innerHTML = '<i class="chev">›</i>' + svg(i.icon, !!state.is3D); s.append(el('b', '', i.title), el('span', 'mk', keys(i.key))); d.append(s, helpBody(i))
      { const b = el('button', '', '使用这个工具'); b.dataset.use = i.tool; b.onclick = () => { call('tool', { v: i.tool }); ui.changed(); ui.focusCanvas() }; d.append(b) }
      box.append(d)
    }
    L.append(box)
  }
  if (!L.children.length) L.append(el('p', 'cap', `没有找到“${$('help-q').value.trim()}”相关的说明`))
  helpNow = state.tool; drawHelpNow()
}
$('help-q').oninput = drawHelp; $('help-clear').onclick = () => { $('help-q').value = ''; drawHelp(); $('help-q').focus() }

$('sheet-ok').onclick = () => { call('sheetOK'); copyFigure(); const t = call('take'); if (t) (async () => navigator.clipboard.writeText(t))().catch(() => note('浏览器不让写剪贴板，请在代码框里手动复制')); resetThumbs(); ui.changed() }
$('sheet-cancel').onclick = () => { call('sheetCancel'); ui.changed() }
$('curve-ok').onclick = () => { call('curveOK'); ui.changed(); ui.focusCanvas() }
$('curve-cancel').onclick = () => { call('curveCancel'); ui.changed(); ui.focusCanvas() }
$('b-settings').onclick = () => openPrefs(-1)
function openPrefs(page) { if (page >= 0) call('settingsPage', { x: page }); call('openSettings'); $('prefs').hidden = false; ui.changed() }
for (const [i, n] of ['常规', '标签', '坐标系', '作图与变换', '画布与导出', '吸附', '快捷键', '工作区', ...(native ? ['AI 助手'] : [])].entries()) { const b = el('button', '', n); b.onclick = () => { stopRecording(); call('settingsPage', { x: i }); $('prefs-rows').scrollTop = 0; ui.changed() }; $('prefs-nav').append(b) }
// 左下角的版本号，形如 0.3.3 或 0.3.3-dev+47d4ed4.1206（见 windows/build.sh）
if (native?.version) {
  const [v, dev] = String(native.version).split('-dev+')
  $('prefs-nav').append(el('div', 'ver', '版本 ' + v + (dev ? '\n开发版 ' + dev.replace(/\.(\d\d)(\d\d)$/, ' · $1-$2') : '')))
}
$('prefs-reset').onclick = () => { call('resetPage'); ui.changed() }
$('prefs-export').onclick = () => call('exportSettings')
$('prefs-import').onclick = () => pick('application/json,.json', async f => { const err = call('importSettings', { v: await f.text() }); if (err) alert(err); ui.changed() })
$('banner-ok').onclick = () => { call('bannerOK'); ui.changed() }; $('banner-end').onclick = () => { call('bannerEnd'); ui.changed() }
// 输入栏：直接输入构造脚本，↑↓ 翻历史
let historyAt = -1
$('cmd').onkeydown = e => {
  if (e.isComposing) return
  if (e.key === 'Enter') { if (call('input', { v: $('cmd').value })) { $('cmd').value = ''; historyAt = -1 } ui.changed() }
  else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') { const h = call('inputHistory'); if (!h.length) return; e.preventDefault(); historyAt = Math.min(h.length, Math.max(0, (historyAt < 0 ? h.length : historyAt) + (e.key === 'ArrowUp' ? -1 : 1))); $('cmd').value = h[historyAt] ?? '' }
}
// 左侧工具栏：按分栏显示；折叠时每组一个工具，双击、长按或右键弹出同组的工具
const foldShown = {}, foldShown3D = {}
// 双击自己算：iPad 上 dblclick 不可靠，而且选中工具后按钮可能重画。touchHeld：手指长按已经弹出同组工具，系统随后的右键菜单不要再盖上来
let lastTap = { g: '', at: 0 }, touchHeld = false, groupOpen = { g: '', m: null }
function pickTool(t) { call('tool', { v: t }); ui.changed(); ui.focusCanvas() }
function groupMenu(x, y, g, cur = state.tool) {
  const tips = call('tools'), shownMap = state.is3D ? foldShown3D : foldShown
  return popupMenu(x, y, g.map(t => ({ t: tips[t], on: t === cur, run: () => { shownMap[g[0]] = t; pickTool(t) } })))
}
function drawPalette() {
  const is3D = !!state.is3D, shownMap = is3D ? foldShown3D : foldShown
  const tips = call('tools'), P = $('palette'); P.replaceChildren()
  for (const sec of state.sections) {
    const d = el('div', 'g'); d.setAttribute('role', 'group'); d.setAttribute('aria-label', sec.name)
    if (is3D && sec.name) d.append(el('div', 'sec-name', sec.name))
    for (const g of sec.groups) {
      const fold = state.folded && g.length > 1
      for (const t of fold ? [g.includes(shownMap[g[0]]) ? shownMap[g[0]] : g[0]] : g) {
        const b = el('button'); b.innerHTML = svg(t, is3D); b.dataset.t = t; b.title = keys(tips[t]) + (fold ? '；双击、长按或右键换成同组的工具' : ''); b.setAttribute('aria-label', tips[t])
        if (fold) { b.append(el('span', 'tri')); b.dataset.group = g.join(',') }
        const key = g.join(',')
        let timer = 0, long = false
        const openGroup = cur => { const r = b.getBoundingClientRect(); groupOpen = { g: key, m: groupMenu(r.right + 4, r.top, g, cur) } }
        b.onpointerdown = e => {
          touchHeld = false; clearTimeout(timer)
          // 这一组正开着：这一下只收起，按得久也不再弹出
          long = !!ui.pressClosed && ui.pressClosed === groupOpen.m && groupOpen.g === key
          if (long) { lastTap = { g: '', at: 0 }; return }
          if (fold && e.button === 0) timer = setTimeout(() => { long = true; touchHeld = e.pointerType !== 'mouse'; openGroup() }, 180)
        }
        b.onpointerup = b.onpointerleave = b.onpointercancel = () => clearTimeout(timer)
        b.onclick = e => {
          if (long) { long = false; return }
          const twice = fold && e.detail > 0 && lastTap.g === key && e.timeStamp - lastTap.at <= 450
          lastTap = twice ? { g: '', at: 0 } : { g: key, at: e.timeStamp }
          if (twice) openGroup(t)
          pickTool(t)
        }
        d.append(b)
      }
    }
    P.append(d)
  }
}
$('palette').oncontextmenu = e => {
  e.preventDefault(); if (touchHeld) return
  const btn = e.target.closest('button'), t = btn?.dataset.t, tips = call('tools')
  const g = btn?.dataset.group ? btn.dataset.group.split(',') : null, shownMap = state.is3D ? foldShown3D : foldShown
  popupMenu(e.clientX, e.clientY, [
    ...(g ? [...g.map(x => ({ t: tips[x], on: x === state.tool, run: () => { shownMap[g[0]] = x; pickTool(x) } })), { sep: 1 }] : []),
    ...(!state.is3D && t && t !== 'select' ? [{ t: `在工具栏中隐藏“${tips[t].replace(/（[^（]*）$/, '')}”`, run: () => call('hideTool', { v: t }) }, { sep: 1 }] : []),
    { t: '折叠工具栏（双击或长按换同组工具）', on: state.folded, run: () => { call('toggleFolded'); ui.changed() } },
    ...(state.is3D ? [] : [{ sep: 1 }, ...workspaceMenu()])])
}
// 三维画板：顶栏视角预设 / 投影 / 坐标轴 / 网格，画布底部场景标签与回到斜二测
for (const b of $('space-presets').children) b.onclick = () => { call('spacePreset', { v: b.dataset.p }); ui.changed(); ui.focusCanvas() }
for (const b of $('space-proj').children) b.onclick = () => { call('spaceProjection', { v: b.dataset.proj }); ui.changed(); ui.focusCanvas() }
$('b-3d-axes').onclick = () => { call('spaceToggleAxes'); ui.changed(); ui.focusCanvas() }
$('b-3d-grid').onclick = () => { call('spaceToggleGrid'); ui.changed(); ui.focusCanvas() }
// 自由变换时画布上方的数值条
const runCommand = v => { zoomLeft = 0; call('run', { v }); ui.changed(); ui.focusCanvas() }
$('z-home').onclick = () => runCommand('cmd:standardView')
function drawTransformBar(t) {
  $('xform').hidden = !t
  if (!t) return
  for (const k of ['w', 'h', 'a']) { const i = $('xf-' + k); i.dataset.v = t[k]; if (document.activeElement !== i) i.value = t[k] }
  $('xf-rot').hidden = !t.canRotate
  $('xf-link').classList.toggle('on', t.linked); $('xf-link').title = t.linked ? '宽高一起改；单击可以分开改' : '宽高分开改；单击后一起改'
}
const transformAct = (v, x) => { call('transform', { v, x }); ui.changed() }
for (const k of ['w', 'h', 'a']) {
  const i = $('xf-' + k)
  const commit = () => { const n = Number(i.value.trim()); if (i.value !== i.dataset.v && i.value.trim() && Number.isFinite(n)) transformAct(k, n); else i.value = i.dataset.v }
  i.onfocus = () => i.select()
  i.onblur = commit
  i.onkeydown = e => {
    if (e.isComposing) return
    if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); i.blur(); ui.focusCanvas() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); i.value = i.dataset.v; i.blur(); ui.focusCanvas() }
  }
}
$('xf-link').onclick = () => transformAct('link')
$('xf-cancel').onclick = () => { transformAct('cancel'); ui.focusCanvas() }
$('xf-ok').onclick = () => { transformAct('ok'); ui.focusCanvas() }
function startSceneRename(i) {
  renamingScene = i; sceneSig = ''; if (state.space) drawSceneTabs(state.space)
}
function drawSceneTabs(sp) {
  const box = $('scene-tabs'); box.replaceChildren()
  sp.scenes.forEach((s, i) => {
    const cur = i === sp.currentScene
    if (renamingScene === i) {
      const inp = el('input', 'scene-edit'); inp.type = 'text'; inp.value = s.name; inp.spellcheck = false; inp.setAttribute('aria-label', '场景名')
      let done = false
      const commit = save => {
        if (done) return; done = true
        const n = inp.value.trim(); renamingScene = -1; sceneSig = ''
        if (save && n) call('spaceScene', { v: 'rename', x: i, k: n })
        ui.changed(); ui.focusCanvas()
      }
      inp.onkeydown = e => {
        if (e.isComposing) return
        if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); commit(true) }
        else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); commit(false) }
      }
      inp.onblur = () => commit(true)
      box.append(inp)
      requestAnimationFrame(() => { inp.focus(); inp.select() })
      return
    }
    const b = el('button', cur ? 'scene-tab on' : 'scene-tab', s.name)
    b.title = '双击改名，右键复制或删除'
    b.onclick = () => { call('spaceScene', { v: 'select', x: i }); ui.changed(); ui.focusCanvas() }
    b.ondblclick = e => { e.preventDefault(); startSceneRename(i) }
    b.oncontextmenu = e => {
      e.preventDefault()
      popupMenu(e.clientX, e.clientY, [
        { t: '重命名…', run: () => startSceneRename(i) },
        { t: '复制场景', run: () => { call('spaceScene', { v: 'duplicate', x: i }); ui.changed() } },
        { sep: 1 },
        { t: '删除场景', off: sp.scenes.length <= 1, run: () => { call('spaceScene', { v: 'delete', x: i }); ui.changed() } },
      ])
    }
    box.append(b)
  })
  const add = el('button', 'scene-add', '+'); add.title = '新建场景'; add.setAttribute('aria-label', '新建场景')
  add.onclick = () => { call('spaceScene', { v: 'add' }); ui.changed(); ui.focusCanvas() }
  box.append(add)
}
const workspaceMenu = () => [...call('workspaces').map(w => ({ t: w[1], on: w[2] === '1', run: () => call('workspace', { v: w[0] }) })), { sep: 1 }, { t: '编辑工作区和分栏…', run: () => openPrefs(7) }]

$('prefs-revert').onclick = () => { stopRecording(); call('revertSettings'); ui.changed() }
// 关闭：有没保存的改动先问一下；保存：写回去再关
$('prefs-close').onclick = () => { if (state.settingsDirty && !confirm('设置有改动还没保存，关闭会丢掉这些改动。确定关闭吗？')) return; call('revertSettings'); closePrefs() }
$('prefs-ok').onclick = () => {
  stopRecording()
  // 用快捷键保存时输入框不会自动失焦，先提交正在编辑的名字、数值等。
  if ($('prefs-rows').contains(document.activeElement)) document.activeElement.blur()
  call('saveSettings')
  closePrefs()
}
function closePrefs() { stopRecording(); $('prefs').hidden = true; if (tab === 'h' && !$('side').hidden) drawHelp(); ui.focusCanvas(); if (tab === 'a') ai?.draw(); ui.changed() }   // 说明开着：快捷键可能改了
$('b-undo').onclick = () => { call('undo'); ui.changed() }; $('b-redo').onclick = () => { call('redo'); ui.changed() }
$('b-stop').onclick = () => { call('stopAnimations'); ui.changed() }; $('b-anim-pause').onclick = () => { call('pauseAnimations'); ui.changed() }; $('b-anim-step').onclick = () => { call('stepAnimations'); ui.changed() }; $('b-anim-rate').onchange = e => { call('animationRate', { x: Number(e.target.value) }); ui.changed() }; $('b-clear').onclick = () => { call('clearTraces'); ui.changed() }; $('b-iter-next').onclick = () => { call('iterNext'); ui.changed() }
$('z-in').onclick = () => { call('zoomStep', { f: true }); ui.changed() }; $('z-out').onclick = () => { call('zoomStep', { f: false }); ui.changed() }; $('z-fit').onclick = () => { runCommand('cmd:zoomFit') }
// 缩放划条：对数刻度，10%–1000%，100% 在正中；双击、点百分比回到 100%
const zs = $('z-slider'), toPct = v => 10 ** (1 + 2 * v / 1000)
zs.onpointerdown = () => { zsDragging = true }; zs.onpointerup = zs.onpointercancel = () => { zsDragging = false }
zs.oninput = () => { call('zoomTo', { x: toPct(+zs.value) }); ui.changed() }
zs.ondblclick = () => { call('zoomTo', { x: 100 }); ui.changed() }
$('zoom').onclick = () => { call('zoomTo', { x: 100 }); ui.changed() }
const run = v => () => { zoomLeft = 0; call('run', { v }); ui.changed() }
async function copySpaceTikZ() {
  const code = call('spaceExport', { v: 'tikz' }); ui.changed()
  if (!code) return
  try { await navigator.clipboard.writeText(code) }
  catch { note('浏览器不让写剪贴板，请授权剪贴板权限后重试') }
}
const exportItems = () => state.is3D
  ? [{ t: '导出 PNG', run: () => { call('spaceExport', { v: 'png' }); ui.changed() } },
     { t: '导出 SVG', run: () => { call('spaceExport', { v: 'svg' }); ui.changed() } },
     { sep: 1 },
     { t: '拷贝整个场景（放进二维画板、Word）', run: () => copy(false, false, null, true) },
     { t: '拷贝 TikZ 代码', run: copySpaceTikZ }]
  : [{ t: '导出 PNG', run: run('cmd:exportPNG') }, { t: '导出 SVG', run: run('cmd:exportSVG') }, { t: '导出 TikZ…', k: '⇧⌘T', run: run('cmd:exportTikZ') }, { t: '导出动画（MP4）…', run: run('cmd:exportVideo') }, { sep: 1 }, { t: '拷贝', k: '⌘C', run: () => copy(false) }, { t: '拷贝为 SVG', run: () => copy(false, true) }]
$('b-export').onclick = e => { const r = e.currentTarget.getBoundingClientRect(); popupMenu(r.right - 170, r.bottom + 4, exportItems()) }

const menus = {
  文件: () => [{ t: '新建', k: native ? '⌘N' : '', run: newDoc }, { t: '新建三维画板', k: native ? '⇧⌘N' : '', run: newSpaceDoc }, { t: '打开…', k: '⌘O', run: openFile }, { t: '存储', k: '⌘S', run: () => save() }, ...(native ? [{ t: '另存为…', k: '⇧⌘S', run: () => save(true) }, { sep: 1 }, { t: '双击 .geosketch 文件时用 GeoSketch 打开', run: () => native.register().then(() => note('已设好，双击 .geosketch 文件会用 GeoSketch 打开')).catch(e => note('没有设成：' + e.message)) }] : []), ...(state.is3D ? [] : [{ sep: 1 }, { t: '插入图片或 Word 文档…', run: insertFile }]), { sep: 1 }, ...exportItems(), { sep: 1 }, { t: '设置…', k: '⌘,', run: () => openPrefs(-1) }],
  编辑: () => [{ t: '撤销', k: '⌘Z', off: !state.undo, run: () => call('undo') }, { t: '重做', k: '⇧⌘Z', off: !state.redo, run: () => call('redo') }, { sep: 1 }, { t: '剪切', k: '⌘X', off: !state.selected, run: () => copy(true) }, { t: '拷贝', k: '⌘C', off: !state.objects, run: () => copy(false) }, { t: '粘贴', k: '⌘V', run: pasteMenu }, { t: '删除', k: '⌫', off: !state.selected, run: () => call('delete') }, { t: '全选', k: '⌘A', off: !state.objects, run: () => call('selectAll') }, ...(state.is3D ? [] : [{ sep: 1 }, { t: '清除所有手写批注', off: !state.hasInk, run: run('cmd:clearInk') }])],
  操作: () => [...commandMenu('hideSelection hideAllPoints showAllHidden - toggleLabels showPointLabels hideAllLabels resetLabels - selectParents selectChildren selectSameKind selectAllPoints invertSelection - toggleLock markCenters divide fillHoles fillCommon'),
    { t: '变换', sub: call('transforms').map(c => ({ t: c[1], k: c[2], run: run(c[0]) })) }, { sep: 1 }, { t: '设置快捷键…', run: () => openPrefs(6) }],
  显示: () => state.is3D
    ? [{ t: '放大', run: () => { call('zoomStep', { f: true }); ui.changed() } },
       { t: '缩小', run: () => { call('zoomStep', { f: false }); ui.changed() } },
       ...commandMenu('standardView'), { sep: 1 },
       { t: '显示坐标轴', on: !!state.space?.showAxes, run: () => { call('spaceToggleAxes'); ui.changed() } },
       { t: '显示网格', on: !!state.space?.showGrid, run: () => { call('spaceToggleGrid'); ui.changed() } }, { sep: 1 },
       { t: '显示 / 隐藏右侧栏', run: () => { $('side').hidden = !$('side').hidden } }]
    : commandMenu('zoomIn zoomOut standardView zoomFit toggleShowHidden toggleShowInk - ' + (native ? 'assistant ' : '') + 'toggleInspector motionConsole').map(m => m.id === 'toggleShowHidden' ? { ...m, t: state.showHidden ? '不显示隐藏对象' : '显示隐藏对象' } : m.id === 'toggleShowInk' ? { ...m, t: '显示手写批注', on: state.showInk } : m),
  工作区: () => workspaceMenu(),
  帮助: () => state.is3D ? [{ t: '三维画板说明', run: () => showTab('h') }] : [{ t: '入门', run: showIntro }, ...commandMenu('help')],
}
function commandMenu(ids) { const all = Object.fromEntries(call('commands').map(c => [c[0].slice(4), c])); return ids.split(' ').map(id => id === '-' ? { sep: 1 } : { id, t: all[id][1], k: all[id][2], run: run(all[id][0]) }) }
for (const n in menus) { const b = el('button', '', n); b.dataset.m = n; b.onclick = () => { const r = b.getBoundingClientRect(); popupMenu(r.left, r.bottom + 4, menus[n]()) }; $('menus').append(b) }

// ---------- 鼠标 ----------
let panning = false, space = false, rightPress = null, clicks = 0, lastDown = null, buttons = -1
const mods = e => (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0)
const pos = e => { const r = cv.getBoundingClientRect(); return [e.clientX - r.left, H - (e.clientY - r.top)] }
const touches = new Map(); let pinch = null
// 检测到手写笔（Apple Pencil）后，手写工具下手指只用于平移缩放，写字时忽略手掌误触
let seenPen = false, activePen = null
cv.addEventListener('pointerdown', e => {
  closeMenus(); ui.focusCanvas(); cv.setPointerCapture(e.pointerId)
  const [x, y] = pos(e)
  if (e.pointerType === 'pen') {
    seenPen = true
    if (buttons >= 0 && activePen === null) { X.mouse(2, x, y, 0, 1, 0); buttons = -1; panning = false; rightPress = null }
    activePen = e.pointerId
  }
  if (e.pointerType === 'touch') {
    touches.set(e.pointerId, [x, y])
    if (activePen !== null) return
    if (touches.size === 2) { if (buttons === 0) X.mouse(2, x, y, 0, 1, 0); buttons = -2; const [a, b] = [...touches.values()]; pinch = { d: Math.hypot(a[0] - b[0], a[1] - b[1]), c: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2] }; return }
  }
  // ⌃ 单击等于右键；作图工具里 ⌃ 用来智能吸附，不弹菜单（三维模式下 ⌃/⌘ 用于多选）
  if (!state.is3D && isMac && e.ctrlKey && e.button === 0 && state.tool === 'select') { const m = call('menu', { x, y }); if (m.length) showMenu(e.clientX, e.clientY, m); dirty |= 3; return }
  const same = lastDown && e.timeStamp - lastDown.t < 400 && Math.hypot(x - lastDown.x, y - lastDown.y) < 6
  clicks = same ? clicks + 1 : 1; lastDown = { t: e.timeStamp, x, y }
  const touchPan = !state.is3D && e.pointerType === 'touch' && state.tool === 'ink' && seenPen
  buttons = e.button; panning = space || e.button !== 0 || touchPan
  rightPress = !state.is3D && e.button === 2 ? [x, y] : null
  const panFlag = state.is3D && e.button === 2 ? 2 : (panning ? 1 : 0)
  if (e.pointerType !== 'mouse') X.mouse(3, x, y, mods(e), 1, 0)
  X.mouse(0, x, y, mods(e), clicks, panFlag); dirty |= 3
})
cv.addEventListener('pointermove', e => {
  const [x, y] = pos(e)
  if (e.pointerType === 'pen') seenPen = true
  if (activePen !== null && e.pointerId !== activePen) return
  if (e.pointerType === 'touch' && touches.has(e.pointerId)) {
    touches.set(e.pointerId, [x, y])
    if (touches.size === 2 && pinch) { const [a, b] = [...touches.values()], d = Math.hypot(a[0] - b[0], a[1] - b[1]), c = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; X.zoom(d / pinch.d, c[0], c[1]); X.pan(c[0] - pinch.c[0], c[1] - pinch.c[1]); pinch = { d, c }; dirty |= 3; return }
  }
  if (buttons === -2) return
  if (buttons >= 0) {
    if (rightPress) { if (Math.hypot(x - rightPress[0], y - rightPress[1]) < 4) return; rightPress = null }
    X.mouse(1, x, y, mods(e), 1, 0)
  } else X.mouse(3, x, y, mods(e), 1, 0)
  dirty |= 3
})
function up(e) {
  const [x, y] = pos(e)
  if (e.pointerType === 'touch') { touches.delete(e.pointerId); if (activePen !== null) return; if (buttons === -2) { if (!touches.size) { buttons = -1; pinch = null } return } }
  if (activePen !== null) { if (e.pointerId !== activePen) return; activePen = null }
  if (buttons < 0) return
  X.mouse(2, x, y, mods(e), 1, 0)
  const click = buttons === 2 && rightPress; buttons = -1; panning = false; rightPress = null
  if (click) { const m = call('right', { x, y }); if (m.length) showMenu(e.clientX, e.clientY, m) }
  if (e.pointerType === 'touch') X.mouse(4, 0, 0, 0, 1, 0)
  dirty |= 3
}
cv.addEventListener('pointerup', up); cv.addEventListener('pointercancel', up)
cv.addEventListener('pointerleave', () => { if (buttons < 0) { X.mouse(4, 0, 0, 0, 1, 0); dirty |= 3 } })
cv.addEventListener('contextmenu', e => e.preventDefault())
function showMenu(x, y, m) { const conv = (l, p) => l.map((i, k) => ({ t: i.t, sep: i.sep, on: i.on, c: i.c, sub: i.sub ? conv(i.sub, [...p, k]) : null, run: () => { call('pick', { p: [...p, k] }) } })); popupMenu(x, y, conv(m, [])) }
// 鼠标滚轮一格一格的：分几帧走完，看起来是连续的
let zoomLeft = 0, zoomAt = [0, 0], zoomAnim = 0
function smoothZoom(amount, x, y) {
  zoomLeft += amount; zoomAt = [x, y]
  if (zoomAnim) return
  const tick = () => {
    const step = Math.abs(zoomLeft) < 0.002 ? zoomLeft : zoomLeft * 0.3   // 每帧走剩下的三成
    zoomLeft -= step; X.zoom(Math.exp(step), zoomAt[0], zoomAt[1]); dirty |= 3
    zoomAnim = zoomLeft ? requestAnimationFrame(tick) : 0
  }
  zoomAnim = requestAnimationFrame(tick)
}
cv.addEventListener('wheel', e => {
  e.preventDefault(); const [x, y] = pos(e)
  const wheel = e.deltaMode !== 0 || (Math.abs(e.deltaY) >= 80 && e.deltaX === 0 && Number.isInteger(e.deltaY))
  // Ctrl / ⌘，或者和 Photoshop 一样按住 Alt（⌥）：缩放；触控板捏合在浏览器里也是 Ctrl + 滚动
  if (wheel) smoothZoom(-e.deltaY * (e.deltaMode ? 0.06 : 0.0016), x, y)
  else if (e.ctrlKey || e.metaKey || e.altKey) X.zoom(Math.exp(-e.deltaY * (e.ctrlKey ? 0.01 : 0.004)), x, y)
  else X.pan(-e.deltaX, e.deltaY)
  dirty |= 3
}, { passive: false })

// ---------- 键盘 ----------
const codes = { Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Backslash: '\\', Semicolon: ';', Quote: "'", Comma: ',', Period: '.', Slash: '/', Backquote: '`' }
const specials = { Enter: 'return', Tab: 'tab', ' ': 'space', Backspace: 'delete', Delete: 'forwardDelete', Escape: 'escape', ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down', Home: 'home', End: 'end', PageUp: 'pageUp', PageDown: 'pageDown' }
function combo(e) {
  const cmd = isMac ? e.metaKey : e.ctrlKey, ctrl = isMac && e.ctrlKey
  const k = specials[e.key] || (/^F\d+$/.test(e.key) ? e.key.toLowerCase() : /^Key/.test(e.code) ? e.code.slice(3).toLowerCase() : /^Digit/.test(e.code) ? e.code.slice(5) : codes[e.code] || (e.key.length === 1 ? e.key.toLowerCase() : ''))
  return k && (ctrl ? 'ctrl+' : '') + (e.altKey ? 'opt+' : '') + (e.shiftKey ? 'shift+' : '') + (cmd ? 'cmd+' : '') + k
}
const typing = () => document.activeElement?.matches('input[type=text],textarea,select,math-field')
let recording = null
const shownReset = () => renderRows($('prefs-rows'), [])
function stopRecording() { if (recording) { recording = null; shownReset(); ui.changed() } }
ui.record = (k, b) => { const again = recording?.k === k; stopRecording(); if (again) return; recording = { k, b }; b.classList.add('rec'); b.textContent = '按下新的快捷键…' }
ui.assign = (k, v) => { stopRecording(); call('assign', { k, v }); shownReset(); ui.changed() }
let lastMods = 0
function modsChanged(e) { const m = mods(e); if (m === lastMods) return; lastMods = m; if (hover) { X.mouse(5, hover[0], hover[1], m, 1, 0); dirty |= 3 } }
let hover = null
cv.addEventListener('pointermove', e => { hover = pos(e); lastMods = mods(e) }); cv.addEventListener('pointerleave', () => { hover = null })
addEventListener('keydown', e => {
  if (e.isComposing) return
  modsChanged(e)
  if (!['Shift', 'Control', 'Alt', 'Meta'].includes(e.key)) { const had = document.querySelector('.menu'); closeMenus(); if (had && e.key === 'Escape') return e.preventDefault() }
  if (recording) {
    e.preventDefault(); const c = combo(e)
    if (['Shift', 'Control', 'Alt', 'Meta'].includes(e.key)) return
    if (e.key === 'Escape') return stopRecording()
    return ui.assign(recording.k, c)
  }
  const c = combo(e), t = typing(), modal = !$('modal').hidden || !$('prefs').hidden
  if (modal) {
    if (e.key === 'Escape') { e.preventDefault(); if (!$('modal').hidden) $('sheet-cancel').click(); else $('prefs-close').click() }
    // 设置页：⌘S / Ctrl+S 保存
    if (!$('prefs').hidden && $('modal').hidden && (e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') { e.preventDefault(); $('prefs-ok').click(); return }
    else if (e.key === 'Enter' && !$('modal').hidden && e.target.tagName !== 'TEXTAREA' && e.target.tagName !== 'BUTTON' && !$('sheet-ok').disabled) { e.preventDefault(); $('sheet-ok').click() }
    return
  }
  if (t) {
    if (e.key === 'Escape') { if (!$('curve').hidden && e.target.closest('#curve')) $('curve-cancel').click(); e.target.blur(); ui.focusCanvas(); ui.changed(); e.preventDefault() }
    return
  }
  const fixed = { 'cmd+z': () => call('undo'), 'shift+cmd+z': () => call('redo'), 'cmd+y': () => call('redo'), 'cmd+a': () => call('selectAll'), 'cmd+s': () => save(), 'cmd+o': openFile, ...(native ? { 'cmd+n': newDoc, 'shift+cmd+n': newSpaceDoc, 'shift+cmd+s': () => save(true), 'cmd+w': () => native.close() } : {}), 'cmd+,': () => openPrefs(-1),
    return: () => call('return'),
    delete: () => call('delete'), forwardDelete: () => call('delete'), escape: () => { closeMenus(); if (!$('curve').hidden) call('curveCancel'); else call('escape') } }[c]
  if (fixed) { e.preventDefault(); fixed(); return ui.changed() }
  if (e.key === ' ') { if (!e.repeat) { space = true; dirty |= 2 } return e.preventDefault() }
  const dir = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, 1], ArrowDown: [0, -1] }[e.key]
  if (dir && !e.ctrlKey && !e.metaKey && !e.altKey) { const s = e.shiftKey ? 10 : 1; call('nudge', { x: dir[0] * s, y: dir[1] * s }); e.preventDefault(); return ui.changed() }
  if (c?.includes('cmd+')) zoomLeft = 0   // 滚轮缩放的惯性别把刚回到的标准视图又推走
  if (c && call('key', { v: c, f: false })) { e.preventDefault(); ui.changed() }
})
addEventListener('keyup', e => { modsChanged(e); if (e.key === ' ') { space = false; dirty |= 2 } })
addEventListener('blur', () => { space = false; lastMods = 0 })

// ---------- 剪贴板 ----------
const b64 = b => { let s = ''; for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000)); return btoa(s) }
const bytes = s => Uint8Array.from(atob(s), c => c.charCodeAt(0))
let copied = ''   // 没写成系统剪贴板时，至少能在这个页面里粘贴
/** 三视图、平面展开图：窗口、属性栏里点了“拷贝”，Swift 那边准备好了就写剪贴板 */
function copyFigure() { if (call('hasFigure')) copy(false, false, null, false, true) }
ui.afterAct = copyFigure
async function copy(cut, svg = false, cd = null, scene = false, figure = false) {
  const r = call('copy', { f: cut, v: figure ? 'figure' : scene ? 'scene' : svg ? 'svg' : undefined }); ui.changed()
  if (r.text) {   // 三维画板里选中的对象：构造脚本
    copied = r.text
    if (cd) { try { cd.setData('text/plain', r.text); return } catch {} }
    try { await navigator.clipboard.writeText(r.text) }
    catch { note('已拷贝到 GeoSketch 内部；浏览器不让写系统剪贴板') }
    return
  }
  if (!r.objects) return
  copied = r.objects
  try {
    if (!r.png) {   // 拷贝成 SVG：只给 SVG 源码
      if (native) await native.write({ objects: r.objects, png: '', flat: '', svg: r.svg })
      else await navigator.clipboard.writeText(r.svg)
      return void (copied = '')
    }
    const png = new Blob([bytes(r.png)], { type: 'image/png' })
    if (native) {
      // flat：像素里藏了数据的图，给只认位图的软件
      const ok = await native.write({ objects: r.objects, png: r.png, flat: b64(new Uint8Array(await (await hide(png, r.objects)).arrayBuffer())), svg: r.svg || '', emf: !!r.emf })
      if (r.emf && ok === false) note('没能生成 EMF，这次按图片拷贝了')
      return void (copied = '')
    }
    // Safari 只允许在按键的当下写，所以图片以后再给
    await navigator.clipboard.write([new ClipboardItem({ 'image/png': hide(png, r.objects) })])
    copied = ''   // 已经在系统剪贴板里了；别处再拷贝了东西，就不该粘出这个
  } catch { note(native ? '剪贴板正被别的程序占用，只拷贝到了这个窗口里' : '已拷贝到 GeoSketch 内部；浏览器不让写系统剪贴板') }
}
/** 图片里有 GeoSketch 的图形就还原：先看像素，再看 PNG 的附加数据 */
async function restore(b, x, y) {
  const t = await find(new Blob([b]))
  return t ? call('objects', { v: t, x, y }) : call('restore', { v: b64(b), x, y })
}
async function insertImage(f, x, y) { const b = new Uint8Array(await f.arrayBuffer()); if (!await restore(b, x, y)) { call('import', { v: b64(b), x, y }); note('图里没有图形数据，已作为图片插入。从 Word 来的图：存盘后把 .docx 拖进来可以取回') } }
/** 文字和图一起拷贝时，RTF 里可能有原图。只拷一张图时 Word（Mac）不给 RTF，给的图按显示大小重画过，像素里的数据已经没了 */
const rtfImages = t => (t.match(/89504e470d0a1a0a[0-9a-f\s]+/gi) || []).map(h => Uint8Array.from(h.replace(/\s+/g, '').match(/../g), x => parseInt(x, 16)))
async function paste(rtf, files) {
  let n = 0
  for (const b of rtfImages(rtf)) if (await restore(b)) n++
  if (!n && files.length) await insertImage(files[0])
  else if (!n && copied) call('objects', { v: copied })
  ui.changed()
}
/** 桌面端：能读到 Office、WPS 剪贴板里的原图。返回是否粘贴了东西 */
async function pasteNative() {
  const c = await native.read()
  if (c.objects && call('objects', { v: c.objects })) return true
  let n = 0
  for (const b of (c.gvml && call('docx', { v: c.gvml })) || []) if (await restore(bytes(b))) n++
  if (!n) for (const b of rtfImages(c.rtf || '')) if (await restore(b)) n++
  if (n) { note('已还原 Office 图片里的图形，可以继续编辑'); return true }
  if (c.png) await insertImage(new Blob([bytes(c.png)]))
  return !!c.png
}
async function pasteAny(rtf, files) {
  if (!native) return paste(rtf, files)
  let done = false
  try { done = await pasteNative() } catch (e) { note('读不了剪贴板：' + e.message) }
  if (!done && files.length) await importFile(files[0])
  else if (!done && copied) call('objects', { v: copied })
  ui.changed()
}
/** 三维画板：文字是构造脚本；图片里（或桌面端的剪贴板里）有拷来的整个场景 */
async function pasteSpace(txt, files) {
  if (native) { try { txt = (await native.read()).objects || txt } catch {} }
  for (const f of files) txt = await find(f) || txt
  if (txt ||= copied) call('pasteSpace', { v: txt })
  ui.changed()
}
async function pasteMenu() {
  if (state.is3D) {
    let txt = ''; const files = []
    try { for (const i of await navigator.clipboard.read()) for (const t of i.types) { if (t === 'text/plain') txt = await (await i.getType(t)).text(); else if (t.startsWith('image/')) files.push(await i.getType(t)) } } catch {}
    return pasteSpace(txt, files)
  }
  if (native) return pasteAny('', [])
  const out = []; let rtf = ''
  try { for (const i of await navigator.clipboard.read()) for (const t of i.types) { if (t.startsWith('image/')) out.push(await i.getType(t)); else if (t === 'text/rtf') rtf = await (await i.getType(t)).text() } } catch {}
  await paste(rtf, out)
}
const inCanvas = () => !typing() && $('modal').hidden && $('prefs').hidden && !String(getSelection())
document.addEventListener('copy', e => { if (inCanvas()) { e.preventDefault(); copy(false, false, e.clipboardData) } })
document.addEventListener('cut', e => { if (inCanvas()) { e.preventDefault(); copy(true, false, e.clipboardData) } })
document.addEventListener('paste', e => {
  if (!inCanvas()) return; e.preventDefault()
  if (state.is3D) return void pasteSpace(e.clipboardData.getData('text/plain'), [...e.clipboardData.files].filter(f => f.type.startsWith('image/')))
  pasteAny(e.clipboardData.getData('text/rtf'), [...e.clipboardData.files].filter(f => f.type.startsWith('image/') || native && /\.docx$/i.test(f.name)))
})

// ---------- 文件 ----------
let handle = null, savedJSON = ''
const docName = () => ($('doc-name').value.trim() || '未命名').replace(/[\\/:*?"<>|]/g, '-')
async function save(as = false) {
  const j = call('save')
  try {
    if (native) {
      const r = await native.save({ path: as ? '' : path, name: docName() + '.geosketch', text: j })
      if (!r) return false
      setFile(r.path, r.name)
    } else if (window.showSaveFilePicker) {
      handle ||= await showSaveFilePicker({ suggestedName: docName() + '.geosketch', types: [{ description: 'GeoSketch 画板', accept: { 'application/json': ['.geosketch'] } }] })
      const w = await handle.createWritable(); await w.write(j); await w.close(); $('doc-name').value = handle.name.replace(/\.geosketch$/, '')
    } else hooks.download(docName() + '.geosketch', 'application/json', new TextEncoder().encode(j))
    savedJSON = j; note('已存储'); keep('geosketch-name', $('doc-name').value); ui.changed()
    return true
  } catch (e) { if (e.name !== 'AbortError') note('没有存成：' + e.message); return false }
}
/** 缩放、平移、旋转视角不算改动 */
const content = j => { try { const o = JSON.parse(j); delete o.view; if (o.space?.scenes) for (const s of o.space.scenes) delete s.view; return JSON.stringify(o) } catch { return j } }
const hasContent = () => state.is3D ? (state.objects > 0 || (state.space?.scenes.length ?? 0) > 1) : state.objects > 0
const changed = () => hasContent() && content(call('save')) !== content(savedJSON)
const fresh = () => !hasContent() && !path && !savedJSON
let path = ''   // 桌面端：对应的文件
function setFile(p, name) { path = p; $('doc-name').value = name.replace(/\.(geosketch|json)$/i, ''); $('doc-name').readOnly = !!p }
function newDoc() {
  if (native) return void native.newWindow({})
  if (changed() && !confirm('现在的画板还没有存成文件，新建会清空它。继续吗？')) return
  if (state.banner) call('bannerEnd'); call('new'); handle = null; savedJSON = ''; $('doc-name').value = '未命名'; ui.changed()
}
function newSpaceDoc() {
  if (native) return void native.newWindow({ path: '', name: '未命名', text: call('newSpaceJSON') })
  if (changed() && !confirm('现在的画板还没有存成文件，新建会清空它。继续吗？')) return
  if (state.banner) call('bannerEnd'); call('newSpace'); handle = null; savedJSON = ''; $('doc-name').value = '未命名'; ui.changed()
}
function pick(accept, f) { const i = $('file'); i.accept = accept; i.value = ''; i.onchange = () => i.files[0] && f(i.files[0]); i.click() }
function openText(text, name, p = '') {
  if (text.startsWith('ggb:')) return openGgb(text.slice(4), name)   // 桌面端读来的 GeoGebra 文件
  if (state.banner) call('bannerEnd')
  const err = call('load', { v: text })
  if (err) { alert(err); return false }
  handle = null; setFile(p, name); savedJSON = call('save'); ui.changed()
  return true
}
const openDoc = async f => /\.ggb$/i.test(f.name) ? openGgb(b64(new Uint8Array(await f.arrayBuffer())), f.name) : openText(await f.text(), f.name)
/** GeoGebra 文件：转换成新的画板，没有对应的文件（存盘时另存为 .geosketch，不碰原文件） */
function openGgb(data, name) {
  if (state.banner) call('bannerEnd')
  const r = call('ggb', { v: data })
  if (r.error) { alert('打不开：' + r.error); return false }
  handle = null; setFile('', name.replace(/\.ggb$/i, '')); savedJSON = ''; ui.changed()
  note(r.summary)
  if (r.details) setTimeout(() => alert(r.summary + '\n\n' + r.details + '\n\n存盘时会存成 GeoSketch 画板（.geosketch），不会改动原来的 GeoGebra 文件。'), 50)
  return true
}
async function openFile() {
  if (native) {
    const d = await native.open().catch(e => (alert('打不开：' + e.message), null))
    if (d) fresh() ? openText(d.text, d.name, d.path) : native.newWindow(d)
    return
  }
  if (changed() && !confirm('现在的画板还没有存成文件，打开别的会清空它。继续吗？')) return
  pick('.geosketch,.ggb,application/json', openDoc)
}
const insertFile = () => pick('image/png,image/jpeg,.docx', f => importFile(f))
async function importFile(f, x, y) {
  const n = f.name.toLowerCase()
  if (/\.(geosketch|json|ggb)$/.test(n)) return openDoc(f)
  if (n.endsWith('.docx')) {
    const list = call('docx', { v: b64(new Uint8Array(await f.arrayBuffer())) }); let k = 0
    for (const b of list || []) if (await restore(bytes(b), x, y)) k++
    note(!list ? '这不是有效的 .docx 文件' : k ? `已从文档取回 ${k} 个图形` : '文档里没有 GeoSketch 的图')
  } else await insertImage(f, x, y)
  ui.changed()
}
addEventListener('dragover', e => e.preventDefault()); addEventListener('drop', e => { e.preventDefault(); const f = e.dataTransfer.files[0]; if (!f) return; if (/\.(geosketch|json|ggb)$/i.test(f.name) && changed() && !confirm('打开这个文件会清空现在的画板。继续吗？')) return; const [x, y] = pos(e); importFile(f, x, y) })
// 自动备份。桌面端每个窗口一份，正常关闭就删掉，没正常关闭的下次打开时恢复
const slot = native ? '.' + native.slot : ''
const keep = (k, v) => { v === null ? localStorage.removeItem(k + slot) : localStorage.setItem(k + slot, v) }
const backup = () => { const empty = native && !hasContent(); keep('geosketch-autosave', empty ? null : call('save')); keep('geosketch-name', empty ? null : $('doc-name').value) }
let saveTimer = 0, closing = false
function autosave() {
  clearTimeout(saveTimer)
  saveTimer = setTimeout(() => {
    if (closing) return
    if (native) native.title({ name: $('doc-name').value, changed: changed() })
    try { backup() } catch { note('画板太大，存不下自动备份，请用“存储”存成文件') }
  }, 1200)
}
const kept = localStorage.getItem('geosketch-autosave' + slot)
if (native?.initial && kept) { const other = '.' + (100 + Date.now() % 1e9); localStorage.setItem('geosketch-autosave' + other, kept); localStorage.setItem('geosketch-name' + other, localStorage.getItem('geosketch-name' + slot) || '未命名') }
if (native?.initial) openText(native.initial.text, native.initial.name, native.initial.path)
else if (kept) { call('load', { v: kept }); $('doc-name').value = localStorage.getItem('geosketch-name' + slot) || '未命名' }
addEventListener('beforeunload', () => { if (!closing) try { backup() } catch {} })
if (native) {
  // 关窗口：没存的先问
  native.onclosing = async () => {
    const answer = changed() ? await native.ask({ name: $('doc-name').value }) : 'discard'
    if (answer === 'cancel' || answer === 'save' && !await save()) return
    closing = true
    keep('geosketch-autosave', null); keep('geosketch-name', null)
    native.close({ sure: true })
  }
  // 上次没正常关闭的其他窗口
  if (native.first) for (const k of Object.keys(localStorage)) { const m = /^geosketch-autosave\.(\d+)$/.exec(k); if (m && +m[1] !== native.slot) native.newWindow({ slot: +m[1] }) }
}
document.fonts?.ready.then(() => { call('refont'); ui.changed() })
state = call('state', { p: [0, 0] }); if (!state.showInspector) $('side').hidden = true
// 第一次打开：右侧显示入门，只这一次
if (!localStorage.getItem('geosketch-intro-shown')) { localStorage.setItem('geosketch-intro-shown', '1'); showIntro() }
requestAnimationFrame(loop); ui.focusCanvas()
