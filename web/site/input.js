// 输入区：一行一个式子。内核给出每一行是什么（InputWeb.swift），这里画出来、把打的字传回去
import { call } from './host.js'
import { el, keys, mathText, texNode, popupMenu, mathField, plainMath, ui } from './ui.js'

const root = document.getElementById('input')
let S = null, focusSeen = null, focusRow = ''
const op = o => { const r = call('inputArea', { v: JSON.stringify(o) }); ui.changed(); return r }
const say = (cls, s) => { const e = el('span', cls); e.dataset.raw = s; e.append(mathText(s)); return e }
const icon = d => `<svg viewBox="0 0 16 16" aria-hidden="true"><path d="${d}"/></svg>`
/** 点了就发一条操作的按钮 */
function button(cls, label, o, html) {
  const b = el('button', cls); b.type = 'button'; b.dataset.op = JSON.stringify(o); b.title = label; b.setAttribute('aria-label', label)
  if (html) { b.dataset.raw = html; b.innerHTML = html }
  return b
}
/** 输入框：f 是它对应的草稿 {op, id, key}；formula 用可视化公式框 */
function field(f, value, { formula = false, ph = '', label = '', cls = '', fixed = null, wrong = false } = {}) {
  let i
  if (formula && S.visual) {
    i = mathField({ v: value, lo: 17, on: true, s: label, u: ph }, { input: v => type(i, v), enter: v => { type(i, v); enter(i) } })
  } else {
    i = el('input'); i.type = 'text'; i.value = value; i.placeholder = ph; i.spellcheck = false; i.autocomplete = 'off'; i.setAttribute('aria-label', label)
    if (fixed) { i.disabled = true; i.title = fixed }
  }
  i.className = cls + (wrong ? ' wrong' : ''); i.dataset.f = JSON.stringify(f); i.dataset.v = value; i.dataset.key = 'f:' + i.dataset.f
  return i
}
/** 回车。新的一行画出来以后马上清空，不等下一帧：手快的人接着就打下一行了 */
function enter(i) {
  if (!op({ op: 'enter' }) || JSON.parse(i.dataset.f).op !== 'new') return
  i.dataset.v = i.dataset.sent = ''
  if (i.nodeName === 'MATH-FIELD') i.setValue('', { silenceNotifications: true }); else i.value = ''
  focusSeen++   // 光标已经在这儿了
}
const type = (i, v) => { if (i.isConnected && v !== i.dataset.sent) { i.dataset.sent = v; op({ ...JSON.parse(i.dataset.f), v }) } }

// ---------- 一行 ----------
const line = (id, cls, lead, ...body) => { const d = el('div', 'in-row ' + cls), c = el('div', 'in-body'); d.dataset.key = id; c.append(...body); d.append(lead, c); return d }
const xmark = icon('M4.500 4.500l7 7M11.500 4.500l-7 7')
function part(id, p, wrong) {
  switch (p.kind) {
    case 'formula': return field({ op: 'field', id, key: p.key, i: 1 }, p.value, { formula: true, label: '式子', wrong: wrong === p.key })
    case 'text': return say('in-text', p.value)
    case 'box': {
      const b = field({ op: 'field', id, key: p.key }, p.value, { ph: p.ph, label: plainMath(p.label) || p.key, cls: 'in-box', fixed: p.fixed, wrong: wrong === p.key })
      if (!p.label) return b
      const d = el('span', 'in-pair'); d.append(say('', p.label), b); return d
    }
    case 'segments': {
      const g = el('div', 'seg')
      for (const c of p.choices) { const b = button(c.v === p.value ? 'on' : '', plainMath(c.t), { op: 'press', id, key: p.key, v: c.v }); b.append(say('', c.t)); b.disabled = !!p.fixed; b.setAttribute('aria-pressed', c.v === p.value); g.append(b) }
      return g
    }
    case 'menu': {
      const s = el('select'); s.dataset.pick = JSON.stringify({ op: 'press', id, key: p.key }); s.disabled = !!p.fixed; s.title = p.fixed ?? ''; s.setAttribute('aria-label', p.label || p.key)
      if (p.label) s.append(new Option(p.label, ''))
      for (const c of p.choices) { const o = new Option(c.t, c.v); o.disabled = !!c.off; if (c.off) o.title = c.off; s.append(o) }
      s.value = p.label ? '' : p.value; s.dataset.v = s.value; return s
    }
    case 'chip': { const b = button(p.on ? 'chip on' : 'chip', plainMath(p.label), { op: 'press', id, key: p.key }); b.append(say('', p.label)); b.disabled = !!p.fixed; b.setAttribute('aria-pressed', p.on); return b }
    case 'bracket': { const b = button('in-br', `点一下换成${'[]'.includes(p.value) ? '不含' : '包含'}端点`, { op: 'press', id, key: p.key }); b.textContent = p.value; b.disabled = !!p.fixed; return b }
    case 'button': { const b = button('', p.label, { op: 'press', id, key: p.key }); b.textContent = p.label; b.disabled = !!p.fixed; return b }
    case 'remove': { const b = button('icon in-del', p.label, { op: 'press', id, key: p.key }, icon('M8 2.200a5.800 5.800 0 1 0 0 11.600a5.800 5.800 0 0 0 0-11.600M5.300 8h5.400')); b.disabled = !!p.fixed; return b }
  }
}
function detail(r) {
  const d = el('div', 'in-detail')
  for (const l of r.lines) {
    if (l.note) { const p = el('p'); p.append(say('', l.parts[0].value)); d.append(p); continue }
    const g = el('div', 'in-line' + (l.parts[0]?.kind === 'chip' ? ' wraps' : ''))
    if (l.title) g.append(say('in-lab', l.title))
    for (const p of l.parts) g.append(part(r.id, p, r.wrongField))
    d.append(g)
  }
  if (r.wrongField && r.problem) d.append(el('p', 'bad', r.problem))
  return d
}
function row(r) {
  const dot = button('in-dot' + (r.hidden ? ' off' : ''), (r.hidden ? '显示 ' : '隐藏 ') + r.name, { op: 'hide', id: r.id }); dot.style.setProperty('--c', r.color); dot.append(el('i'))
  const head = el('div', 'in-head')
  if (r.edit != null) head.append(field({ op: 'row', id: r.id }, r.edit, { formula: true, label: '修改 ' + r.name, wrong: !!r.problem && !r.wrongField }))
  else {
    const b = button('in-tex' + (r.hidden ? ' dim' : ''), `${r.title} ${r.source ?? r.name}`, { op: 'open', id: r.id }); b.title = r.source ? '点一下修改' : ''
    const s = el('span'); s.dataset.raw = r.tex ?? r.text; r.tex ? s.append(texNode(r.tex)) : s.append(mathText(r.text)); b.append(s); head.append(b)
    if (r.tag) head.append(el('span', 'in-tag', r.tag))
  }
  head.append(button('icon in-x', '删除 ' + r.name, { op: 'remove', id: r.id }, xmark))
  const body = [head]
  if (r.slider) {
    const s = r.slider, d = el('div', 'in-slider'), i = el('input'), f = x => String(+x.toFixed(2)); i.type = 'range'; i.min = s.lo; i.max = s.hi; i.step = s.step > 0 ? s.step : 'any'; i.value = s.v; i.dataset.v = s.v; i.dataset.slide = r.id; i.setAttribute('aria-label', r.name)
    d.append(el('span', '', f(s.lo)), i, el('span', '', f(s.hi)), button('icon', s.playing ? '停下' : '自动播放 ' + r.name, { op: 'play', id: r.id }, icon(s.playing ? 'M5.500 3.500v9M10.500 3.500v9' : 'M5 3l8 5-8 5z')))
    body.push(d)
  }
  if (r.problem && !r.wrongField) body.push(el('p', 'bad', r.problem))
  if (r.lines) body.push(detail(r))
  return line(r.id, (r.on ? 'on ' : '') + (r.lines ? 'open' : ''), dot, ...body)
}
function badRow(b) {
  const head = el('div', 'in-head')
  if (b.edit != null) head.append(field({ op: 'bad', id: b.id }, b.edit, { formula: true, label: '改这一行', wrong: true }))
  else { const t = button('in-tex mono', '点一下修改 ' + b.text, { op: 'bad', id: b.id, i: 1 }); t.append(el('span', '', b.text)); head.append(t) }
  head.append(button('icon in-x', '不要这一行', { op: 'removeBad', id: b.id }, xmark))
  const lead = el('span', 'in-dot off'); lead.append(el('i'))
  return line(b.id, 'wrong' + (b.edit != null ? ' open' : ''), lead, head, el('p', 'bad', b.problem))
}
function newRow() {
  const plus = el('button', 'in-plus'); plus.type = 'button'; plus.dataset.menu = 'new'; plus.title = '函数、圆锥曲线、参数方程、分段函数、数列……'; plus.setAttribute('aria-label', '新建一行'); plus.dataset.raw = '+'; plus.innerHTML = icon('M8 3v10M3 8h10')
  if (S.new == null) { const b = button('in-tex hint', '输入式子、点或滑块', { op: 'startNew' }); b.append(el('span', '', '输入式子、点或滑块…')); return line('new', '', plus, b) }
  const f = field({ op: 'new' }, S.new, { formula: true, label: '新的一行', wrong: !!S.problem })
  const note = S.problem ? el('p', 'bad', S.problem) : S.willAdd.length ? el('p', '', `回车画出来，顺便建滑块 ${S.willAdd.join('、')}`) : ''
  return line('new', 'on open', plus, ...(note ? [f, note] : [f]))
}
function batchBox() {
  const d = el('div', 'in-batch'), t = el('textarea'); d.dataset.key = 'batch'
  t.spellcheck = false; t.setAttribute('aria-label', '一行写一个'); t.placeholder = 'y=x^2-2x\nx^2/9+y^2/4=1\nP=(0,3)\na=1\n正方形ABCD'
  const foot = el('div', 'foot'), no = button('', '取消', { op: 'batchEnd' }), ok = el('button', 'primary', '画出来'); no.textContent = '取消'; ok.type = 'button'; ok.dataset.batch = '1'
  foot.append(no, ok); d.append(el('p', '', '一行写一个，写好按“画出来”。也可以不打开这里，直接把几行粘贴进输入框。'), t, foot)
  return d
}

// ---------- 对照着改：只动变了的地方，正在打字的框原地不动 ----------
function patch(a, b) {
  if (a.nodeName !== b.nodeName || a.dataset?.key !== b.dataset?.key || a.dataset?.raw !== b.dataset?.raw) { a.replaceWith(b); return }
  if (a.nodeType !== 1) { if (a.data !== b.data) a.data = b.data; return }
  const math = a.nodeName === 'MATH-FIELD'
  if (math) { if (a.className !== b.className) a.className = b.className }
  else {
    for (const { name, value } of [...b.attributes]) if (name !== 'data-v' && a.getAttribute(name) !== value) a.setAttribute(name, value)
    for (const { name } of [...a.attributes]) if (!b.hasAttribute(name) && name !== 'data-sent') a.removeAttribute(name)
    if ('disabled' in b && a.disabled !== b.disabled) a.disabled = b.disabled
  }
  if (a.dataset.raw !== undefined) return
  if (a.dataset.v !== b.dataset.v) {
    a.dataset.v = b.dataset.v
    const busy = a.type === 'range' ? a.matches(':active') : a === document.activeElement
    if (!busy) { delete a.dataset.sent; if (!math) { if (a.nodeName === 'SELECT') kids(a, [...b.childNodes]); a.value = b.value ?? b.dataset.v } else if (a.dataset.ready) a.setValue(b.dataset.v, { silenceNotifications: true }); else a.replaceWith(b) }
    return
  }
  if (!math && a.nodeName !== 'INPUT') { kids(a, [...b.childNodes]); if (a.nodeName === 'SELECT') a.value = b.dataset.v }
}
function kids(a, list) {
  const keep = new Set(list.map(n => n.dataset?.key).filter(Boolean)), byKey = new Map()
  for (const c of [...a.childNodes]) { const k = c.dataset?.key; if (k) { if (keep.has(k)) byKey.set(k, c); else c.remove() } }
  let at = a.firstChild
  for (const n of list) {
    const k = n.dataset?.key, old = k ? byKey.get(k) : at && !at.dataset?.key ? at : null
    if (!old) { a.insertBefore(n, at); continue }
    if (old === at) at = at.nextSibling; else a.insertBefore(old, at)
    patch(old, n)
  }
  while (at) { const n = at.nextSibling; at.remove(); at = n }
}

const head = el('div', 'in-top'), list = el('div', 'in-list'), more = el('button', 'icon'), shut = button('icon', '收起输入区', { op: 'close' }, icon('M10 3.500 5.500 8l4.500 4.500'))
more.type = 'button'; more.dataset.menu = 'more'; more.title = '批量输入、拷贝全部式子'; more.setAttribute('aria-label', '更多'); more.innerHTML = '<svg viewBox="0 0 16 16"><circle cx="3.500" cy="8" r="1.200"/><circle cx="8" cy="8" r="1.200"/><circle cx="12.500" cy="8" r="1.200"/></svg>'
head.append(el('b', '', '输入'), el('span', 'sp'), more, shut); root.append(head, list)

export function drawInput(state) {
  const was = root.hidden; S = state; root.hidden = !S
  if (!S) { focusSeen = null; focusRow = ''; return }
  const out = []
  if (S.notice) { const n = el('div', 'in-note'); n.dataset.key = 'note'; n.append(el('span', '', S.notice)); if (S.canUndo) { const u = button('link', '撤销', { op: 'undoBatch' }); u.textContent = '撤销'; n.append(u) } n.append(button('icon', '关掉提示', { op: 'noticeEnd' }, xmark)); out.push(n) }
  if (S.batch) out.push(batchBox())
  else {
    out.push(...S.rows.map(row), ...S.bad.map(badRow), newRow())
    if (S.builtCount) {
      const b = button('in-fold', '用工具作出来的', { op: 'built' }); b.dataset.key = 'built'; b.title = ''; b.setAttribute('aria-expanded', S.showsBuilt)
      b.append(el('i', S.showsBuilt ? 'chev open' : 'chev', '›'), el('span', '', '用工具作出来的'), el('em', '', S.builtCount + ' 个')); out.push(b, ...S.built.map(row))
    }
  }
  const batchNow = list.querySelector('.in-batch textarea')
  kids(list, out)
  if (S.batch && !batchNow) list.querySelector('.in-batch textarea').focus()
  // 该把光标放哪：新的一行、刚点开的一行、正在改的错行
  const editing = [...S.rows, ...S.built, ...S.bad].find(r => r.edit != null)?.id ?? ''
  if (S.new != null && focusSeen !== S.focusNew && !(was && focusSeen === null && !S.new && S.focusNew === 0)) {
    const f = list.querySelector('[data-key=new] [data-f]')
    if (f.nodeName !== 'MATH-FIELD') f.value = S.new; else if (f.dataset.ready) f.setValue(S.new, { silenceNotifications: true })
    f.dataset.sent = S.new
    put(f, S.new === '' || S.new === 'y=' ? 'end' : 'all')
  }
  else if (editing && editing !== focusRow) put(list.querySelector(`[data-key="${editing}"] .in-head [data-f]`), 'all')
  focusSeen = S.focusNew; focusRow = editing
}
function put(f, how) {
  if (!f) return
  if (f.nodeName === 'MATH-FIELD') { if (f.dataset.ready) { f.focus(); f.executeCommand(how === 'end' ? 'moveToMathfieldEnd' : 'selectAll') } else f.dataset.focus = how }
  else { f.focus(); how === 'end' ? f.setSelectionRange(f.value.length, f.value.length) : f.select() }
  f.closest('.in-row')?.scrollIntoView({ block: 'nearest' })
}

root.addEventListener('click', e => {
  const m = e.target.closest('[data-menu]'), b = e.target.closest('[data-op]')
  if (e.target.closest('[data-batch]')) { op({ op: 'batchRun', v: root.querySelector('.in-batch textarea').value }); return }
  if (m) {
    if (ui.pressClosed?.dataset.from === m.dataset.menu) return
    const r = m.getBoundingClientRect(), batch = { t: '批量输入…', run: () => op({ op: 'batchOpen' }) }
    const items = m.dataset.menu === 'more'
      ? [batch, { t: '拷贝全部式子', off: !S.rows.some(r => r.source), run: async () => { try { await navigator.clipboard.writeText(S.rows.map(r => r.source).filter(Boolean).join('\n')); ui.note('式子拷贝好了，一行一个') } catch { ui.note('浏览器不让写剪贴板') } } }]
      : [...call('inputTemplates').map(([t, ...sub], i) => sub.length ? { t, sub: sub.map((n, j) => ({ t: n, run: () => op({ op: 'start', i, j }) })) } : { t, run: () => op({ op: 'start', i }) }), { sep: true }, batch]
    popupMenu(r.left, r.bottom + 2, items).dataset.from = m.dataset.menu
    return
  }
  if (b && !b.disabled) op(JSON.parse(b.dataset.op))
})
root.addEventListener('input', e => {
  const t = e.target
  if (t.dataset.slide) op({ op: 'slider', id: t.dataset.slide, v: t.value })
  else if (t.dataset.f && t.nodeName === 'INPUT') type(t, t.value)
})
root.addEventListener('change', e => { const t = e.target; if (t.dataset.pick && t.value) op({ ...JSON.parse(t.dataset.pick), v: t.value }) })
root.addEventListener('keydown', e => {
  const t = e.target; if (e.isComposing) return
  if (e.key === 'Enter' && t.nodeName === 'TEXTAREA' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); root.querySelector('[data-batch]').click() }
  else if (e.key === 'Enter' && t.nodeName === 'INPUT' && t.dataset.f) { e.preventDefault(); e.stopPropagation(); type(t, t.value); enter(t) }
  else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); t.blur(); op({ op: S?.batch ? 'batchEnd' : 'cancel' }); ui.focusCanvas() }
})
// 粘贴了好几行：一行一个，不塞进这一个框（公式框里的粘贴落在它的影子里，要在捕获阶段先拿到）
root.addEventListener('paste', e => {
  const f = e.target.closest?.('[data-f]'), t = e.clipboardData?.getData('text/plain') ?? ''
  if (!f || !/\n|;|；|\\\\/.test(t.trim())) return
  e.preventDefault(); e.stopImmediatePropagation(); op({ op: 'paste', v: t })
}, true)
// 光标离开正在写的框：写对了的用上。切到别的窗口、点键盘不算
root.addEventListener('focusout', e => {
  const f = e.target.closest?.('[data-f]'); if (!f) return
  setTimeout(() => { if (!document.hasFocus() || document.activeElement === f || document.querySelector('.menu') || !f.isConnected) return; op({ op: 'settle' }) }, 0)
})
