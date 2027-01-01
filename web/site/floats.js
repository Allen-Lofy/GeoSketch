// 画布上的“构造”“变换”浮窗，和两边能拖宽的竖条。规矩都在 BoardPanels.swift，这里只画；Mac 版是 FloatTools.swift
import { call } from './host.js'
import { ui, el, keys } from './ui.js'

const wrap = document.getElementById('wrap'), $ = id => document.getElementById(id)
let sig = '', drag = null
/** 画布看得见的一段 [左, 右]：窗口窄时输入区、右侧栏盖在画布上，浮窗要让开 */
const view = () => {
  const w = wrap.getBoundingClientRect(), over = d => !d.hidden && getComputedStyle(d).position === 'absolute', side = $('side'), input = $('input')
  const a = over(input) ? Math.max(0, input.getBoundingClientRect().right - w.left) : 0, b = over(side) ? Math.min(w.width, side.getBoundingClientRect().left - w.left) : w.width
  return b - a < 200 ? [0, w.width] : [a, b]   // 两边都开着，没地方了
}
const size = d => { const [a, b] = view(); return [b - a, wrap.clientHeight, d.offsetWidth, d.offsetHeight] }
const place = d => { const [x, y] = call('floatAt', { k: d.dataset.m, p: size(d) }); d.style.left = view()[0] + x + 'px'; d.style.top = y + 'px' }

/** icon：工具的图标 */
export function drawFloats(state, icon) {
  const open = state.is3D ? [] : state.panels.open, [left, right] = open.length ? view() : [0, 0], now = JSON.stringify([open, state.panels.spots, left, right, wrap.clientHeight, state.shortcutRevision])
  if (now !== sig && !drag) {
    sig = now
    for (const d of wrap.querySelectorAll('.float')) d.remove()
    for (const m of open.length ? call('floats', { p: [right - left, 0] }) : []) {
      const d = el('div', 'float'), g = el('div', 'grip', m.title), rows = el('div', 'rows'), x = el('button', 'x', '✕')
      d.dataset.m = m.title; d.setAttribute('role', 'toolbar'); d.setAttribute('aria-label', `“${m.title}”浮窗`); g.title = '按住拖动，放到画布上哪儿都行'
      for (const r of m.rows) {
        const line = el('div', 'line')
        r.forEach((group, i) => {
          if (i) line.append(el('i'))
          for (const [t, name, tip] of group) { const b = el('button'); b.innerHTML = icon(t); b.append(el('span', '', name)); b.dataset.t = t; b.title = keys(tip); b.setAttribute('aria-label', keys(tip)); b.onclick = () => { call('use', { v: t }); ui.changed(); ui.focusCanvas() }; line.append(b) }
        })
        rows.append(line)
      }
      x.title = '收起'; x.setAttribute('aria-label', `收起“${m.title}”浮窗`); x.onclick = () => { call('panels', { v: 'toggle', k: m.title }); ui.changed(); ui.focusCanvas() }
      g.onpointerdown = e => {
        if (e.button) return
        e.preventDefault(); g.setPointerCapture(e.pointerId); d.classList.add('held'); drag = { x: e.clientX - d.offsetLeft, y: e.clientY - d.offsetTop }
      }
      g.onpointermove = e => {
        if (!drag) return
        const [a, b] = view()
        d.style.left = Math.max(a + 4, Math.min(e.clientX - drag.x, b - d.offsetWidth - 4)) + 'px'; d.style.top = Math.max(4, Math.min(e.clientY - drag.y, wrap.clientHeight - d.offsetHeight - 4)) + 'px'
      }
      g.onpointerup = g.onpointercancel = () => { if (!drag) return; drag = null; d.classList.remove('held'); call('panels', { v: 'put', k: m.title, x: d.offsetLeft - view()[0], y: d.offsetTop, p: size(d) }); ui.changed() }
      d.append(g, rows, x); wrap.append(d); place(d)
    }
  }
  for (const b of wrap.querySelectorAll('.float button[data-t]')) { const on = b.dataset.t === state.tool; b.classList.toggle('on', on); b.setAttribute('aria-pressed', on) }
}

/** 一条竖边：拖动改宽度，双击恢复。to：按指针的位置算出宽度；put：松手时存 */
function grip(id, title, dir, width, put, ideal) {
  const g = el('div', 'wgrip'); g.id = id; g.title = '拖动改宽度，双击恢复'; g.setAttribute('role', 'separator'); g.setAttribute('aria-label', title); g.setAttribute('aria-orientation', 'vertical')
  let from = null
  g.onpointerdown = e => { if (e.button) return; e.preventDefault(); g.setPointerCapture(e.pointerId); from = { x: e.clientX, w: width() }; g.classList.add('held') }
  g.onpointermove = e => { if (from) { put(from.w + (e.clientX - from.x) * dir); ui.changed() } }
  g.onpointerup = g.onpointercancel = () => { from = null; g.classList.remove('held') }
  g.ondblclick = () => { put(ideal); ui.changed() }
  return g
}
const min = 400   // 画布至少留这么宽（BoardPanels.canvasMin）
const inputGrip = grip('input-grip', '改输入区的宽度', 1, () => $('input').offsetWidth, w => call('panels', { v: 'input', x: Math.min(w, Math.max(240, $('input').offsetWidth + $('stage').offsetWidth - min)) }), 288)
const sideGrip = grip('side-grip', '改右侧栏的宽度', -1, () => $('side').offsetWidth, w => call('panels', { v: 'side', x: Math.min(w, Math.max(250, $('side').offsetWidth + $('stage').offsetWidth - min)) }), 290)
$('input').after(inputGrip); $('side').before(sideGrip)

let wasOpen = null, tucked = false, wasBare = false
/** 每次刷新：两边的宽度、只看画布、输入区打开时给画布让地方 */
export function fitPanels(state) {
  const p = state.panels, root = $('app'), open = !$('input').hidden, side = $('side')
  if (root.classList.toggle('bare', p.bare) !== wasBare) {
    wasBare = p.bare; document.querySelector('.barehint')?.remove()
    if (p.bare) {
      const k = call('commands').find(c => c[0] === 'cmd:canvasOnly')[2], h = el('div', 'barehint', keys(`只看画布。按 Esc${k ? ` 或 ${k}` : ''} 回来`))
      wrap.append(h); setTimeout(() => h.remove(), 3000)
    }
  }
  root.style.setProperty('--side-w', p.side + 'px')
  const roomy = $('stage').parentElement.clientWidth - $('tools').offsetWidth - (side.hidden ? 0 : side.offsetWidth)
  root.style.setProperty('--input-w', Math.min(p.input, Math.max(240, roomy - min)) + 'px')
  inputGrip.hidden = !open; sideGrip.hidden = side.hidden
  if (wasOpen !== null && open !== wasOpen) {
    if (open && !side.hidden && roomy - p.input < 560 && innerWidth > 820) { side.hidden = true; tucked = true; ui.changed() }
    else if (!open && tucked) { side.hidden = false; tucked = false; ui.changed() }
  }
  if (!side.hidden) tucked = false
  wasOpen = open
}
