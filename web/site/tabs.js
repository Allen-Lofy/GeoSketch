// Windows 桌面端：第一行是菜单和按钮，第二行是画板标签，都画在网页里；窗口按钮、边框归系统（windows/MainWindow.cs）。
// 每张画板是一个网页，各画各的标签栏，名单由窗口统一发过来；浏览器里没有这些
import { el, keys, popupMenu } from './ui.js'

const native = window.geoNative
export const desk = !!native?.tab
const say = (op, more = {}) => native.tab({ op, ...more }).catch(() => { })
const bar = el('div'), row = el('div', 'tabs-row'), plus = el('button', 'tabs-btn', '＋'), all = el('button', 'tabs-btn', '⌄')
let boards = [], now = -1, app = null, renaming = false, drag = null
/** app：画板准备好以后才有。{ name(), canRename(), rename(v), focus() } */
export function setupTabs(a) { if (!desk) return; app = a; draw() }

/** 画面变暗时（新手引导）窗口按钮跟着暗，不然右上角留一块亮的 */
export const dim = v => { if (desk) native.window({ op: 'dim', v }) }

const mine = b => b.id === native.slot
function draw() {
  if (renaming || drag?.moved) return
  const x = row.scrollLeft
  row.replaceChildren(...boards.map(b => {
    const t = el('div', mine(b) ? 'tab on' : 'tab'), name = el('span', '', (b.changed ? '● ' : '') + b.title), close = el('button', 'x', '✕')
    t.dataset.id = b.id; t.setAttribute('role', 'tab'); t.setAttribute('aria-selected', mine(b)); t.title = b.title + (mine(b) && app?.canRename() ? '\n双击改名' : '')
    close.setAttribute('aria-label', '关闭 ' + b.title); close.tabIndex = -1; close.onclick = e => { e.stopPropagation(); say('close', { id: b.id }) }
    t.append(name, close); return t
  }))
  all.hidden = boards.length < 6
  row.scrollLeft = x
}
const reveal = () => row.querySelector('.on')?.scrollIntoView({ block: 'nearest', inline: 'nearest' })
const pick = id => { if (id === native.slot) app?.focus(); else say('pick', { id, x: row.scrollLeft }) }

function rename(t) {
  if (!app?.canRename() || renaming) return
  const i = el('input'); i.type = 'text'; i.value = app.name(); i.setAttribute('aria-label', '画板名字'); i.spellcheck = false
  renaming = true; t.replaceChildren(i); i.focus(); i.select()
  const done = ok => { if (!renaming) return; renaming = false; const v = i.value.trim(); if (ok && v) { app.rename(v); const b = boards.find(mine); if (b) b.title = v } draw(); app.focus() }
  i.onblur = () => done(true)
  i.onkeydown = e => { e.stopPropagation(); if (e.isComposing) return; if (e.key === 'Enter') done(true); else if (e.key === 'Escape') done(false) }
}

// 标签：单击切换，双击自己改名，中键关闭，右键菜单，拖动换位置（松手才定）
row.onpointerdown = e => { const t = e.target.closest('.tab'); if (e.button === 0 && t && !e.target.closest('.x, input')) { drag = { t, x: e.clientX, moved: false } } }
addEventListener('pointermove', e => {
  if (!drag) return
  if (!(e.buttons & 1)) { drag = null; return draw() }
  if (!drag.moved && Math.abs(e.clientX - drag.x) < 7) return
  if (!drag.moved) { drag.moved = true; drag.t.classList.add('drag') }
  const r = row.getBoundingClientRect(); if (e.clientX < r.left + 20) row.scrollLeft -= 12; else if (e.clientX > r.right - 20) row.scrollLeft += 12
  const others = [...row.children].filter(t => t !== drag.t), after = others.find(t => { const q = t.getBoundingClientRect(); return e.clientX < q.left + q.width / 2 }) ?? null
  if (drag.t.nextSibling !== after) row.insertBefore(drag.t, after)
})
addEventListener('pointerup', () => {
  const d = drag; if (!d) return
  drag = null; const id = +d.t.dataset.id
  if (!d.moved) return
  swallow = true; setTimeout(() => { swallow = false })
  const to = [...row.children].indexOf(d.t), b = boards.find(b => b.id === id); boards = boards.filter(x => x !== b); boards.splice(to, 0, b)
  draw(); say('move', { id, to }); pick(id)
})
addEventListener('pointercancel', () => { if (drag) { drag = null; draw() } })
let swallow = false
row.onclick = e => { const t = e.target.closest('.tab'); if (t && !swallow && !e.target.closest('input')) pick(+t.dataset.id) }
row.ondblclick = e => { const t = e.target.closest('.tab'); if (t && +t.dataset.id === native.slot && !e.target.closest('.x')) rename(t) }
row.onmousedown = e => { if (e.button === 1) e.preventDefault() }
row.onauxclick = e => { const t = e.target.closest('.tab'); if (t && e.button === 1) say('close', { id: +t.dataset.id }) }
row.addEventListener('wheel', e => { row.scrollLeft += e.deltaX || e.deltaY; e.preventDefault() }, { passive: false })

// 顶栏、标签栏空着的地方：拖动窗口，双击最大化，右键系统菜单
const blank = e => !e.target.closest('button, input, .tab, .seg') && (e.target.closest('header, #tabs') || e.target.closest('#loading') && e.clientY < 76)
let hold = null
function windowKeys() {
  addEventListener('pointerdown', e => { hold = e.button === 0 && blank(e) ? { x: e.screenX, y: e.screenY, touch: e.pointerType !== 'mouse', id: e.pointerId, t: e.target } : null })
  addEventListener('pointermove', e => {
    if (!hold || e.pointerId !== hold.id) return
    if (!(e.buttons & 1)) { hold = null; return }
    const x = e.screenX - hold.x, y = e.screenY - hold.y
    if (!hold.on && Math.hypot(x, y) < 4) return
    // 鼠标：交给系统接着拖，贴边、从最大化拖下来都有。手指系统不认，自己一点点挪
    if (!hold.touch) { hold = null; native.window({ op: 'drag' }); return }
    if (!hold.on) hold.t.setPointerCapture?.(e.pointerId)
    native.window({ op: 'move', start: !hold.on, x: Math.round(x * devicePixelRatio), y: Math.round(y * devicePixelRatio) }); hold.on = true
  })
  for (const n of ['pointerup', 'pointercancel']) addEventListener(n, () => { hold = null })
  addEventListener('dblclick', e => { if (e.button === 0 && blank(e)) native.window({ op: 'zoom' }) })
  addEventListener('contextmenu', e => {
    const t = e.target.closest('#tabs .tab')
    if (t) { e.preventDefault(); if (app && !e.target.closest('input')) { const id = +t.dataset.id; popupMenu(e.clientX, e.clientY, [
      ...(id === native.slot ? [{ t: '改名…', off: !app.canRename(), run: () => rename(row.querySelector('.on')) }] : []),
      { t: '移到新窗口', off: boards.length < 2, run: () => say('detach', { id }) }, { sep: 1 },
      { t: '关闭', k: id === native.slot ? '⌘W' : '', run: () => say('close', { id }) }, { t: '关闭其他画板', off: boards.length < 2, run: () => say('closeOthers', { id }) }]) } }
    else if (blank(e)) { e.preventDefault(); native.window({ op: 'menu' }) }
  })
  // 窗口按钮是系统那边画的，要和这一行一样高：字放大、换显示器时告诉它
  let scale = 0
  const tell = () => { if (scale !== devicePixelRatio) native.window({ op: 'scale', scale: scale = devicePixelRatio }) }
  addEventListener('resize', tell); tell()
}

if (desk) {
  document.documentElement.classList.add('desk'); document.documentElement.style.setProperty('--logo', `url(${document.querySelector('link[rel=icon]').href})`)
  bar.id = 'tabs'; row.setAttribute('role', 'tablist'); row.setAttribute('aria-label', '画板')
  plus.title = keys('新建画板（⌘N）'); plus.setAttribute('aria-label', '新建画板'); plus.onclick = () => say('new')
  all.title = keys('全部画板（⇧⌘A）'); all.setAttribute('aria-label', '全部画板'); all.hidden = true
  all.onclick = () => { const r = all.getBoundingClientRect(); say('list', { left: Math.round(r.left * devicePixelRatio), top: Math.round(r.bottom * devicePixelRatio) }) }
  bar.append(row, plus, all); document.body.append(bar)
  const got = m => {
    const came = m.now === native.slot && now !== m.now, more = m.list.length !== boards.length
    now = m.now; boards = m.list; draw()
    // 从别的标签切过来：接着那边滚到的地方，再让自己露出来
    if (came && m.x != null) row.scrollLeft = m.x
    if (came || more) reveal()
  }
  native.onboards = got
  native.tab({ op: 'state' }).then(got, () => { })
  addEventListener('resize', reveal)
  windowKeys()
}
