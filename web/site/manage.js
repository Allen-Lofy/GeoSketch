// 管理工具栏：平时工具栏改不了，进了这里才能拖动换位置、点 − 去掉、从“全部工具”里拖进来。
// 规矩在 WorkspaceStore（WorkspaceModel.swift），这里只画；Mac 版是 PaletteManager.swift
import { call } from './host.js'
import { ui, el, keys, popupMenu } from './ui.js'

const act = (op, more = {}) => { const r = call('manage', { v: JSON.stringify({ op, ...more }) }); ui.changed(); return r }
export const manage = act
let M = null, names = {}, held = null, shown = false
const title = g => g.map(t => names[t] ?? t).join('、')
const tell = s => { call('say', { v: s }); ui.changed() }

/** 正在拖的是哪一格（面板里拖出来的也走这里） */
export function dragCell(b, g) {
  b.draggable = true
  b.ondragstart = e => { held = g; e.dataTransfer.setData('text/plain', g.join(',')); e.dataTransfer.effectAllowed = 'move' }
  b.ondragend = () => { held = null; mark() }
}
const mark = (b, side) => { for (const x of document.querySelectorAll('.d-before,.d-after,.d-in')) x.classList.remove('d-before', 'd-after', 'd-in'); if (b) b.classList.add(side) }
function target(b, spot, cls) {
  b.ondragover = e => { if (!held) return; e.preventDefault(); e.stopPropagation(); e.dataTransfer.dropEffect = 'move'; mark(b, cls(e)) }
  b.ondragleave = e => { if (!b.contains(e.relatedTarget)) mark() }
  b.ondrop = e => {
    if (!held) return
    e.preventDefault(); e.stopPropagation(); const g = held, to = spot(e); held = null; mark()
    if (!act('move', { g, ...to }) && g.some(t => M.fixedTools.includes(t))) tell(`“${title(g)}”已经在标准模式固定的部分里了`)
  }
}

/** 代替平时的工具栏 */
export function drawManaged(state, P, icon) {
  M = state.manage; names = call(state.is3D ? 'tools' : 'shortNames')
  if (state.is3D) for (const t in names) names[t] = names[t].replace(/（[^（]*）$/, '')   // 去掉后面的快捷键
  P.replaceChildren()
  const single = state.single, after = (e, b) => { const r = b.getBoundingClientRect(); return single ? e.clientY > r.top + r.height / 2 : e.clientX > r.left + r.width / 2 }
  M.sections.forEach((groups, si) => {
    const d = el('div', 'g'), fixed = si < M.fixed
    if (M.fixed && si === M.fixed) d.append(el('div', 'sec-name', '自选'))
    for (const g of groups) {
      const b = el('button', fixed ? 'locked' : 'cell'); b.innerHTML = icon(g[0]); b.dataset.t = g[0]
      if (state.toolNames && !state.is3D) b.append(el('span', 'tname', names[g[0]]))
      if (g.length > 1) b.append(el('span', 'tri'))
      b.title = fixed ? '标准模式固定这一格' : title(g); b.setAttribute('aria-label', title(g))
      if (fixed) b.onclick = () => tell('标准模式固定这一格。想挪它，点“另存一套”')
      else {
        dragCell(b, g); target(b, e => ({ [after(e, b) ? 'after' : 'before']: g[0] }), e => after(e, b) ? 'd-after' : 'd-before')
        const off = () => act('remove', { g }) && tell(`去掉了“${title(g)}”，点“撤销”可以放回来`)
        if (!g.includes('select')) { const x = el('span', 'minus', '−'); x.title = `去掉“${title(g)}”`; x.onclick = e => { e.stopPropagation(); off() }; b.append(x) }
        const menu = (x, y) => popupMenu(x, y, [
          ...(single ? [['上移', -1], ['下移', 1]] : [['上移', -2], ['下移', 2], ['左移', -1], ['右移', 1]]).map(([t, n]) => ({ t, run: () => act('step', { g, n }) })),
          ...(g.includes('select') ? [] : [{ sep: 1 }, ...(M.before[g[0]] ? [{ t: `和前面的“${names[M.before[g[0]]]}”收成一格`, run: () => act('move', { g, join: M.before[g[0]] }) }] : []),
            ...(g.length > 1 ? [{ t: '拆开，一个工具一格', run: () => act('split', { g }) }, { t: '只去掉一个', sub: g.map(t => ({ t: names[t], run: () => act('remove', { g: [t] }) })) }] : []),
            { t: '去掉这一格', run: off }])])
        b.oncontextmenu = e => { e.preventDefault(); e.stopPropagation(); menu(e.clientX, e.clientY) }
        // 键盘：回车打开同样的菜单
        b.onclick = e => { if (!e.detail) { const r = b.getBoundingClientRect(); menu(r.right + 4, r.top) } }
      }
      d.append(b)
    }
    if (!fixed) { const p = el('div', 'dropslot', '＋'); p.title = '拖到这里，放在这一栏的最后'; target(p, () => ({ end: si === M.sections.length - 1 ? -1 : si }), () => 'd-in'); d.append(p) }
    P.append(d)
  })
  target(P, () => ({ end: -1 }), () => 'd-none')
  // 窗口矮时“自选”在最下面看不见，先滚过去
  if (M.fixed && !shown) P.scrollTop = 1e5
  shown = true
}

let sig = ''
/** 画布上方的一条：怎么弄、恢复原样、撤销、完成 */
export function drawManageBar(state, icon) {
  const m = state.manage, now = m ? JSON.stringify([m.fixed, m.undo, m.restore, m.pool, state.is3D]) : ''
  if (now === sig) return
  sig = now; document.getElementById('managebar')?.remove()
  if (!m) { shown = false; return }
  const bar = el('div'), row = el('div', 'row'), btn = (t, op, off, tip, c = '') => { const b = el('button', c, t); b.disabled = !!off; b.title = tip ?? ''; b.onclick = () => { const r = act(op); if (op === 'copy') tell(`另存成“${r}”了，现在哪一格都能改`); if (op === 'end') ui.focusCanvas() }; return b }
  bar.id = 'managebar'; bar.setAttribute('role', 'toolbar'); bar.setAttribute('aria-label', '管理工具栏')
  row.append(el('b', '', '管理工具栏'), el('span', 'dim', m.fixed ? '标准模式上面的部分固定，最下面的“自选”随便改' : state.is3D ? '拖动换位置，点 − 去掉' : '拖动换位置，点 − 去掉，从“全部工具”里拖进来'),
    ...(m.fixed ? [btn('另存一套', 'copy', false, '以现在这套为底另建一套，想怎么排都行')] : []), btn('恢复原样', 'restore', !m.restore), btn('撤销', 'undo', !m.undo), btn('完成', 'end', false, 'Esc', 'primary'))
  bar.append(row)
  // 三维工具没有“全部工具”面板：没放进来的列在这里
  if (m.pool.length) {
    const p = el('div', 'row pool'), all = call('tools'); p.append(el('span', 'dim', '没放进来的'))
    for (const t of m.pool) { const b = el('button', 'icon'); b.innerHTML = icon(t); b.title = `把“${keys(all[t] ?? t)}”放进工具栏`; b.onclick = () => act('move', { g: [t], end: -1 }); dragCell(b, [t]); p.append(b) }
    bar.append(p)
  }
  document.getElementById('wrap').append(bar)
}
