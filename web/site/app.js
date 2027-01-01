import { loadKernel, call, X, paint, readOps, hooks, isMac, mem } from './host.js'
import { hide, find } from './pixels.js'
import { ui, keys, el, renderRows, popupMenu, closeMenus, resetThumbs, focusFirst, mathText } from './ui.js'
import { syncKeypad } from './keypad.js'
import { drawInput } from './input.js'
import { setupAssistant, checkModels, findOllama } from './assistant.js'
import { record } from './video.js'
import { setupProblem, drawProblem, importWord } from './problem.js'
import { setupPlugins, pluginAsk } from './plugin.js'
import { setupTabs, dim } from './tabs.js'
import { drawFloats, fitPanels } from './floats.js'
import { manage, dragCell, drawManaged, drawManageBar } from './manage.js'

const BUILD = document.documentElement.dataset.build || 'dev'   // BUILD-TAG
const $ = id => document.getElementById(id)
const PRE = 'geosketch.'
const native = window.geoNative   // Windows 桌面端（windows/bridge.js）：系统剪贴板、文件、窗口；在浏览器里没有
const prefs = {}
for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (k.startsWith(PRE)) prefs[k.slice(PRE.length)] = localStorage.getItem(k) }
// Windows 版：设置、模板另存成文件，和 MCP 共用（windows/SharedStore.cs）；本地存储里留一份一样的。AI 的密钥只留在本地存储
const LOCAL = ['aiConfig'], shared = !!native?.prefs
if (shared) {
  let r = await native.prefs()
  if (!r.ready) { await native.fill({ prefs: Object.fromEntries(Object.entries(prefs).filter(([k]) => !LOCAL.includes(k))) }); r = await native.prefs() }
  for (const k of Object.keys(prefs)) if (!LOCAL.includes(k) && !(k in r.prefs)) { delete prefs[k]; localStorage.removeItem(PRE + k) }
  for (const [k, v] of Object.entries(r.prefs)) if (!LOCAL.includes(k)) { prefs[k] = v; try { localStorage.setItem(PRE + k, v) } catch { } }
  native.onstored = ({ k, v }) => {
    try { v === null ? localStorage.removeItem(PRE + k) : localStorage.setItem(PRE + k, v) } catch { }
    if (window.geo) { call('stored', { k, v }); ui.changed() } else if (v === null) delete prefs[k]; else prefs[k] = v
  }
}
// 以前打开过但没改过设置的：让 Swift 那边知道是老用户，新画板保持原样
if (localStorage.getItem('geosketch-intro-shown')) prefs.helpIntroShown = '{"v":"1"}'
hooks.store = (k, v) => { const file = shared && !LOCAL.includes(k); if (file) native.store({ k, v }).catch(e => note('这次的设置或模板没有存下来：' + e.message)); try { v === null ? localStorage.removeItem(PRE + k) : localStorage.setItem(PRE + k, v) } catch { if (!file) note('浏览器的存储空间满了，这次的设置或模板没有存下来') } }
hooks.download = (n, t, b) => {
  if (native) return void native.exportFile({ name: n.replace(/^图形\./, docName() + '.'), data: b64(b) }).then(ok => ok && note('已导出')).catch(e => note('没有导出：' + e.message))
  const a = el('a'); a.href = URL.createObjectURL(new Blob([b], { type: t })); a.download = n.replace(/^图形\./, $('doc-name').value + '.'); a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000) }
// 别的窗口改了设置、工作区或模板：跟着更新。Windows 版走 onstored，密钥除外
addEventListener('storage', e => { if (e.key?.startsWith(PRE) && window.geo && (!shared || LOCAL.includes(e.key.slice(PRE.length)))) { call('stored', { k: e.key.slice(PRE.length), v: e.newValue }); ui.changed() } })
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
    const { bytes, gif } = await record(p => { note('正在录制… ' + Math.round(p * 100) + '%（Esc 取消）'); return !cancelVideo })
    hooks.download(docName() + (gif ? '.gif' : '.mp4'), gif ? 'image/gif' : 'video/mp4', bytes)
    note((gif ? 'GIF' : 'MP4') + ' 已录好（' + Math.round(bytes.length / 1024) + ' KB）')
  } catch (e) { note('没有录成：' + e.message) }
  finally { videoBusy = false; removeEventListener('keydown', esc); ui.changed() }
}
const note = s => { extraNote = s; noteAt = performance.now(); ui.changed() }

// ---------- 启动 ----------
try {
  await MathJax.startup.promise
  await loadKernel('geo.wasm?v=' + encodeURIComponent(document.documentElement.dataset.build || String(Date.now())), prefs)
} catch (e) { $('load-text').textContent = '打不开：' + (e.message || e) + '。请换用较新的 Chrome、Edge、Firefox 或 Safari。'; throw e }
$('app').hidden = false; $('loading').remove()
window.geo = { call, X }
if (!native || native.first) call('panels', { v: 'start' })   // 上次开着的浮窗不再自动出来

// ---------- 画布 ----------
const cv = $('canvas'), ctx = cv.getContext('2d')
let W = 0, H = 0, dpr = 1, dirty = 3, state = {}
function resize() {
  const r = $('wrap').getBoundingClientRect(), scale = window.devicePixelRatio || 1
  if (W === r.width && H === r.height && dpr === scale) return
  dpr = scale; W = r.width; H = r.height
  cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr); cv.style.width = W + 'px'; cv.style.height = H + 'px'
  // ResizeObserver 在动画帧之后执行，改宽高会清空位图。等下一帧再画，中间就会白一帧。
  X.resize(W, H); draw(); dirty = dirty & ~1 | 2   // 浮窗、两边的宽度跟着重排
}
new ResizeObserver(resize).observe($('wrap')); resize()
hooks.redraw = () => { dirty |= 1; resetThumbs(); if (state.picture) queuePicture() }
ui.changed = () => { dirty |= 3 }
ui.focusCanvas = () => (state?.picture ? picCanvas : cv).focus({ preventScroll: true })
function draw() {
  const n = X.render(), strings = JSON.parse(new TextDecoder().decode(new Uint8Array(mem.buffer, X.outPtr(), n)))
  ctx.setTransform(dpr, 0, 0, -dpr, 0, cv.height)
  paint(ctx, readOps(X.opsCount()), strings, dpr)
}
// 三维画板和二维画板的联动：同一个浏览器（Windows 版的同一个程序）里开着的画板互相通气
let scenes = null, scenesAt = 0, shown = null
try { scenes = new BroadcastChannel('geosketch-scenes') } catch { }
function sendScenes(all = false) {
  if (!state.is3D) return
  const v = call('sceneSend', { f: all })
  if (v) scenes.postMessage({ v })
}
if (scenes) scenes.onmessage = ({ data: m }) => {
  if (m.v) { if (call('sceneReceive', { v: m.v })) ui.changed() }
  else if (m.ask) sendScenes(true)
  else if (m.show && call('sceneShow', { v: m.show })) { scenes.postMessage({ shown: m.show }); native?.activate?.(); ui.changed() }
  else if (m.shown) shown = m.shown
}
const askScenes = () => { if (scenes && call('sceneFollowing')) scenes.postMessage({ ask: 1 }) }
/** 在三维画板里打开场景：已经开着就切过去 */
async function openScene() {
  const [id, text] = call('openScene')
  if (!text) return
  shown = null; scenes?.postMessage({ show: id })
  await new Promise(r => setTimeout(r, 150))
  if (shown === id) return void (native || note('这个场景在另一个标签页里开着，切过去改就行'))
  openBeside(text) || alert('浏览器拦住了新标签页。请允许这个网站弹出窗口，再试一次。')
}
/** 另开一张画板：Windows 版多一个标签页，浏览器里开一个新标签页 */
let besideCount = 0
function openBeside(text, name = '未命名') {
  if (native) { native.newWindow({ path: '', name, text }); return true }
  const n = (Date.now() + besideCount++) % 1e9
  try { localStorage.setItem('geosketch-autosave.' + n, text); localStorage.setItem('geosketch-name.' + n, name) } catch { return false }
  return !!window.open(location.href.split('#')[0] + '#' + n)
}
let openSceneSeen = 0, followSeen = 0
let lastUI = 0
function loop(now) {
  dirty |= X.tick()
  if (!$('motion').hidden && !state.is3D) timelineTick()
  if (scenes && now - scenesAt > 80) { scenesAt = now; sendScenes() }
  if (dirty & 1) { dirty &= ~1; draw() }
  if (dirty & 2 && now - lastUI > 45) { dirty &= ~2; lastUI = now; refresh() }
  requestAnimationFrame(loop)
}

// ---------- 界面 ----------
const icons = {}
const loadIcons = () => {
  Object.assign(icons, call('icons'))
  icons.select = '<path d="M5 2.5v15l4-3.8 2.6 6 2.4-1.1-2.6-5.8 5.4-.4z" fill="currentColor"/>'
  icons.text = '<text x="11" y="17" font-size="16" font-family="Georgia,serif" font-style="italic" font-weight="500" text-anchor="middle" fill="currentColor">Tx</text>'
}
let pluginsSeen = 0
loadIcons()
const spaceIcons = call('spaceIcons')
spaceIcons.select = icons.select
spaceIcons.text = icons.text
const svg = (t, is3D = false) => `<svg viewBox="0 0 22 22" aria-hidden="true">${(is3D ? spaceIcons : icons)[t] || ''}</svg>`
ui.icon = (t, is3D = !!state.is3D) => svg(t, is3D)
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
let tab = 'i', paletteSig = '', sceneSig = '', renamingScene = -1, was3D = null, sheetID = '', helpSeen = 0, aiSeen = 0, propertiesSeen = 0, sideSeen = 0, aiCheckSeen = 0, aiFindSeen = 0, pluginSeen = 0, pluginAskSeen = 0, updateSeen = 0, prefsSeen = 0, inspectorSeen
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
// 图片编辑器单独接收手势，主画布维持原来的缩放和工具。
const picCanvas = $('picture-canvas')
let picFrame = 0, picPointer = null
function queuePicture() {
  if (picFrame || !state.picture) return
  picFrame = requestAnimationFrame(() => {
    picFrame = 0
    if (!state.picture) return
    const { width, height } = picCanvas.getBoundingClientRect()
    const w = Math.round(width * dpr), h = Math.round(height * dpr)
    if (w < 1 || h < 1) return
    if (picCanvas.width !== w || picCanvas.height !== h) { picCanvas.width = w; picCanvas.height = h }
    const c = picCanvas.getContext('2d')
    c.setTransform(dpr, 0, 0, -dpr, 0, h)
    c.clearRect(0, 0, width, height)
    const n = X.pictureRender(width, height)
    const strings = JSON.parse(new TextDecoder().decode(new Uint8Array(mem.buffer, X.outPtr(), n)))
    paint(c, readOps(X.opsCount()), strings, dpr)
  })
}
new ResizeObserver(queuePicture).observe(picCanvas)
function pictureAction(k, v) {
  if (picPointer != null) { X.pictureMouse(5, 0, 0); picPointer = null }
  call('picture', { k, v })
  dirty |= 1
  refresh()
}
function refreshPicture(pic, writing) {
  const overlay = $('picture-overlay')
  if (!pic && overlay.hidden) return
  const opening = overlay.hidden
  overlay.hidden = !pic
  for (const node of document.querySelectorAll('#app > main, #app > header')) node.inert = !!pic
  if (writing && overlay.contains(document.activeElement)) document.activeElement.blur()
  overlay.inert = writing
  if (!pic) { ui.focusCanvas(); return }
  const modes = $('picture-modes')
  if (!modes.children.length) for (const name of pic.tools) {
    const b = document.createElement('button')
    b.textContent = name
    b.onclick = () => pictureAction('tool', name)
    modes.append(b)
  }
  for (const b of modes.children) b.setAttribute('aria-pressed', b.textContent === pic.active)
  for (const b of overlay.querySelectorAll('[data-picture]')) {
    const k = b.dataset.picture
    b.disabled = k === 'restore' ? !pic.edited : k === 'undo' || k === 'redo' ? !pic[k] : false
    b.onclick = () => pictureAction(k)
  }
  $('picture-hint').textContent = pic.hint
  renderRows($('picture-options'), pic.controls)
  if (opening) picCanvas.focus()
  queuePicture()
}
function picPoint(e, action) {
  const r = picCanvas.getBoundingClientRect()
  X.pictureMouse(action, e.clientX - r.left, r.bottom - e.clientY)
  queuePicture()
}
picCanvas.onpointerdown = e => {
  if (e.button || picPointer != null) return
  e.preventDefault()
  picPointer = e.pointerId
  picCanvas.setPointerCapture(picPointer)
  picPoint(e, 0)
}
picCanvas.onpointermove = e => {
  if (picPointer == null) picPoint(e, 3)
  else if (picPointer === e.pointerId) picPoint(e, 1)
}
picCanvas.onpointerup = e => {
  if (picPointer !== e.pointerId) return
  picPointer = null
  picPoint(e, 2)
  refresh()
}
picCanvas.onpointercancel = picCanvas.onlostpointercapture = e => {
  if (picPointer === e.pointerId) { picPointer = null; picPoint(e, 5) }
}
picCanvas.onpointerleave = e => { if (picPointer == null) picPoint(e, 4) }

let wasManaging = false
function refresh() {
  state = call('state', { p: [tab === 't' ? 1 : 0, $('prefs').hidden ? 0 : 1] })
  const is3D = !!state.is3D
  $('app').classList.toggle('space-mode', is3D)
  if (is3D !== was3D) {
    was3D = is3D; renamingScene = -1; sceneSig = ''
    for (const b of $('menus').children) b.hidden = is3D && ['插件', '构造', '变换'].includes(b.dataset.m)
    closeTools()
    if (tab === 'h' && !$('side').hidden) drawHelp()
  }
  const shownMap = is3D ? foldShown3D : foldShown
  // 折叠时显示的工具跟着当前工具变（用快捷键换工具时，它所在的组显示它）
  if (state.folded) for (const sec of state.sections) for (const g of sec.groups) if (g.includes(state.tool)) shownMap[g[0]] = state.tool
  const sig = JSON.stringify([is3D, state.sections, state.toolCards, state.shortcutRevision, state.toolNames, state.folded, state.single, state.manage ?? 0, state.folded ? shownMap : 0, is3D ? 0 : localStorage.getItem(PRE + 'shortcuts')])
  if ((state.plugins ?? pluginsSeen) !== pluginsSeen) { pluginsSeen = state.plugins; loadIcons(); paletteSig = '' }
  if (sig !== paletteSig) { paletteSig = sig; drawPalette(); if (!$('toolpanel').hidden) drawToolPanel() }
  // 管理工具栏时“全部工具”一直开着，从里面拖
  if (!!state.manage !== wasManaging) { wasManaging = !!state.manage; if (wasManaging && state.panels.bare) runBare(); if (!is3D) wasManaging ? openTools() : closeTools() }
  drawManageBar(state, t => svg(t, is3D)); drawToolEnds(is3D)
  $('blank').hidden = is3D || !!guideEnd || !!state.objects || state.tool !== 'select' || state.input?.new != null
  $('side-title').textContent = tab === 't' ? '模板' : state.sideTitle; $('side-back').hidden = tab !== 't'
  for (const b of $('palette').querySelectorAll('button')) { const open = b.dataset.t === 'function' && !is3D && !!state.input?.new, on = b.dataset.t === state.tool; b.classList.toggle('on', on); b.classList.toggle('open', open); b.setAttribute('aria-pressed', on || open) }
  $('hint').textContent = keys(performance.now() - noteAt < 4000 && extraNote ? extraNote : state.hint); $('hint').classList.toggle('smart', state.smart); $('hint').title = $('hint').textContent
  if (state.appearance !== appearance) { appearance = state.appearance; applyTheme() }
  $('coord').hidden = is3D; $('coord').replaceChildren(mathText(state.coord)); $('zoom').textContent = state.zoom + '%'
  $('z-slider').hidden = is3D
  if (!is3D && !zsDragging) $('z-slider').value = Math.round((Math.log10(Math.min(1000, Math.max(10, state.zoom))) - 1) / 2 * 1000)
  // 三维画板：顶栏视角预设/投影、坐标轴/网格开关、画布底部场景标签
  const sp = state.space
  $('space-controls').hidden = !is3D
  $('scene-tabs').hidden = !is3D; $('scene-sep').hidden = !is3D
  if (is3D && sp) {
    for (const b of $('space-presets').children) b.classList.toggle('on', b.dataset.p === sp.preset)
    const obl = sp.preset === 'oblique'
    $('space-proj').title = obl ? '斜二测本身是平行投影' : '平行投影（课本、讲义）或透视投影（近大远小，课堂演示更直观）'
    for (const b of $('space-proj').children) {
      b.classList.toggle('on', b.dataset.proj === (sp.perspective ? 'perspective' : 'parallel'))
      b.disabled = obl
    }
    const sSig = JSON.stringify([sp.scenes, sp.currentScene, renamingScene])
    if (sSig !== sceneSig) { sceneSig = sSig; drawSceneTabs(sp) }
  }
  $('b-undo').disabled = !state.undo; $('b-redo').disabled = !state.redo; if (lastVideo === null) lastVideo = state.videoRequest
  else if (state.videoRequest > lastVideo) { lastVideo = state.videoRequest; startVideo() }
  $('anim').hidden = is3D || !!state.motion || (!state.animating && !state.paused); $('motion').hidden = !state.motion; $('timeline').hidden = is3D; if (state.motion) renderRows($('motion-rows'), state.motion); $('b-anim-pause').textContent = state.animating ? '⏸' : '▶'; $('b-anim-pause').title = state.animating ? '全部暂停（停在这里，可以撤销）' : '继续播放'; $('b-anim-step').hidden = state.animating; $('b-anim-rate').value = String(state.rate); $('b-clear').hidden = is3D || !state.traced; $('b-iter-next').hidden = is3D || !state.iterNext
  setCursor(panning ? 'grabbing' : space ? 'grab' : state.cursor)
  if (tab === 'i') renderRows($('p-i'), state.inspector)
  if (tab === 't' && state.templates) renderRows($('p-t'), state.templates)
  if (state.settings) {
    renderRows($('prefs-rows'), state.settings)
    for (const b of $('prefs-nav').querySelectorAll('button')) b.classList.toggle('on', Number(b.dataset.page) === state.settingsPage)
    $('prefs-reset').hidden = state.settingsPage > 5 && state.settingsPage !== 9
    $('prefs-dirty').textContent = state.settingsDirty ? '有改动未保存' : ''; $('prefs-revert').hidden = !state.settingsDirty
  }
  $('banner').hidden = !state.banner
  if (state.banner) { $('banner-text').textContent = state.banner; $('banner-ok').textContent = state.bannerOK }
  $('cmd').hidden = is3D || !state.commandInput
  if (tab === 'h' && state.tool !== helpNow) { helpNow = state.tool; drawHelpNow(); $('p-h').scrollTop = 0 }
  if (state.help !== helpSeen) { helpSeen = state.help; toggleHelp() }
  if ((state.openScene ?? openSceneSeen) !== openSceneSeen) { openSceneSeen = state.openScene; openScene() }
  if ((state.followAsk ?? followSeen) !== followSeen) { followSeen = state.followAsk; askScenes() }
  if (state.assistant !== aiSeen) { aiSeen = state.assistant; if (ai) toggleAI() }
  // 设置里、MCP 改了“显示右侧属性栏”：开着的窗口马上跟着变
  if (state.showInspector !== inspectorSeen) { if (inspectorSeen !== undefined) $('side').hidden = !state.showInspector; inspectorSeen = state.showInspector }
  // 三维状态没有二维属性请求，保留上次已处理的编号，切回来时不要重复打开属性页。
  if (!is3D && state.properties !== propertiesSeen) { propertiesSeen = state.properties; if (propertiesSeen) showTab('i') }
  if ((state.templatesAsk ?? templatesSeen) !== templatesSeen) { templatesSeen = state.templatesAsk; if (templatesSeen) showTab('t') }
  if (state.sideToggle !== sideSeen) { sideSeen = state.sideToggle; toggleSide() }
  if (state.pluginPick !== pluginSeen) { pluginSeen = state.pluginPick; if (pluginSeen) pick('.gsplugin,.json,.js,application/json', async f => { const err = call('installPlugin', { v: await f.text() }); if (err) alert(err); ui.changed() }) }
  if ((state.pluginAsk ?? pluginAskSeen) !== pluginAskSeen) { pluginAskSeen = state.pluginAsk; pluginAsk(pick) }
  if (state.prefs !== prefsSeen) { prefsSeen = state.prefs; if (prefsSeen) { $('prefs').hidden = false; $('prefs-rows').scrollTop = 0; ui.changed() } }
  if (state.updateCheck !== updateSeen) { updateSeen = state.updateCheck; if (updateSeen) checkUpdate(true) }
  if (state.aiCheck !== aiCheckSeen) { aiCheckSeen = state.aiCheck; if (ai) checkModels() }
  if (state.aiFind !== aiFindSeen) { aiFindSeen = state.aiFind; if (ai) findOllama() }
  const bar = state.toolbar; $('b-ai').hidden = !bar.ai; $('b-export').hidden = !bar.export; $('b-help').hidden = !bar.help; $('b-motion').hidden = !bar.motion; $('b-style').hidden = is3D; drawTransformBar(state.transform); $('b-motion').classList.toggle('on', !!state.motion); $('b-side').hidden = !bar.side
  drawProblem(state)
  const s = state.sheet
  refreshPicture(state.picture, !!s)
  $('modal').hidden = !s
  if (s) {
    $('sheet-title').textContent = s.title; $('modal').firstElementChild.classList.toggle('wide', s.wide)
    $('sheet-cancel').hidden = s.hasCancel === false
    $('sheet-ok').textContent = s.ok; $('sheet-ok').hidden = !s.hasOK; $('sheet-ok').disabled = !s.enabled
    renderRows($('sheet-rows'), s.rows)
    if (s.id !== sheetID) {
      sheetID = s.id
      const rows = $('sheet-rows')
      // 再次换字时 MathLive 可能已加载，但新的输入框还没挂载。
      const field = state.picture && rows.querySelector('math-field')
      if (field) field.addEventListener('mount', () => requestAnimationFrame(() => {
        if (sheetID === s.id && field.isConnected && document.activeElement === document.body) focusFirst(rows, 'math-field')
      }), { once: true })
      if (!focusFirst(rows, 'textarea,input[type=text],math-field')) $('sheet-ok').focus()
    }
  } else if (sheetID) { sheetID = ''; ui.focusCanvas() }
  drawInput(is3D ? null : state.input); fitPanels(state); drawFloats(state, svg)
  syncKeypad()
  autosave()
}
let templatesSeen = 0
let lastTab = 'i'   // 关掉说明后回到原来的页
function showTab(t) {
  if (t !== 'h' && t !== 'a') lastTab = t
  if (state.panels?.bare) runBare()
  tab = t; $('side').hidden = false; $('side-head').hidden = t === 'h' || t === 'a'; $('help-head').hidden = t !== 'h'; $('ai-head').hidden = t !== 'a'
  for (const k of 'itha') $('p-' + k).hidden = k !== t
  if (t === 'h') drawHelp(); if (t === 'a') ai.focus()
  dirty |= 2
}
$('side-back').onclick = () => showTab('i')
const toggleSide = () => { if (state.panels.bare) { runBare(); $('side').hidden = false } else $('side').hidden = !$('side').hidden; ui.changed() }
const runBare = () => { call('run', { v: 'cmd:canvasOnly' }); ui.changed() }
$('b-side').onclick = toggleSide
const toggleHelp = () => showTab(tab === 'h' && !$('side').hidden ? lastTab : 'h')
$('b-help').onclick = toggleHelp; $('b-motion').onclick = () => { call('motionConsole'); ui.changed() }; $('help-close').onclick = () => showTab(lastTab)
// AI 助手：只在桌面版里有（要经桌面程序联网）
const ai = native ? setupAssistant(native, () => openPrefs(8)) : null
const toggleAI = () => showTab(tab === 'a' && !$('side').hidden ? lastTab : 'a')
call('platform', { v: (native ? 'Windows 版 ' + String(native.version || '') : '网页版') + '|' + navigator.userAgent })
if (native) { call('native', { v: native.exe }); $('b-ai').onclick = toggleAI; $('ai-close').onclick = () => showTab(lastTab) }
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

const copyTaken = () => { const t = call('take'); if (t) (async () => navigator.clipboard.writeText(t))().catch(() => note('浏览器不让写剪贴板，请在代码框里手动复制')) }
$('sheet-ok').onclick = () => { call('sheetOK'); copyFigure(); copyTaken(); resetThumbs(); ui.changed() }
$('sheet-cancel').onclick = () => { call('sheetCancel'); ui.changed() }
ui.note = note
function openPrefs(page) { if (page >= 0) call('settingsPage', { x: page }); call('openSettings'); $('prefs').hidden = false; ui.changed(); if (ai) findOllama() }
// 数字是内核里的页号（样式后来加的，排在第二）
for (const [i, n] of [[0, '常规'], [9, '样式'], [1, '标签'], [2, '坐标系'], [3, '作图与变换'], [4, '画布与导出'], [5, '吸附'], [6, '快捷键'], [7, '工作区'], ...(native ? [[8, 'AI 助手']] : [])]) { const b = el('button', '', n); b.dataset.page = i; b.onclick = () => { stopRecording(); call('settingsPage', { x: i }); $('prefs-rows').scrollTop = 0; ui.changed() }; $('prefs-nav').append(b) }
// 左下角的版本号，形如 0.3.3 或 0.3.3-dev+47d4ed4.1206（见 windows/build.sh）
if (native?.version) {
  const [v, dev] = String(native.version).split('-dev+')
  $('prefs-nav').append(el('div', 'ver', '版本 ' + v + (dev ? '\n开发版 ' + dev.replace(/\.(\d\d)(\d\d)$/, ' · $1-$2') : '')))
}
// 检查更新（Windows 版；网页版总是最新的）：一天最多自动查一次，查到了只在画布上方提示一条
const newer = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0); return false }
async function checkUpdate(manual) {
  if (!native?.version) return
  const [mine, dev] = String(native.version).split('-dev+')
  if (!manual && (dev || !call('checksUpdates') || Date.now() - (Number(localStorage.updateCheckedAt) || 0) < 864e5)) return
  try {
    const r = await fetch(native.updateApi || 'https://api.github.com/repos/Allen-Lofy/GeoSketch/releases/latest', { cache: 'no-store' })
    if (!r.ok) throw new Error(r.status)
    const release = await r.json(), v = String(release.tag_name || '').replace(/^v/, '')
    localStorage.updateCheckedAt = Date.now()
    if (!/^\d+(\.\d+)+$/.test(v) || !newer(v, mine)) { if (manual) alert('已经是最新版（' + mine + '）'); return }
    if (!manual && localStorage.updateSkipped === v) return
    offerUpdate(v, (release.assets || []).find(a => /^GeoSketch-Setup-.*\.exe$/.test(a.name) && /^sha256:[0-9a-f]{64}$/i.test(a.digest)))
    if (manual) $('prefs').hidden = true
  } catch { if (manual) alert('连不上 GitHub，请检查网络') }
}
/// 画布上方的提示条：点“更新”才下载，下载好点了才装。setup：发布里的安装程序；没有就只给下载页
function offerUpdate(v, setup) {
  const bar = $('update'), hide = () => { bar.hidden = true }
  const button = (t, run, kind = '') => { const b = el('button', kind, t); b.onclick = run; return b }
  const page = t => { const a = el('a', 'btn', t); a.href = 'https://github.com/Allen-Lofy/GeoSketch/releases/tag/v' + v; a.target = '_blank'; a.rel = 'noopener'; return a }
  const show = (text, ...rest) => { bar.replaceChildren(el('span', '', text), ...rest); bar.hidden = false }
  const no = button('✕', hide, 'icon'); no.title = '这次不看'; no.setAttribute('aria-label', '关闭')
  const mb = n => (n / 1e6).toFixed(1)
  const download = async () => {
    show('正在下载 GeoSketch ' + v + '…', button('取消', () => native.updateCancel()))
    native.onupdated = ({ got }) => { bar.firstChild.textContent = `正在下载 GeoSketch ${v}：${mb(got)} / ${mb(setup.size)} MB` }
    try { await native.update({ url: setup.browser_download_url, sha256: setup.digest.slice(7).toLowerCase(), version: v }) }
    catch (e) { if (e.message === '取消了') return start(); return show('没有下载成功：' + e.message, button('再试一次', download, 'primary'), page('下载页'), no) }
    // 解压就用的那一份：装到电脑上，以后就在原地更新
    show(`GeoSketch ${v} 下载好了` + (native.installed ? '' : '，会装进电脑，以后从开始菜单打开'), button('重新打开并更新', () => native.updateNow(), 'primary'), button('以后再说', hide))
  }
  const start = () => show('GeoSketch ' + v + ' 可以更新了', ...(setup ? [button('更新', download, 'primary'), page('更新内容')] : [page('下载页')]), button('跳过这一版', () => { localStorage.updateSkipped = v; hide() }), no)
  start()
}
setTimeout(() => checkUpdate(false), 3000)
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
function pickTool(t) { call('tool', { v: t }); ui.changed(); if (t !== 'function' || state.is3D) ui.focusCanvas() }
function groupMenu(x, y, g, cur = state.tool) {
  const tips = call('tools'), shownMap = state.is3D ? foldShown3D : foldShown
  return popupMenu(x, y, g.map(t => ({ t: tips[t], on: t === cur, run: () => { shownMap[g[0]] = t; pickTool(t) } })))
}
// 卡片放在滚动容器外面；跨过按钮之间的空隙时沿用刚才的悬停时间。
let hintTimer, hintButton, hintCard, hintWarmUntil = 0
function dismissHint() {
  clearTimeout(hintTimer)
  hintCard?.remove()
  hintCard = hintButton = null
  hintWarmUntil = 0
}
function makeHintCard(info) {
  const card = el('div', 'tool-hint'), head = el('div', 'hint-head')
  card.setAttribute('aria-hidden', 'true')
  head.append(el('b', '', info.title))
  if (info.key) head.append(el('span', '', keys(info.key)))
  const drawing = el('div', 'hint-drawing')
  // 只有内置路径来自绘图器，插件的名字、说明、快捷键按纯文本显示。
  drawing.innerHTML = '<svg viewBox="0 0 216 90">' + info.diagram + '</svg>'
  for (const label of info.captions) {
    const text = document.createElementNS('http://www.w3.org/2000/svg', 'text')
    text.setAttribute('x', label.x)
    text.setAttribute('y', label.y)
    text.textContent = label.text
    drawing.firstChild.append(text)
  }
  card.append(head, el('div', 'hint-summary', info.summary), drawing)
  return card
}
function bindHint(button, info) {
  const leave = () => {
    if (hintButton !== button) return
    const warm = !!hintCard
    dismissHint()
    if (warm) hintWarmUntil = performance.now() + 160
  }
  const enter = () => {
    if (hintButton === button) return
    const warm = hintCard || performance.now() < hintWarmUntil
    dismissHint()
    hintButton = button
    hintTimer = setTimeout(() => {
      const rect = button.getBoundingClientRect(), palette = $('palette').getBoundingClientRect()
      if (!button.isConnected || rect.bottom < palette.top || rect.top > palette.bottom) return
      const card = hintCard = makeHintCard(info)
      document.body.append(card)
      card.style.left = (palette.right + 12) + 'px'
      card.style.top = Math.max(6, Math.min(rect.top, innerHeight - card.offsetHeight - 8)) + 'px'
    }, warm ? 0 : 600)
  }
  button.addEventListener('pointerenter', e => { if (!e.buttons && e.pointerType !== 'touch') enter() })
  button.addEventListener('pointerleave', leave)
  button.addEventListener('focus', () => { if (button.matches(':focus-visible')) enter() })
  button.addEventListener('blur', leave)
  button.setAttribute('aria-description', info.summary)
}
document.addEventListener('pointerdown', dismissHint, true)
window.addEventListener('blur', dismissHint)
window.addEventListener('resize', dismissHint)
$('palette').addEventListener('scroll', dismissHint)
/** 工具栏最上、最下两个按钮：输入区；全部工具（正在用的工具不在工具栏里时写着它） */
function drawToolEnds(is3D) {
  $('b-input').hidden = $('b-tools').hidden = is3D
  if (is3D) return
  $('b-input').classList.toggle('on', !!state.input)
  const away = !state.sections.some(s => s.groups.some(g => g.includes(state.tool))), open = !$('toolpanel').hidden, B = $('b-tools'), key = [away && state.tool, open, state.plugins].join()
  if (B.dataset.key === key) return
  B.dataset.key = key; B.classList.toggle('on', away || open); B.setAttribute('aria-expanded', open)
  B.innerHTML = away ? svg(state.tool) : '<svg viewBox="0 0 22 22"><path d="M11 5v12M5 11h12"/></svg>'
  B.append(el('span', '', away ? call('shortNames')[state.tool] : '全部工具'))
}
$('b-input').onclick = () => { call('curvePanel'); ui.changed() }
// “全部工具”面板：搜索、换工作区；单击临时用一次，拖到工具栏就固定
const openTools = () => { dismissHint(); $('toolpanel').hidden = false; $('tp-q').value = ''; drawToolPanel(); $('tp-q').focus(); ui.changed() }
function closeTools() { if ($('toolpanel').hidden) return; $('toolpanel').hidden = true; ui.changed() }
$('b-tools').onclick = () => $('toolpanel').hidden ? openTools() : closeTools()
document.addEventListener('pointerdown', e => { if (!state.manage && !e.target.closest('#toolpanel, #tools, .menu, #guide')) closeTools() }, true)
$('tp-manage').onclick = () => manage('begin')
$('tp-q').oninput = () => drawToolPanel()
$('toolpanel').addEventListener('keydown', e => {
  if (e.isComposing) return
  if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); if ($('tp-q').value) { $('tp-q').value = ''; drawToolPanel(); $('tp-q').focus() } else { state.manage ? manage('end') : closeTools(); ui.focusCanvas() } }
  else if (e.key === 'Enter' && e.target === $('tp-q')) { e.preventDefault(); $('tp-list').querySelector('button')?.click() }
})
$('tp-fold').onchange = () => { call('toggleFolded'); ui.changed() }; $('tp-single').onchange = () => { call('toggleSingle'); ui.changed() }; $('tp-names').onchange = () => { call('toggleNames'); ui.changed() }
function drawToolPanel() {
  const q = $('tp-q').value, P = call('toolPanel', { v: q }), names = call('shortNames'), tips = call('tools'), act = (n, x) => { call(n, x); ui.changed(); drawToolPanel() }
  $('tp-single').checked = state.single; $('tp-fold').checked = state.folded; $('tp-fold').disabled = state.single; $('tp-names').checked = !!state.toolNames; $('tp-note').textContent = P.note; $('tp-note').hidden = !P.note
  $('tp-hint').textContent = state.manage ? '单击或拖到左边，放进工具栏' : '蓝色的已经在工具栏里'; $('tp-manage').hidden = !!state.manage
  const all = call('workspaces'), fixed = all.filter(w => P.fixed.includes(w[0])), chips = ([id, name, on]) => {
    const b = el('button', on ? 'chip on' : 'chip', name); b.setAttribute('aria-pressed', !!on); b.onclick = () => act('workspace', { v: id })
    b.oncontextmenu = e => { e.preventDefault(); popupMenu(e.clientX, e.clientY, [
      { t: '改名、重新排列…', run: () => { closeTools(); openPrefs(7); act('focusWorkspace', { v: id }) } },
      P.custom.includes(id) ? { t: `删除“${name}”`, run: () => { if (confirm(`删除工作区“${name}”？`)) act('deleteWorkspace', { v: id }) } } : { t: '恢复成自带的样子', off: !P.changed.includes(id), run: () => act('restoreWorkspace', { v: id }) }]) }
    return b
  }
  $('tp-ws').replaceChildren(...fixed.map(chips), el('span', 'dim', '自定义'), ...all.filter(w => !P.fixed.includes(w[0])).map(chips), (() => { const b = el('button', 'chip', '＋ 新建'); b.title = '以现在这套为底，另存一套自己的'; b.onclick = () => act('newWorkspace'); return b })())
  const list = $('tp-list'); list.replaceChildren()
  if (!P.sections.length) list.append(el('p', 'cap', `没有找到“${q}”。换个叫法试试，或在“说明”里搜。`))
  for (const s of P.sections) {
    const g = el('div', 'tp-g'); list.append(el('h3', '', s.name), g)
    for (const t of s.tools) {
      const pinned = P.shown.includes(t), b = el('button', (pinned ? 'pinned' : '') + (t === state.tool ? ' on' : '')); b.innerHTML = svg(t); b.append(el('span', '', names[t] ?? t))
      b.dataset.t = t; b.title = keys(tips[t] ?? ''); if (state.manage) dragCell(b, [t])
      const add = () => { const on = P.shown.includes(t); if (!on) act('placeTool', { v: t }); call('say', { v: `“${names[t]}”${on ? '已经在工具栏里了' : '放进工具栏了'}` }); ui.changed() }
      b.onclick = () => { if (state.manage) return add(); closeTools(); pickTool(t) }
      b.oncontextmenu = e => { e.preventDefault(); popupMenu(e.clientX, e.clientY, [!state.manage ? { t: '管理工具栏…', run: () => manage('begin') } : pinned ? { t: `从工具栏去掉“${names[t]}”`, off: P.fixedTools.includes(t), run: () => act('hideTool', { v: t }) } : { t: '放进工具栏', run: add }]) }
      g.append(b)
    }
  }
}
// 新引导：把要讲的地方照亮，小手示范一遍。文字在 GuideSteps.swift，Mac 版在 GuideView.swift
let guideEnd = null
function startGuide(steps) {
  guideEnd?.()
  if (!steps.length || state.is3D) return
  closeMenus(); closeTools()
  const G = el('div'), hole = el('div', 'g-hole'), fx = el('div', 'g-fx'), card = el('div', 'g-card'), hand = el('div', 'g-hand'), still = matchMedia('(prefers-reduced-motion: reduce)').matches
  G.id = 'guide'; G.setAttribute('role', 'dialog'); G.setAttribute('aria-modal', 'true'); card.setAttribute('aria-live', 'polite')
  hand.innerHTML = '<svg viewBox="0 0 24 24"><path d="M5 2l14 11.500-6.400.9 3.700 7-2.700 1.400-3.600-7.100L5 20z" fill="#111" stroke="#fff" stroke-width="1.400"/></svg>'
  G.append(hole, fx, hand, card); document.body.append(G)
  let at = 0, timers = [], hinted = null
  const box = q => { const e = typeof q === 'string' ? document.querySelector(q) : q; if (!e || !e.getClientRects().length) return null; const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, w: r.width, h: r.height } }
  const join = (a, b) => { if (!a || !b) return a || b; const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y); return { x, y, w: Math.max(a.x + a.w, b.x + b.w) - x, h: Math.max(a.y + a.h, b.y + b.h) - y } }
  const cell = t => { const b = $('palette').querySelector(`[data-t="${t}"]`); b?.scrollIntoView({ block: 'nearest' }); return b }
  const put = (e, x, y) => { e.style.left = x + 'px'; e.style.top = y + 'px' }
  const point = r => { hand.hidden = !r; if (r) put(hand, r.x + r.w * .6, r.y + r.h * .6) }
  const later = (ms, f) => still ? f() : timers.push(setTimeout(f, ms))
  // 面板、工具栏改了以后，下一帧才画好
  const settled = f => { ui.changed(); requestAnimationFrame(() => requestAnimationFrame(() => { if (guideEnd === end) f() })) }
  function end() {
    timers.forEach(clearTimeout); call('guideDemo', { x: 0 }); closeTools(); dim(0); removeEventListener('keydown', key, true); removeEventListener('resize', show); G.remove(); guideEnd = null; ui.changed(); ui.focusCanvas()
  }
  const go = d => { if (at + d >= steps.length) return end(); at = Math.max(0, at + d); show() }
  function key(e) {
    e.stopPropagation()
    if (e.key === 'Tab') return
    if (e.key === 'Escape') { e.preventDefault(); if (steps[at].id === 'ask') answer(false); else end() }
    else if (e.key === 'ArrowRight' && steps[at].id !== 'ask') { e.preventDefault(); go(1) }
    else if (e.key === 'ArrowLeft' && steps[at].id !== 'ask') { e.preventDefault(); go(-1) }
    else if (!G.contains(document.activeElement)) e.preventDefault()
  }
  function answer(yes) { if (yes) call('guide', { v: 'adopt' }); steps = call('guide', { v: 'again' }); at = 0; settled(show) }
  function show() {
    timers.forEach(clearTimeout); timers = []; fx.replaceChildren(); call('guideDemo', { x: 0 })
    const s = steps[at]
    if (s.id === 'workspace') { if ($('toolpanel').hidden) { $('toolpanel').hidden = false; $('tp-q').value = '' } } else closeTools()
    settled(() => { if ($('toolpanel').hidden === false) drawToolPanel(); lay(s) })
  }
  function lay(s) {
    const last = at === steps.length - 1, nav = el('div', 'g-nav'), btn = (t, f, c = '') => { const b = el('button', c, t); b.onclick = f; return b }
    if (s.id === 'ask') nav.append(el('span', 'sp'), btn('保持原来的', () => answer(false)), btn('换成标准模式', () => answer(true), 'primary'))
    else {
      const dots = el('span', 'g-dots'); dots.setAttribute('aria-label', `第 ${at + 1} 步，共 ${steps.length} 步`); steps.forEach((_, i) => dots.append(el('i', i === at ? 'on' : '')))
      nav.append(dots, el('span', 'sp')); if (!last) nav.append(btn('跳过', end, 'plain')); if (at) nav.append(btn('上一步', () => go(-1))); nav.append(btn(last ? '开始画图' : '下一步', () => go(1), 'primary'))
    }
    card.replaceChildren(el('b', '', s.title), el('p', '', keys(s.body)), nav); nav.querySelector('.primary').focus({ preventScroll: true })
    const tool = s.tool ? box(cell(s.tool)) : null
    let r = { ask: () => box('#tools'), tools: () => tool || box('#tools'), tips: () => tool || box('#tools'), input: () => box('#b-input'), snap: () => box('#wrap'), workspace: () => join(box('#tools'), box('#toolpanel')), export: () => box('#b-export') }[s.id]()
    const pad = ['tools', 'tips', 'input', 'export'].includes(s.id) ? 4 : 0
    Object.assign(hole.style, { left: r.x - pad + 'px', top: r.y - pad + 'px', width: r.w + 2 * pad + 'px', height: r.h + 2 * pad + 'px' })
    point({ tools: tool, tips: tool, input: r, export: r, workspace: box([...$('tp-ws').querySelectorAll('.chip')].find(b => b.textContent === '立体几何')) }[s.id])
    const cw = card.offsetWidth, ch = card.offsetHeight, extra = s.id === 'tips' ? 268 : s.id === 'input' ? 236 : s.id === 'tools' && state.folded ? 176 : 0
    let x = r.x + r.w + pad + 18 + extra, y = s.id === 'workspace' || s.id === 'ask' ? 60 : r.y
    if (s.id === 'export') { x = r.x + r.w - cw; y = r.y + r.h + 20 }
    if (s.id === 'snap') { x = r.x + (r.w - cw) / 2; y = r.y + r.h - ch - 40 }
    put(card, Math.max(10, Math.min(innerWidth - cw - 10, x)), Math.max(10, Math.min(innerHeight - ch - 10, y)))
    later(750, () => {
      if (!still && !hand.hidden) { hand.classList.remove('tap'); void hand.offsetWidth; hand.classList.add('tap') }
      if (s.id === 'tools' && state.folded && tool) {
        const g = state.sections.flatMap(x => x.groups).find(g => g.includes(s.tool)), names = call('shortNames')
        if (g?.length > 1) { const p = el('div', 'g-pop'); for (const t of g) { const b = el('div', t === s.tool ? 'on' : ''); b.innerHTML = svg(t); b.append(el('span', '', names[t])); p.append(b) } fx.append(p); put(p, tool.x + tool.w + 12, tool.y) }
      }
      if (s.id === 'tips' && tool) { const c = makeHintCard(call('toolCards')[s.tool]); fx.append(c); put(c, tool.x + tool.w + 14, Math.max(8, Math.min(tool.y, innerHeight - c.offsetHeight - 8))) }
      if (s.id === 'input') {
        const p = el('div', 'g-rows'); fx.append(p); put(p, r.x + r.w + 14, r.y)
        call('guideInput').forEach(([tex, color], i) => { const d = el('div'), dot = el('i'); dot.style.background = color; d.append(dot, mathText('$' + tex + '$')); p.append(d); later(i * 950, () => d.classList.add('on')) })
      }
      if (s.id === 'workspace') { call('guideDemo', { x: 1 }); settled(() => { if (!$('toolpanel').hidden) drawToolPanel(); drag() }) }
    })
    if (s.id === 'snap') { const d = el('div', 'g-snap' + (still ? ' still' : '')); d.innerHTML = snapDemo(s.body.match(/按住 (.+?) 吸中点/)?.[1] ?? ''); fx.append(d); put(d, r.x + (r.w - 420) / 2, Math.max(8, r.y + (r.h - ch - 40 - 220) / 2)) }
  }
  // 从面板里拖一个工具到左边
  function drag() {
    const from = box('#tp-list [data-t="triangleCenters"]')
    later(900, () => point(from))
    later(1900, () => {
      const to = box(cell('parallel')); if (!from || !to || still) return
      const g = el('div', 'g-ghost'); g.innerHTML = svg('triangleCenters'); fx.append(g); put(g, from.x, from.y); void g.offsetWidth; put(g, to.x + 8, to.y + to.h - 6); point({ x: to.x + 20, y: to.y + to.h, w: 10, h: 10 })
    })
    later(2800, () => { fx.replaceChildren(); call('guideDemo', { x: 2 }); settled(() => { if (!$('toolpanel').hidden) drawToolPanel() }) })
  }
  const snapDemo = k => `<svg viewBox="0 0 420 220"><path d="M20 0V220M60 0V220M100 0V220M140 0V220M180 0V220M220 0V220M260 0V220M300 0V220M340 0V220M380 0V220M0 40H420M0 80H420M0 120H420M0 160H420M0 200H420" stroke="#0001"/><path d="M240 60L360 140" stroke="#111" stroke-width="2"/><g fill="#1f6feb" stroke="#111"><circle cx="240" cy="60" r="4.500"/><circle cx="360" cy="140" r="4.500"/><circle class="a" cx="100" cy="80" r="4.500"/></g><g class="a2"><circle cx="100" cy="80" r="10" fill="none" stroke="#1f6feb" stroke-width="1.500"/><text x="100" y="111">吸到格点</text></g><g class="b"><path d="M220 180L300 100" stroke="#1f6feb" stroke-width="2"/><g fill="#1f6feb" stroke="#111"><circle cx="220" cy="180" r="4.500"/><circle cx="300" cy="100" r="4.500"/></g></g><g class="b2"><circle cx="300" cy="100" r="10" fill="none" stroke="#1f6feb" stroke-width="1.500"/><text x="330" y="92">中点</text></g></svg><kbd class="b">按住 ${keys(k)}</kbd>`
  guideEnd = end; dim(60); addEventListener('keydown', key, true); addEventListener('resize', show); show()
}
// 单栏：鼠标停在一格上，右边展开同组剩下的工具；移开收起。Mac 版在 PaletteFlyout.swift
let fly = null, flyFor = null, flyTimer = 0
function closeFly() { clearTimeout(flyTimer); fly?.remove(); flyFor?.classList.remove('fopen'); fly = flyFor = null }
const leaveFly = () => { clearTimeout(flyTimer); flyTimer = setTimeout(closeFly, 180) }
function openFly(b, g) {
  closeFly(); dismissHint(); flyFor = b; b.classList.add('fopen')
  const is3D = !!state.is3D, tips = call('tools'), names = is3D ? null : call('shortNames')
  fly = el('div', 'fly'); fly.setAttribute('role', 'toolbar'); fly.setAttribute('aria-label', '同组的其他工具')
  for (const t of g) {
    if (t === b.dataset.t) continue
    const x = el('button', t === state.tool ? 'on' : ''); x.innerHTML = svg(t, is3D); x.dataset.t = t; x.title = keys(tips[t]); x.append(el('span', '', names ? names[t] : tips[t].replace(/（[^（]*）$/, '')))
    x.onclick = () => { (is3D ? foldShown3D : foldShown)[g[0]] = t; closeFly(); pickTool(t) }
    fly.append(x)
  }
  fly.onpointerenter = () => clearTimeout(flyTimer); fly.onpointerleave = e => { if (e.pointerType === 'mouse') leaveFly() }
  document.body.append(fly); const r = b.getBoundingClientRect()
  fly.style.left = $('tools').getBoundingClientRect().right + 4 + 'px'; fly.style.top = Math.max(6, Math.min(r.top + r.height / 2 - fly.offsetHeight / 2, innerHeight - fly.offsetHeight - 6)) + 'px'
}
function hoverFly(b, g) {
  b.addEventListener('pointerenter', e => { if (e.pointerType !== 'mouse' || e.buttons) return; clearTimeout(flyTimer); if (flyFor !== b) flyTimer = setTimeout(() => openFly(b, g), fly ? 60 : 220) })
  b.addEventListener('pointerleave', e => { if (e.pointerType === 'mouse') leaveFly() })
}
document.addEventListener('pointerdown', e => { if (fly && !fly.contains(e.target) && !flyFor.contains(e.target)) closeFly() }, true)
document.addEventListener('keydown', e => { if (e.key === 'Escape') closeFly() }, true)
addEventListener('blur', closeFly); $('palette').addEventListener('scroll', closeFly)
// 窗口矮时先挤一挤；单栏再放不下就只留图标。放得下就不用滚动
function fitPalette() {
  const P = $('palette'), T = $('tools').classList, single = !!state.single, over = () => P.scrollHeight > P.clientHeight + 1
  T.toggle('one', single); T.toggle('names', !state.is3D && !!state.toolNames); T.remove('compact', 'tight')
  if (state.is3D || !over()) return
  T.add('compact'); if (!over() || !single) return
  if (T.contains('names')) { T.remove('names', 'compact'); if (!over()) return; T.add('compact'); if (!over()) return }
  T.add('tight'); const n = P.querySelectorAll('button').length, h = k => P.style.setProperty('--h', k + 'px')
  h(28); h(Math.max(28, Math.min(34, 28 + Math.floor((P.clientHeight - (P.lastChild.getBoundingClientRect().bottom - P.firstChild.getBoundingClientRect().top) - 14) / n * 2) / 2)))
}
new ResizeObserver(() => { if (state?.sections) { closeFly(); fitPalette() } }).observe($('tools'))
function drawPalette() {
  dismissHint(); closeFly()
  if (state.manage) { drawManaged(state, $('palette'), t => svg(t, !!state.is3D)); return fitPalette() }
  const is3D = !!state.is3D, shownMap = is3D ? foldShown3D : foldShown
  const tips = call('tools'), cards = state.toolCards ? call('toolCards') : {}, names = !is3D && state.toolNames ? call('shortNames') : null, P = $('palette'); P.replaceChildren()
  for (const sec of state.sections) {
    const d = el('div', 'g'); d.setAttribute('role', 'group'); d.setAttribute('aria-label', sec.name)
    if (is3D && sec.name) d.append(el('div', 'sec-name', sec.name))
    for (const g of sec.groups) {
      const fold = state.folded && g.length > 1
      for (const t of fold ? [g.includes(shownMap[g[0]]) ? shownMap[g[0]] : g[0]] : g) {
        const b = el('button'); b.innerHTML = svg(t, is3D); b.dataset.t = t; if (names) b.append(el('span', 'tname', names[t]))
        b.setAttribute('aria-label', keys(tips[t]))
        const flies = fold && state.single   // 单栏：展开的那一排顶替提示卡片
        if (flies) hoverFly(b, g)
        else if (cards[t]) bindHint(b, cards[t])
        else b.title = keys(tips[t]) + (fold ? '；双击、长按或右键换成同组的工具' : '')
        if (fold) { b.append(el('span', 'tri')); b.dataset.group = g.join(',') }
        const key = g.join(',')
        let timer = 0, long = false
        const openGroup = cur => { if (flies) return openFly(b, g); dismissHint(); const r = b.getBoundingClientRect(); groupOpen = { g: key, m: groupMenu(r.right + 4, r.top, g, cur) } }
        b.onpointerdown = e => {
          touchHeld = false; clearTimeout(timer)
          // 这一组正开着：这一下只收起，按得久也不再弹出
          long = !!ui.pressClosed && ui.pressClosed === groupOpen.m && groupOpen.g === key
          if (long) { lastTap = { g: '', at: 0 }; return }
          if (fold && e.button === 0 && !(flies && e.pointerType === 'mouse')) timer = setTimeout(() => { long = true; touchHeld = e.pointerType !== 'mouse'; openGroup() }, 180)
        }
        b.onpointerup = b.onpointerleave = b.onpointercancel = () => clearTimeout(timer)
        b.onclick = e => {
          dismissHint()
          if (long) { long = false; return }
          const twice = fold && !flies && e.detail > 0 && lastTap.g === key && e.timeStamp - lastTap.at <= 450
          lastTap = twice ? { g: '', at: 0 } : { g: key, at: e.timeStamp }
          if (twice) openGroup(t)
          pickTool(t)
        }
        d.append(b)
      }
    }
    P.append(d)
  }
  fitPalette()
}
$('tools').oncontextmenu = e => {
  e.preventDefault(); if (touchHeld) return
  closeFly()
  const btn = e.target.closest('#palette button'), t = btn?.dataset.t, tips = call('tools')
  const g = btn?.dataset.group ? btn.dataset.group.split(',') : null, shownMap = state.is3D ? foldShown3D : foldShown
  // 点在工具上：只有和它有关的；工作区、折叠在空白处
  if (state.manage && btn) return
  const managing = { t: '管理工具栏…', off: !!state.manage, run: () => manage('begin') }
  if (btn) return popupMenu(e.clientX, e.clientY, [
    ...(g ? [...g.map(x => ({ t: tips[x], on: x === state.tool, run: () => { shownMap[g[0]] = x; pickTool(x) } })), { sep: 1 }] : []),
    ...(t?.startsWith('plugin:') ? [{ t: '管理自定义工具和插件…', run: () => pickTool('custom') }] : []), managing])
  popupMenu(e.clientX, e.clientY, [
    { t: '单栏（鼠标停上去展开同组的工具）', on: !!state.single, run: () => { call('toggleSingle'); ui.changed() } },
    { t: '折叠工具栏（双击或长按换同组工具）', on: state.folded, off: !!state.single, run: () => { call('toggleFolded'); ui.changed() } },
    ...(state.is3D ? [] : [{ t: '显示工具名字', on: !!state.toolNames, run: () => { call('toggleNames'); ui.changed() } }]),
    managing, ...(state.is3D ? [{ t: '编辑三维工具栏…', run: editSpaceBar }] : [{ sep: 1 }, ...workspaceMenu()])])
}
// 三维画板：顶栏视角预设 / 投影 / 坐标轴 / 网格，画布底部场景标签与回到斜二测
for (const b of $('space-presets').children) b.onclick = () => { call('spacePreset', { v: b.dataset.p }); ui.changed(); ui.focusCanvas() }
for (const b of $('space-proj').children) b.onclick = () => { call('spaceProjection', { v: b.dataset.proj }); ui.changed(); ui.focusCanvas() }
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
    b.title = '双击改名，右键复制、移动或删除'
    b.onclick = () => { call('spaceScene', { v: 'select', x: i }); ui.changed(); ui.focusCanvas() }
    b.ondblclick = e => { e.preventDefault(); startSceneRename(i) }
    b.oncontextmenu = e => {
      e.preventDefault()
      popupMenu(e.clientX, e.clientY, [
        { t: '重命名…', run: () => startSceneRename(i) },
        { t: '复制场景', run: () => { call('spaceScene', { v: 'duplicate', x: i }); ui.changed() } },
        { t: '往左移', off: i === 0, run: () => { call('spaceScene', { v: 'left', x: i }); ui.changed() } },
        { t: '往右移', off: i === sp.scenes.length - 1, run: () => { call('spaceScene', { v: 'right', x: i }); ui.changed() } },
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
const editSpaceBar = () => { call('editSpaceBar'); openPrefs(7) }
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
$('zoom').style.cursor = 'pointer'; $('zoom').title = '点这里输入缩放百分比'
$('zoom').onclick = () => {
  if (document.getElementById('zoom-input')) return
  const z0 = (call('state', { p: [0, 0] }).zoom || 100), r = $('zoom').getBoundingClientRect(), inp = el('input')
  inp.id = 'zoom-input'; inp.type = 'text'; inp.value = String(Math.round(z0))
  inp.style.cssText = 'position:fixed;z-index:9999;width:' + Math.max(44, Math.round(r.width)) + 'px;'
    + 'height:' + Math.round(r.height) + 'px;box-sizing:border-box;font:inherit;font-size:12px;text-align:center;'
    + 'border:1px solid var(--accent);border-radius:6px;background:#fff;color:#1a1a1f;outline:none;padding:0 2px;'
    + 'left:' + Math.round(r.left) + 'px;top:' + Math.round(r.top) + 'px'
  let finished = false
  const done = ok => {
    if (finished) return
    finished = true
    const t = parseFloat(inp.value.normalize('NFKC').replace('%', '').trim())   // 中文输入法的全角数字也认
    inp.remove()
    if (ok && isFinite(t) && t > 0) call('zoomTo', { x: t })   // 范围由内核管（约 4%–10000%），不受划条的 10%–1000% 限制
    ui.changed()
  }
  inp.onkeydown = e => { e.stopPropagation(); if (e.key === 'Enter') { e.preventDefault(); done(true) } else if (e.key === 'Escape') { e.preventDefault(); done(false) } }
  inp.onblur = () => done(true)
  document.body.appendChild(inp); inp.focus(); inp.select()
}
const run = v => () => { zoomLeft = 0; call('run', { v }); ui.changed() }
async function copySpaceTikZ() {
  const code = call('spaceExport', { v: 'tikz' }); ui.changed()
  if (!code) return
  try { await navigator.clipboard.writeText(code) }
  catch { note('浏览器不让写剪贴板，请授权剪贴板权限后重试') }
}
// [改动] 三种格式一次导出：不依赖「⌘C 拷贝为」设置——直接从内核的导出命令截下带图形数据的 PNG / SVG 字节
// （原来用 call('copy') 取 PNG，而 copy 的 png 会随拷贝格式设置变成空，导致导出对话框里根本没有 PNG）
const grabExport = cmd => new Promise(resolve => {
  const orig = hooks.download
  let done = false
  const finish = b => { if (done) return; done = true; hooks.download = orig; clearTimeout(timer); resolve(b) }
  const timer = setTimeout(() => finish(null), 5000)
  hooks.download = (n, t, b) => finish(b)
  try { call('run', { v: cmd }) } catch (e) { finish(null) }
})
async function exportAny3() {
  if (!native || !native.exportAny) { run('cmd:exportPNG')(); return }
  const pngB = await grabExport('cmd:exportPNG')
  const svgB = await grabExport('cmd:exportSVG')
  const pdfB = await grabExport('cmd:exportPDF')
  const png = pngB && pngB.length ? b64(pngB) : ''
  const svgText = svgB && svgB.length ? new TextDecoder().decode(svgB) : ''
  const emf = (native.svgToEmf && svgText) ? await native.svgToEmf({ svg: svgText }).catch(() => '') : ''
  // [改动] WSD（EduEditor 文档里的可编辑图形）：由 TikZ 转
  let wsd = '', wsdSize = ''
  try {
    const tex = call('tikzTex') || ''
    if (tex && native.tikzToWsd) wsd = (await native.tikzToWsd({ tikz: tex }).catch(() => '')) || ''
    if (wsd && native.tikzBox) {
      const [x0, y0, x1, y1, u] = (await native.tikzBox({ tex })).split(',').map(Number)
      // TikzWsd.Convert 的包围盒每边再留 2 mm
      const mm = d => (Math.round(d * u + 1600) / 400).toFixed(2)
      if ([x0, y0, x1, y1, u].every(Number.isFinite)) wsdSize = ' · ' + mm(x1 - x0) + ' × ' + mm(y1 - y0) + ' mm'
    }
  } catch (e) {}
  const items = []
  if (png) items.push(['png', 'PNG 图片', png])
  if (svgText) items.push(['svg', 'SVG 矢量', b64(new TextEncoder().encode(svgText))])
  if (pdfB?.length) items.push(['pdf', 'PDF 矢量', b64(pdfB)])
  if (emf) items.push(['emf', 'EMF 矢量图', emf])
  if (wsd) items.push(['wsd', 'EduEditer 图形 (WSD)' + wsdSize, wsd])
  if (!items.length) { note('画板是空的，没有可导出的内容'); return }
  const ok = await native.exportAny({
    name: docName() + '.png',
    filter: items.map(i => i[1] + '|*.' + i[0]).join('|'),
    exts: items.map(i => i[0]),
    data: items.map(i => i[2])
  })
  if (ok) note('已导出')
}
// [改动] 转 WSD（EduEditor 文档里的可编辑图形）：GeoSketch 的 TikZ → 桌面端 TikzWsd.Convert 生成 .wsd
async function wsdFrom(tex) {
  if (!native || !native.tikzToWsd) { note('这个版本不支持 WSD（需要桌面端）'); return '' }
  const wsd = await native.tikzToWsd({ tikz: tex }).catch(() => '')
  if (!wsd) note('转换 WSD 失败：图里可能有转换器不支持的写法')
  return wsd || ''
}
const runPlugin = id => () => { call('runPlugin', { v: id }); ui.changed() }
const pluginItems = exportsOnly => call('pluginMenu').filter(c => !exportsOnly || c[2]).map(([id, t]) => ({ t, run: runPlugin(id) }))
const blackItem = () => [{ t: '黑白（打印用）', on: state.exportBlack, run: () => { call('exportBlack'); ui.changed() } }, { sep: 1 }]
const exportItems = () => state.is3D ? [...blackItem(), ...spaceExportItems()] : [...blackItem(), ...flatExportItems(), ...pluginItems(true)]
const spaceExportItems = () =>
  [{ t: '导出 PNG', run: () => { call('spaceExport', { v: 'png' }); ui.changed() } },
     { t: '导出 PDF', run: () => { call('spaceExport', { v: 'pdf' }); ui.changed() } },
     { t: '导出 SVG', run: () => { call('spaceExport', { v: 'svg' }); ui.changed() } },
     { t: '导出动画（MP4 / GIF）…', run: () => { call('spaceRecord'); ui.changed() } },
     { sep: 1 },
     { t: '放进新的二维画板', run: putOnBoard },
     { sep: 1 },
     { t: '拷贝整个场景', run: () => copy(false, false, null, true) },
     { t: '拷贝 TikZ 代码', run: copySpaceTikZ }]
const flatExportItems = () => (native && native.exportAny)
    ? [{ t: '导出…（PNG / SVG / PDF / EMF / WSD）', run: () => { exportAny3() } }, { t: '导出 TikZ…', k: '⇧⌘T', run: run('cmd:exportTikZ') }, { t: '导出动画（MP4 / GIF）…', run: run('cmd:exportVideo') }, { sep: 1 }, { t: '拷贝', k: '⌘C', run: () => copy(false) }, { t: '拷贝为 SVG', run: () => copy(false, true) }]
    : [{ t: '导出 PNG', run: run('cmd:exportPNG') }, { t: '导出 PDF', run: run('cmd:exportPDF') }, { t: '导出 SVG', run: run('cmd:exportSVG') }, { t: '导出 TikZ…', k: '⇧⌘T', run: run('cmd:exportTikZ') }, { t: '导出动画（MP4 / GIF）…', run: run('cmd:exportVideo') }, { sep: 1 }, { t: '拷贝', k: '⌘C', run: () => copy(false) }, { t: '拷贝为 SVG', run: () => copy(false, true) }]
const styleItems = () => [...call('styles').map(([id, name, note, on]) => ({ t: note ? `${name}：${note}` : name, on: on === '1', run: () => { call('style', { v: id }); ui.changed() } })), { sep: 1 },
  { t: '连单独改过的一起换', sub: call('styles').map(([id, name]) => ({ t: name, run: () => { call('style', { v: id, x: 1 }); ui.changed() } })) },
  { t: '把这块画板存成新样式', run: () => { call('saveStyle'); ui.changed() } }, { t: '编辑样式…', run: () => { call('editStyle'); ui.changed() } }]
$('b-style').onclick = e => { const r = e.currentTarget.getBoundingClientRect(); popupMenu(Math.max(8, r.right - 240), r.bottom + 4, styleItems()) }
$('b-export').onclick = e => { const r = e.currentTarget.getBoundingClientRect(); popupMenu(r.right - 170, r.bottom + 4, exportItems()) }

// 更多：运动、模板、说明、设置（设置里可以把前几个单独放到顶栏上）
const moreItems = () => [
  ...(state.is3D ? [{ t: '显示坐标轴', on: !!state.space?.showAxes, run: () => { call('spaceToggleAxes'); ui.changed() } }, { t: '显示底面网格', on: !!state.space?.showGrid, run: () => { call('spaceToggleGrid'); ui.changed() } }] : []),
  { t: '运动控制台', on: !!state.motion, run: () => { call('motionConsole'); ui.changed() } }, { t: '模板…', run: () => showTab('t') }, { sep: 1 },
  { t: '说明', run: () => showTab('h') }, ...(state.is3D ? [] : [{ t: '新手引导', run: () => startGuide(call('guide', { v: 'again' })) }]), { sep: 1 }, { t: '设置…', k: '⌘,', run: () => openPrefs(-1) }]
$('b-more').onclick = e => { const r = e.currentTarget.getBoundingClientRect(); popupMenu(Math.max(8, r.right - 170), r.bottom + 4, moreItems()) }

const menus = {
  文件: () => [{ t: '新建', k: native ? '⌘N' : '', run: newDoc }, { t: '新建三维画板', k: native ? '⇧⌘N' : '', run: newSpaceDoc }, { t: '打开…', k: '⌘O', run: openFile }, { t: '存储', k: '⌘S', run: () => save() }, ...(native ? [{ t: '另存为…', k: '⇧⌘S', run: () => save(true) }, ...(native.register ? [{ sep: 1 }, { t: '双击 .geosketch 文件时用 GeoSketch 打开', run: () => native.register().then(() => note('已设好，双击 .geosketch 文件会用 GeoSketch 打开')).catch(e => note('没有设成：' + e.message)) }] : [])] : []), ...(state.is3D ? [] : [{ sep: 1 }, { t: '插入图片或 Word 文档…', run: insertFile }]), { sep: 1 }, ...exportItems(), { sep: 1 }, { t: '设置…', k: '⌘,', run: () => openPrefs(-1) }],
  编辑: () => [{ t: '撤销', k: '⌘Z', off: !state.undo, run: () => call('undo') }, { t: '重做', k: '⇧⌘Z', off: !state.redo, run: () => call('redo') }, { sep: 1 }, { t: '剪切', k: '⌘X', off: !state.selected, run: () => copy(true) }, { t: '拷贝', k: '⌘C', off: !state.objects && !state.space?.showAxes, run: () => copy(false) }, { t: '粘贴', k: '⌘V', run: pasteMenu }, { t: '删除', k: '⌫', off: !state.selected, run: () => call('delete') }, { t: '全选', k: '⌘A', off: !state.objects, run: () => call('selectAll') }, ...(state.is3D ? [] : [{ sep: 1 }, { t: '选择', sub: commandMenu('selectParents selectChildren selectSameKind selectAllPoints invertSelection') }, { t: '隐藏和显示', sub: commandMenu('hideSelection hideAllPoints showAllHidden') }, { t: '标签', sub: commandMenu('toggleLabels showPointLabels hideAllLabels resetLabels') },
    { sep: 1 }, ...commandMenu('toggleLock markCenters divide fillHoles fillCommon'), { t: '清除所有手写批注', off: !state.hasInk, run: run('cmd:clearInk') }, { sep: 1 }, { t: '设置快捷键…', run: () => openPrefs(6) }])],
  显示: () => state.is3D
    ? [{ t: '放大', run: () => { call('zoomStep', { f: true }); ui.changed() } },
       { t: '缩小', run: () => { call('zoomStep', { f: false }); ui.changed() } },
       { t: '视角', sub: [...$('space-presets').children].map(b => ({ t: b.textContent, run: () => b.click() })) },
       ...commandMenu('standardView' + (native ? ' assistant' : '')), { sep: 1 },
       { t: '显示坐标轴', on: !!state.space?.showAxes, run: () => { call('spaceToggleAxes'); ui.changed() } },
       { t: '显示网格', on: !!state.space?.showGrid, run: () => { call('spaceToggleGrid'); ui.changed() } }, { sep: 1 },
       { t: '运动控制台', on: !!state.motion, run: () => { call('motionConsole'); ui.changed() } },
       { t: '显示 / 隐藏右侧栏', run: toggleSide }, ...commandMenu('canvasOnly').map(bareItem), manageItem(), { t: '编辑三维工具栏…', run: editSpaceBar }]
    : [{ t: '显示哪些图形', off: !state.objects, sub: call('layers').map(([id, t, on]) => ({ t, on: !!on, run: () => { call('toggleLayer', { k: id }); ui.changed() } })) }, { sep: 1 }, ...commandMenu('zoomIn zoomOut standardView zoomFit toggleShowHidden toggleShowInk - ' + (native ? 'assistant ' : '') + 'toggleInspector canvasOnly motionConsole').flatMap(m => m.id === 'canvasOnly' ? [manageItem(), bareItem(m)] : m.id === 'toggleShowHidden' ? { ...m, t: state.showHidden ? '不显示隐藏对象' : '显示隐藏对象' } : m.id === 'toggleShowInk' ? { ...m, t: '显示手写批注', on: state.showInk } : m)],
  构造: () => toolItems('构造'),
  变换: () => toolItems('变换'),
  插件: () => { const list = pluginItems(false); return [...list, ...(list.length ? [{ sep: 1 }] : []), { t: '新建命令…', run: () => { call('newPlugin'); ui.changed() } }, { t: '管理插件…', run: () => pickTool('custom') }] },
  帮助: () => state.is3D ? [{ t: '三维画板说明', run: () => showTab('h') }] : [{ t: '新手引导', run: () => startGuide(call('guide', { v: 'again' })) }, { t: '入门', run: showIntro }, ...commandMenu('help'), ...(native?.version ? [{ t: '检查更新…', run: () => checkUpdate(true) }] : [])],
}
const manageItem = () => ({ t: '管理工具栏…', off: !!state.manage, run: () => manage('begin') })
const bareItem = m => ({ ...m, on: state.panels.bare })
function commandMenu(ids) { const all = Object.fromEntries(call('commands').map(c => [c[0].slice(4), c])); return ids.split(' ').map(id => id === '-' ? { sep: 1 } : { id, t: all[id][1], k: all[id][2], run: run(all[id][0]) }) }
// “构造”“变换”：图标、名字、快捷键，选了就换成那个工具
const toolItems = title => [{ t: '展开成浮窗', on: state.panels.open.includes(title), run: () => { call('panels', { v: 'toggle', k: title }); ui.changed() } }, ...call('toolMenus').find(m => m.title === title).groups.flatMap(g => [{ sep: 1 }, ...g.map(([t, name, k]) => ({ i: svg(t), t: name, k, id: t, run: () => { call('use', { v: t }); ui.changed(); ui.focusCanvas() } }))])]
// 菜单栏：开着一个时移到旁边的名字上直接换过去；再点一次收起
let barMenu = null
for (const n in menus) {
  const b = el('button', '', n); b.dataset.m = n; b.setAttribute('aria-haspopup', 'menu')
  const open = () => { const r = b.getBoundingClientRect(); barMenu = popupMenu(r.left, r.bottom + 4, menus[n](), 0, b); barMenu.dataset.bar = n }
  b.onclick = e => { if (e.detail && ui.pressClosed?.dataset.bar === n) return; open() }
  b.onpointerenter = e => { if (e.pointerType === 'mouse' && barMenu?.isConnected && barMenu.dataset.bar !== n) open() }
  $('menus').append(b)
}

// ---------- 鼠标 ----------
let panning = false, space = false, rightPress = null, clicks = 0, lastDown = null, buttons = -1
const mods = e => (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0)
const pos = e => { const r = cv.getBoundingClientRect(); return [e.clientX - r.left, H - (e.clientY - r.top)] }
const touches = new Map(); let pinch = null
// 检测到手写笔（Apple Pencil）后，手写工具下手指只用于平移缩放，写字时忽略手掌误触
let seenPen = false, activePen = null
cv.addEventListener('pointerdown', e => {
  // 输入面板开着时，这一下用来挑角标记/滑块（面板不挡画布）
  if (!$('modal').hidden) {
    const [px, py] = pos(e)
    e.preventDefault()
    call('sheetPick', { x: px, y: py })
    ui.changed()
    return
  }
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
  if (isMac && e.ctrlKey && e.button === 0 && state.tool === 'select') { const m = call('menu', { x, y }); if (m.length) showMenu(e.clientX, e.clientY, m); dirty |= 3; return }
  const same = lastDown && e.timeStamp - lastDown.t < 400 && Math.hypot(x - lastDown.x, y - lastDown.y) < 6
  clicks = same ? clicks + 1 : 1; lastDown = { t: e.timeStamp, x, y }
  const touchPan = !state.is3D && e.pointerType === 'touch' && state.tool === 'ink' && seenPen
  buttons = e.button; panning = space || e.button !== 0 || touchPan
  rightPress = e.button === 2 ? [x, y] : null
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
  // 输入面板开着时，抬手也不能当一次作图点击（否则工具会多建点、还会把刚点的两个点连起来）
  if (!$('modal').hidden) { e.preventDefault(); buttons = -1; return }
  const [x, y] = pos(e)
  if (e.pointerType === 'touch') { touches.delete(e.pointerId); if (activePen !== null) return; if (buttons === -2) { if (!touches.size) { buttons = -1; pinch = null } return } }
  if (activePen !== null) { if (e.pointerId !== activePen) return; activePen = null }
  if (buttons < 0) return
  X.mouse(2, x, y, mods(e), 1, 0)
  const click = buttons === 2 && rightPress; buttons = -1; panning = false; rightPress = null
  if (click) { const m = call('right', { x, y }); if (m.length) showMenu(e.clientX, e.clientY, m) }
  if (e.pointerType === 'touch') X.mouse(4, 0, 0, 0, 1, 0)
  // 点选结束立即换掉上一对象的属性回调，避免快速打开的取色器仍指向上一个对象。
  dirty |= 1
  refresh()
}
cv.addEventListener('pointerup', up); cv.addEventListener('pointercancel', up)
cv.addEventListener('pointerleave', () => { if (buttons < 0) { X.mouse(4, 0, 0, 0, 1, 0); dirty |= 3 } })
cv.addEventListener('contextmenu', e => e.preventDefault())
function showMenu(x, y, m) { const conv = (l, p) => l.map((i, k) => ({ t: i.t, off: i.off, sep: i.sep, on: i.on, c: i.c, sub: i.sub ? conv(i.sub, [...p, k]) : null, run: () => i.clipboard ? copy(i.clipboard === 'cut') : call('pick', { p: [...p, k] }) })); popupMenu(x, y, conv(m, [])) }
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
// 鼠标滚轮还是触控板。滚轮一格的 wheelDelta 总是 120 的倍数；deltaY 会随 Windows 的显示缩放变（150% 时是 66.67），不能只看它
function isWheel(e) {
  if (e.deltaMode !== 0) return true
  const d = Math.abs(e.deltaY), n = Math.abs(e.wheelDeltaY || 0)
  if (e.deltaX !== 0 || !d) return false
  if (d >= 80 && Number.isInteger(e.deltaY)) return true
  if (e.ctrlKey && d < 40) return false   // 触控板捏合
  // 触控板的 wheelDelta 正好是 deltaY 的 3 倍；显示缩放 250% 时滚轮也是 3 倍，再用一格 100 像素来认
  const r = d * devicePixelRatio / 100
  return n >= 120 && n % 120 === 0 && (Math.abs(n - 3 * d) > 1 || Math.abs(r - Math.round(r)) < 0.01)
}
cv.addEventListener('wheel', e => {
  e.preventDefault(); const [x, y] = pos(e)
  const wheel = isWheel(e)
  // Ctrl / ⌘，或者和 Photoshop 一样按住 Alt（⌥）：缩放；触控板捏合在浏览器里也是 Ctrl + 滚动
  if (wheel) {   // [改动] 滚轮一格 = 一档（和放大、缩小按钮同一套档位），锚在光标上
    const _now = performance.now()
    if (_now - (globalThis.__zoomAt || 0) > 90) {
      globalThis.__zoomAt = _now
      call('zoomStep', { f: e.deltaY < 0, x, y })
    }
  }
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
  // 颜色框随输入实时应用。先保留焦点，让浏览器处理文本编辑和剪贴板快捷键。
  if (e.target.closest?.('.menu.colors input')) {
    if (e.key === 'Escape' || e.key === 'Enter') { e.preventDefault(); closeMenus(); ui.focusCanvas() }
    return
  }
  modsChanged(e)
  if (!['Shift', 'Control', 'Alt', 'Meta'].includes(e.key)) { const had = document.querySelector('.menu'); closeMenus(); if (had && e.key === 'Escape') return e.preventDefault() }
  if (recording) {
    e.preventDefault(); const c = combo(e)
    if (['Shift', 'Control', 'Alt', 'Meta'].includes(e.key)) return
    if (e.key === 'Escape') return stopRecording()
    return ui.assign(recording.k, c)
  }
  if (state.picture && $('modal').hidden) {
    if (e.key === 'Escape') { e.preventDefault(); pictureAction('cancel') }
    else if (!typing() && (e.metaKey || e.ctrlKey) && ['z', 'y'].includes(e.key.toLowerCase())) {
      e.preventDefault(); pictureAction(e.shiftKey || e.key.toLowerCase() === 'y' ? 'redo' : 'undo')
    }
    return
  }
  const c = combo(e), t = typing(), modal = !$('modal').hidden || !$('prefs').hidden
  if (modal) {
    // 首次打开换字时，等公式框接管焦点，避免把还没输入进去的内容当成“留空擦除”。
    if (e.key === 'Enter' && !$('modal').hidden && $('sheet-rows').querySelector('math-field[data-focus]')) { e.preventDefault(); return }
    if (e.key === 'Escape') { e.preventDefault(); if (!$('modal').hidden) $('sheet-cancel').click(); else $('prefs-close').click() }
    // 设置页：⌘S / Ctrl+S 保存
    if (!$('prefs').hidden && $('modal').hidden && (e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') { e.preventDefault(); $('prefs-ok').click(); return }
    else if (e.key === 'Enter' && !$('modal').hidden && e.target.tagName !== 'TEXTAREA' && e.target.tagName !== 'BUTTON' && !$('sheet-ok').disabled) { e.preventDefault(); $('sheet-ok').click() }
    return
  }
  if (t) {
    if (e.key === 'Escape') { e.target.blur(); ui.focusCanvas(); ui.changed(); e.preventDefault() }
    return
  }
  const fixed = { 'cmd+z': () => call('undo'), 'shift+cmd+z': () => call('redo'), 'cmd+y': () => call('redo'), 'cmd+a': () => call('selectAll'), 'cmd+s': () => save(), 'cmd+o': openFile, ...(native ? { 'cmd+n': newDoc, 'shift+cmd+n': newSpaceDoc, 'shift+cmd+s': () => save(true), 'cmd+w': () => native.close() } : {}), 'cmd+,': () => openPrefs(-1),
    return: () => call('return'),
    delete: () => call('delete'), forwardDelete: () => call('delete'), escape: () => { closeMenus(); state.manage ? manage('end') : call('escape') } }[c]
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
ui.afterAct = () => { copyFigure(); copyTaken() }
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
    // [改动] 拷贝为 SDE Graphics（EduEditor 的图形剪贴板格式）：TikZ → WSD → SDE Graphics；失败退回图片
    if (r.sde) {
      const wsd = await wsdFrom(r.sde)
      const ok = wsd ? await native.writeSde({ wsd, objects: r.objects }).catch(() => false) : false
      if (ok) return void (copied = '')
      note('没能生成 SDE Graphics，这次按图片拷贝了')
    }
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
  // [改动] SVG 文件：里面带着和剪贴板一样的图形数据（<geosketch> 里是 base64 的 JSON），解析出来直接还原成可编辑对象
  const head = new TextDecoder().decode(b.subarray(0, Math.min(b.length, 512)))
  if (/<svg[\s>]/i.test(head)) {
    const svg = new TextDecoder().decode(b)
    const m = /<geosketch[^>]*>([\s\S]*?)<\/geosketch>/.exec(svg)
    if (m) {
      try {
        const bin = atob(m[1].trim())
        const arr = new Uint8Array(bin.length)
        for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i)
        const text = new TextDecoder().decode(arr)
        if (call('objects', { v: text, x, y })) return true
      } catch (e) {}
    }
    return false
  }
  // [改动] EMF 文件：导出时在 EMR_COMMENT 里塞了 "GeoSketchEMF1:<base64>"，解析出来还原对象
  if (b.length > 48 && b[0] === 1 && b[40] === 0x20 && b[41] === 0x45 && b[42] === 0x4D && b[43] === 0x46) {
    const ascii = new TextDecoder('latin1').decode(b)
    const magic = 'GeoSketchEMF1:'
    const k = ascii.indexOf(magic)
    if (k >= 0) {
      let end = k + magic.length
      while (end < ascii.length && /[A-Za-z0-9+/=]/.test(ascii[end])) end++
      try {
        const bin = atob(ascii.slice(k + magic.length, end))
        const arr = new Uint8Array(bin.length)
        for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i)
        const text = new TextDecoder().decode(arr)
        if (call('objects', { v: text, x, y })) return true
      } catch (e) {}
    }
    return false
  }
  const t = await find(new Blob([b]))
  return t ? call('objects', { v: t, x, y }) : call('restore', { v: b64(b), x, y })
}
async function insertImage(f, x, y) {
  const b = new Uint8Array(await f.arrayBuffer())
  if (await restore(b, x, y)) return
  // [改动] SVG：只有带 GeoSketch 数据的才能插（还原成对象）；没有数据的 SVG 网页版当不了图片
  const head = new TextDecoder().decode(b.subarray(0, Math.min(b.length, 512)))
  if (/<svg[\s>]/i.test(head) || /\.svg$/i.test(f.name || '')) { note('这个 SVG 里没有 GeoSketch 的图形数据，插不进来（请用 GeoSketch 导出的 SVG）'); return }
  // [改动] EMF：同样只认带 GeoSketch 数据的
  if (b.length > 48 && b[0] === 1 && b[40] === 0x20 && b[41] === 0x45 && b[42] === 0x4D && b[43] === 0x46) { note('这个 EMF 里没有 GeoSketch 的图形数据，插不进来（请用 GeoSketch 导出的 EMF）'); return }
  const png = await plainImage(b)
  if (!png || !call('import', { v: b64(png), x, y })) { note('打不开这张图片，插不进来。请换成 PNG 或 JPG 再试'); return false }
  note('已插入图片：拖动四角缩放。图里没有 GeoSketch 的图形数据，不能当图形编辑')
  return true
}
/** 内核只认 PNG 和 JPEG：别的格式（WebP、BMP、GIF……）转成 PNG；手机拍的大图缩小，不然存盘和自动备份会很慢。打不开返回 null */
async function plainImage(b) {
  const jpg = b[0] === 0xFF && b[1] === 0xD8, png = b[0] === 0x89 && b[1] === 0x50
  const big = b.length > 3e6
  if ((jpg || png) && !big) return b
  let m; try { m = await createImageBitmap(new Blob([b])) } catch { return jpg || png ? b : null }
  const k = Math.min(1, 2400 / Math.max(m.width, m.height)), c = document.createElement('canvas')
  c.width = Math.max(1, Math.round(m.width * k)); c.height = Math.max(1, Math.round(m.height * k))
  const g = c.getContext('2d'); if (jpg) { g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height) }
  g.imageSmoothingQuality = 'high'; g.drawImage(m, 0, 0, c.width, c.height); m.close()
  const out = await new Promise(f => c.toBlob(f, jpg ? 'image/jpeg' : 'image/png', 0.92))
  return out ? new Uint8Array(await out.arrayBuffer()) : null
}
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
  const c = await native.read({ unit: call('eeImportUnit') })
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
  if (native) { try { txt = (await native.read({ unit: call('eeImportUnit') })).objects || txt } catch {} }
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
const inCanvas = () => !state.picture && !typing() && $('modal').hidden && $('prefs').hidden && !String(getSelection())
document.addEventListener('copy', e => { if (inCanvas()) { e.preventDefault(); copy(false, false, e.clipboardData) } })
document.addEventListener('cut', e => { if (inCanvas()) { e.preventDefault(); copy(true, false, e.clipboardData) } })
document.addEventListener('paste', e => {
  if (!inCanvas()) return; e.preventDefault()
  if (state.is3D) return void pasteSpace(e.clipboardData.getData('text/plain'), [...e.clipboardData.files].filter(f => f.type.startsWith('image/')))
  pasteAny(e.clipboardData.getData('text/rtf'), [...e.clipboardData.files].filter(f => f.type.startsWith('image/') || native && /\.docx$/i.test(f.name)))
})

// ---------- 文件 ----------
let handle = null, savedJSON = ''
// 新画板的名字。Windows 版由窗口分配没在用的“图纸 N”；浏览器里一次只有一张
const firstName = native?.name || '图纸 1'
const docName = () => ($('doc-name').value.trim() || firstName).replace(/[\\/:*?"<>|]/g, '-')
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
const hasContent = () => !!state.problem || (state.is3D ? (state.objects > 0 || (state.space?.scenes.length ?? 0) > 1) : state.objects > 0)
const changed = () => hasContent() && content(call('save')) !== content(savedJSON)
const fresh = () => !hasContent() && !path && !savedJSON
let path = ''   // 桌面端：对应的文件
function setFile(p, name) { path = p; $('doc-name').value = name.replace(/\.(geosketch|json)$/i, ''); $('doc-name').readOnly = !!p }
function newDoc() {
  if (native) return void native.newWindow({})
  if (changed() && !confirm('现在的画板还没有存成文件，新建会清空它。继续吗？')) return
  if (state.banner) call('bannerEnd'); call('new'); handle = null; savedJSON = ''; $('doc-name').value = firstName; ui.changed()
}
function newSpaceDoc() {
  if (native) return void native.newWindow({ path: '', name: '', text: call('newSpaceJSON') })
  if (changed() && !confirm('现在的画板还没有存成文件，新建会清空它。继续吗？')) return
  if (state.banner) call('bannerEnd'); call('newSpace'); handle = null; savedJSON = ''; $('doc-name').value = firstName; ui.changed()
}
/** 三维场景放进一张新的二维画板。浏览器不让开新标签页时，换掉现在这张 */
function putOnBoard() {
  const text = call('flatJSON'); ui.changed()
  if (!text) return
  if (openBeside(text)) return
  if (changed() && !confirm('浏览器里一次只能开一张画板，三维画板还没有存成文件，继续会清空它。\n想留着的话，先点“取消”再存储。')) return
  if (openText(text, firstName)) savedJSON = ''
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
setupPlugins(() => ui.changed())
setupProblem({
  native, note, state: () => state, open: openBeside,
  pickWord: () => pick('.docx', f => importFile(f)),
  named: t => { if (!path && /^(未命名|图纸 \d+)$/.test($('doc-name').value)) $('doc-name').value = t },
  plainImage: async b => { const p = await plainImage(bytes(b)); return p && b64(p) },
})
const insertFile = () => pick('image/*,.docx,.svg,.emf,.wsd', f => importFile(f))   // [改动] 也收 .svg / .emf / .wsd（带 GeoSketch 数据 / EduEditor 文档的能还原成对象）
async function importFile(f, x, y) {
  const n = f.name.toLowerCase()
  if (/\.(geosketch|json|ggb)$/.test(n)) return openDoc(f)
  if (n.endsWith('.wsd')) {
    // [改动 2026-12-21] 插入 .wsd（EduEditor 文档）→ 还原成可编辑的 GeoSketch 对象（和 SDE 回读同一套解析）
    if (!native) { note('浏览器版不能插入 .wsd；桌面版可以把 .wsd 还原成可编辑对象'); ui.changed(); return }
    const objs = await native.wsdToObjects({ unit: call('eeImportUnit'), wsd: b64(new Uint8Array(await f.arrayBuffer())) })
    if (objs) { call('objects', { v: objs, x, y }); note('已把 .wsd 里的图形还原成可编辑对象') }
    else note('这个 .wsd 里没有可识别的图形')
  } else if (n.endsWith('.docx')) {
    const data = b64(new Uint8Array(await f.arrayBuffer()))
    // 有题目的：选要哪些，每道题一张画板。只有图的（或点了“只要图”）把图放进来
    if (state.problemOn && !state.is3D && await importWord(data, f.name, list => { putPictures(list, x, y).then(ui.changed) })) return
    const list = call('docx', { v: data })
    if (list) await putPictures(list, x, y); else note('这不是有效的 .docx 文件（老的 .doc 请先在 Word 里另存为 .docx）')
  } else await insertImage(f, x, y)
  ui.changed()
}
/** Word 文档里的图：GeoSketch 画的还原成图形，普通图片照样放，从左到右排开 */
async function putPictures(list, x, y) {
  const good = [], blank = !state.objects
  for (const b of list) { const p = await plainImage(bytes(b)); if (p) good.push(b64(p)) }
  const lost = list.length - good.length
  const ok = good.length && call('objects', { v: call('problemBoard', { v: JSON.stringify({ text: '', pictures: good }) }), x, y })
  if (ok && blank) call('run', { v: 'cmd:standardView' })
  note(ok ? `已从文档放进 ${good.length} 张图。文字暂时不能导入` + (lost ? `；还有 ${lost} 张是 WMF、EMF 格式，放不进来` : '') : lost ? '文档里的图是 WMF、EMF 格式，放不进来，可以截图后粘贴' : '文档里没有图。文字暂时不能导入')
}
addEventListener('dragover', e => e.preventDefault()); addEventListener('drop', e => { e.preventDefault(); const f = e.dataTransfer.files[0]; if (!f) return; if (/\.(geosketch|json|ggb)$/i.test(f.name) && changed() && !confirm('打开这个文件会清空现在的画板。继续吗？')) return; const [x, y] = pos(e); importFile(f, x, y) })
// 自动备份。桌面端每个窗口一份，正常关闭就删掉，没正常关闭的下次打开时恢复
const slot = native ? '.' + native.slot : /^#\d+$/.test(location.hash) ? '.' + location.hash.slice(1) : ''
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
if (native?.initial && kept) { const other = '.' + (100 + Date.now() % 1e9); localStorage.setItem('geosketch-autosave' + other, kept); localStorage.setItem('geosketch-name' + other, localStorage.getItem('geosketch-name' + slot) || '') }
if (native?.initial) { if (openText(native.initial.text, native.initial.name, native.initial.path) && !native.initial.path && hasContent()) savedJSON = '' }   // 没有文件却有内容（从三维画板放过来的）：关窗口时要问
else {
  const old = kept && localStorage.getItem('geosketch-name' + slot)
  $('doc-name').value = old && old !== '未命名' ? old : firstName
  if (kept) { call('load', { v: kept }); native?.title({ name: $('doc-name').value, changed: changed() }) }
}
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
// Windows 版没有顶栏上的名字框，名字在标签上，双击改；存成文件以后跟着文件名
setupTabs({ name: () => $('doc-name').value, canRename: () => !path, focus: () => ui.focusCanvas(), rename: v => { $('doc-name').value = v; keep('geosketch-name', v); native.title({ name: v, changed: changed() }) } })
setTimeout(askScenes, 300)
document.fonts?.ready.then(() => { call('refont'); ui.changed() })
state = call('state', { p: [0, 0] }); if (!state.showInspector) $('side').hidden = true
// 新用户、刚升级上来的：走一遍新引导，看过就不再来；老用户先问要不要换成新的工作区
const guideSteps = state.is3D ? [] : call('guide')
if (!localStorage.getItem('geosketch-intro-shown')) { localStorage.setItem('geosketch-intro-shown', '1'); call('keepSettings') }
if (guideSteps.length) requestAnimationFrame(() => requestAnimationFrame(() => startGuide(guideSteps)))
requestAnimationFrame(loop); ui.focusCanvas()


// [改动] 输入面板标题可拖动
{
  const modal = document.getElementById('modal')
  const sheet = modal && modal.firstElementChild
  const h2 = sheet && sheet.querySelector('h2')
  if (h2) {
    let dx = 0, dy = 0, sx = 0, sy = 0, dragging = false
    h2.style.cursor = 'move'; h2.style.userSelect = 'none'; h2.style.touchAction = 'none'
    h2.addEventListener('pointerdown', e => {
      dragging = true; sx = e.clientX - dx; sy = e.clientY - dy
      try { h2.setPointerCapture(e.pointerId) } catch (err) {}
      e.preventDefault()
    })
    h2.addEventListener('pointermove', e => {
      if (!dragging) return
      dx = e.clientX - sx; dy = e.clientY - sy
      sheet.style.transform = 'translate(' + dx + 'px,' + dy + 'px)'
    })
    const stop = e => { dragging = false; try { h2.releasePointerCapture(e.pointerId) } catch (err) {} }
    h2.addEventListener('pointerup', stop); h2.addEventListener('pointercancel', stop)
    new MutationObserver(() => { if (modal.hidden) { dx = 0; dy = 0; sheet.style.transform = '' } })
      .observe(modal, { attributes: true, attributeFilter: ['hidden'] })
    sheet.dataset.sheetDragReady = '1'
  }
}
