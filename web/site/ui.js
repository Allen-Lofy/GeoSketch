// 界面：把内核给出的“一行一行”描述画成控件
import { call, callPaint, isMac } from './host.js'
import { setupKeypad, syncKeypad } from './keypad.js'

/** 快捷键符号按平台显示 */
// 单独出现的键（“按住 ⌘ 单击”）不带加号，组合键（⌘Z）带
const pcNames = { '⌃': 'Ctrl', '⌥': 'Alt', '⇧': 'Shift', '⌘': 'Ctrl' }
/** 夹在文字里的公式：$…$、\\(…\\) 行内，$$…$$、\\[…\\] 单独一行。两头有空格、后面紧跟数字的 $ 是钱，不是公式 */
const mathRE = /(`[^`\n]+`)|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\(([^\n]+?)\\\)|\$(?!\s)((?:\\.|[^$\\\n])*?(?:\\.|[^\s$\\]))\$(?!\d)/g
export function splitMath(s) {
  const out = []; let i = 0
  for (const m of s.matchAll(mathRE)) {
    if (m[1]) continue
    if (m.index > i) out.push({ t: s.slice(i, m.index) })
    const block = m[2] ?? m[3]
    out.push({ tex: (block ?? m[4] ?? m[5]).trim(), block: block !== undefined }); i = m.index + m[0].length
  }
  if (i < s.length) out.push({ t: s.slice(i) })
  return out
}
const texCache = new Map()
/** 一个公式的 SVG：大小跟着字号，颜色跟着文字；写错了就显示原文 */
export function texNode(tex, block = false) {
  const key = block + tex
  if (!texCache.has(key)) {
    let node = null
    try {
      const svg = MathJax.tex2svg(tex, { display: block, em: 16, ex: 8, containerWidth: 1e7 }).querySelector('svg')
      if (svg && !svg.querySelector('[data-mml-node="merror"]')) {
        const [, y, w, h] = svg.getAttribute('viewBox').split(/[\s,]+/).map(Number), k = 1.12 / 1000
        svg.removeAttribute('width'); svg.removeAttribute('height')
        svg.style.cssText = `width:${w * k}em;height:${h * k}em;vertical-align:${-(h + y) * k}em;max-width:100%;overflow:visible`
        svg.setAttribute('role', 'img'); svg.setAttribute('aria-label', tex); svg.classList.add('tx')
        node = svg
      }
    } catch {}
    if (texCache.size > 2000) texCache.clear()
    texCache.set(key, node)
  }
  const n = texCache.get(key)
  return n ? n.cloneNode(true) : document.createTextNode(tex)
}
/** 界面文字：公式排好，其余原样 */
export const mathText = s => { const f = document.createDocumentFragment(); for (const p of splitMath(s)) f.append(p.t ?? texNode(p.tex, p.block)); return f }
/** 不能放公式的地方（提示、旁白、下拉菜单）：去掉记号 */
export const plainMath = s => splitMath(s).map(p => p.t ?? p.tex.replace(/\\theta/g, 'θ').replace(/\\rho/g, 'ρ').replace(/\\varepsilon/g, 'ε').replace(/\\,/g, ' ')).join('')
const say = (tag, cls, s) => { const e = el(tag, cls); if (s?.includes('$')) e.append(mathText(s)); else e.textContent = s ?? ''; return e }
export const keys = s => isMac ? s : s.replace(/[⌃⌥⇧⌘](?=[\s，、。；）)+]|$)/g, k => pcNames[k]).replace(/⌃/g, 'Ctrl+').replace(/⌥/g, 'Alt+').replace(/⇧/g, 'Shift+').replace(/⌘/g, 'Ctrl+').replace(/⌫/g, 'Backspace').replace(/⎋/g, 'Esc')
export const el = (tag, cls = '', text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e }
const act = (k, v = '') => { call('act', { k, v: String(v) }); ui.afterAct(); ui.changed() }
export const ui = { changed() {}, afterAct() {}, focusCanvas() {}, note() {}, record() {}, assign() {}, icon: () => '' }

let lastField = null   // 符号键插到这里
document.addEventListener('focusin', e => { if (e.target.matches('input[type=text],textarea,math-field')) lastField = e.target })

export function insertTemplate(t, visual) {
  const f = lastField
  if (!f || !f.isConnected) return
  if (f.tagName === 'MATH-FIELD') {
    const v = visual ?? t
    f.focus(); f.insert?.(v, { insertionMode: 'replaceSelection', selectionMode: /#[0?]/.test(v) ? 'placeholder' : 'after', format: 'latex' })
    f.dispatchEvent(new Event('input', { bubbles: true }))
    return
  }
  const a = f.selectionStart ?? f.value.length, b = f.selectionEnd ?? a, sel = f.value.slice(a, b)
  const i = t.indexOf('#'), s = i < 0 ? t : t.slice(0, i) + sel + t.slice(i + 1)
  f.setRangeText(s, a, b, 'end')
  const pos = i < 0 ? a + s.length : sel ? a + s.length : a + i
  f.focus(); f.setSelectionRange(pos, pos)
  f.dispatchEvent(new Event('input', { bubbles: true }))
}

// ---------- 可视化公式输入（MathLive，MIT；第一次用到时才加载） ----------
let mathLive = null
export function loadMathLive() {
  if (!mathLive) mathLive = new Promise((ok, fail) => {
    const s = document.createElement('script'), inline = document.getElementById('mathlive-src')
    if (inline) { s.textContent = inline.textContent + '\n//# sourceURL=' + new URL('vendor/mathlive/mathlive.min.js', location.href); document.head.append(s); ok() }   // 单文件版：脚本、字体都内嵌（sourceURL 让它能算出自己的位置，不报错）
    else { s.src = 'vendor/mathlive/mathlive.min.js'; s.onload = ok; s.onerror = fail; document.head.append(s) }
  }).then(() => customElements.whenDefined('math-field')).then(() => { MathfieldElement.soundsDirectory = null; setupKeypad() })
  return mathLive
}
/** 写式子的框（函数、方程、数），不是标注。Mac 版 Resources/MathLive/editor.html 里有一样的一份，改的时候一起改 */
function expressionTyping(m) {
  // 只留式子里用得到的缩写：不然 midpoint、line 里的 int、in 会变成 ∫、∈，nn、or 会变成 ∩、∨
  const keep = /^((arc)?(sin|cos|tan)|cot|sec|csc|sinh|cosh|tanh|ln|log|lg|exp|sqrt|cbrt|nthroot|frac|floor|ceil|mod|deg|oo|infty|infinity|pi|theta|(var)?(phi|epsilon)|alpha|beta|gamma|[dD]elta|zeta|eta|iota|kappa|lambda|mu|nu|xi|rho|sigma|tau|chi|psi|omega|Omega)$/
  m.inlineShortcuts = { ...Object.fromEntries(Object.entries(m.inlineShortcuts).filter(([k]) => !/^[a-z]+$/i.test(k) || keep.test(k))), log: '\\log' }   // 自带的会先放一个空下标，再打 _2 就套了两层
  // 空格走出分式、指数，但不走出括号：(2cos t, sin t) 要能照着打
  m.addEventListener('keydown', e => {
    if (!' =/*'.includes(e.key) || m.mode === 'latex' || e.isComposing || e.altKey || e.ctrlKey || e.metaKey || !m.selectionIsCollapsed) return
    const at = m.position, before0 = () => m.getValue(0, m.position, 'latex')
    // 等号不会写在分式、下标里：先走到最外面（a_n=1/n）
    if (e.key === '=') { for (let p = -1, n = 0; p !== m.position && n < 9; n++) { p = m.position; m.executeCommand('moveAfterParent') } return }
    // 下标里不会有乘除（a_n/2）
    if (e.key !== ' ') { m.executeCommand('moveAfterParent'); if (m.position !== at && !/_(\\?[a-z0-9]|\{[^{}]*\})$/i.test(before0())) m.position = at; return }
    e.preventDefault(); e.stopPropagation()
    const closed = () => /\\m?right(\\?.|\\[a-z]+)$/i.test(before0()), before = closed()
    m.executeCommand('moveAfterParent')
    if (!before && closed()) m.position = at
  }, true)
}
/** h：不走 act 的输入框自己处理 {input, enter}（输入区用） */
export function mathField(r, h) {
  const send = v => h ? h.input(v) : act(r.k, v)
  const m = el('math-field'); if (r.k) m.dataset.k = r.k; m.setAttribute('aria-label', plainMath(r.s || 'LaTeX')); m.style.fontSize = (r.lo || 18) + 'px'
  if (r.u) m.setAttribute('placeholder', r.u)
  // 要等它放进页面（mount）后才能设置；还没放进去就被换掉的，什么也不做
  const setup = () => {
    m.macros = { ...m.macros, ...r.macros, dyn: { args: 1, def: '\\boxed{\\mathtt{#1}}', captureSelection: false, expand: false } }
    m.mathVirtualKeyboardPolicy = 'manual'   // 用自己的键盘（keypad.js）
    m.smartFence = true
    if (r.on) { m.menuItems = []; expressionTyping(m) }   // 曲线只接受标量表达式，去掉矩阵等排版菜单
    m.setValue(r.v, { silenceNotifications: true })
    const tg = m.shadowRoot?.querySelector('[part=virtual-keyboard-toggle]')
    if (tg) { tg.removeAttribute('data-l10n-tooltip'); tg.removeAttribute('data-tooltip'); tg.title = '公式键盘'; tg.setAttribute('aria-label', '公式键盘') }
    m.dataset.ready = '1'
    if (m.dataset.focus) { const end = m.dataset.focus === 'end'; delete m.dataset.focus; m.focus(); m.executeCommand(end ? 'moveToMathfieldEnd' : 'selectAll') }
  }
  loadMathLive().then(() => { if (!m.isConnected) return; try { setup() } catch { m.addEventListener('mount', setup, { once: true }) } })
  // 补全中的命令尚未进入公式值，避免用不完整的公式覆盖预览。
  const sync = () => { if (m.isConnected && m.mode !== 'latex') send(m.getValue('latex')) }
  m.addEventListener('input', sync)
  m.addEventListener('mode-change', () => queueMicrotask(sync))
  // 回车确定；在打 \ 命令（补全列表开着）时，回车、Esc 留给输入框自己
  let latex = false
  m.addEventListener('keydown', e => {
    latex = m.mode === 'latex'
    if (latex || e.isComposing) return
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault(); e.stopPropagation()
      if (h) return h.enter(m.getValue('latex'))
      send(m.getValue('latex'))
      if (m.closest('.sheet')) document.getElementById('sheet-ok')?.click(); else { m.blur(); ui.focusCanvas() }
    }
  }, true)
  m.addEventListener('keydown', e => { if (latex && e.key === 'Escape') e.stopPropagation() })
  return m
}
/** 打开对话框时把焦点放到第一个输入框（可视化输入框加载好以后再聚焦） */
export function focusFirst(box, sel) {
  const f = box.querySelector(sel)
  if (!f) return false
  if (f.tagName === 'MATH-FIELD') { if (f.dataset.ready) { f.focus(); f.executeCommand('selectAll') } else f.dataset.focus = '1' }
  else { f.focus(); f.select?.() }
  return true
}

function textField(r, cls = '') {
  const i = el('input', cls); i.type = r.tip === 'secret' ? 'password' : 'text'; i.value = r.v; i.placeholder = keys(r.u || ''); i.dataset.k = r.k; i.spellcheck = false; i.autocomplete = 'off'
  i.setAttribute('aria-label', plainMath(r.s))
  if (r.on) i.oninput = () => act(r.k, i.value)
  else i.onchange = () => act(r.k, i.value)
  i.onkeydown = e => { if (e.key === 'Enter' && !e.isComposing) { e.stopPropagation(); if (!r.on) act(r.k, i.value); if (i.closest('.sheet')) document.getElementById('sheet-ok')?.click(); else { i.blur(); ui.focusCanvas() } } }
  return i
}

// 悬停只改画布高亮，不提交输入框，也不经由 act 刷新属性栏。
let hoveredItem = null
function hoverItem(item) {
  if (item === hoveredItem) return
  hoveredItem = item
  call('inspectorHover', { v: item?.dataset.hover })
}
addEventListener('blur', () => hoverItem(null))

let editingKey = ''   // 刚变成输入框的那个数：选中里面的字，直接打
const makers = {
  section(r) {
    const h = el('h3', r.on ? 'fold' : '')
    if (r.on) { const b = el('button'); b.setAttribute('aria-expanded', !r.d); b.append(el('i', r.d ? 'chev' : 'chev open', '›'), el('b', '', r.s), el('span', '', r.u)); b.onclick = () => act(r.k); h.append(b) }
    else { h.append(el('span', '', r.s)); if (r.v) { const b = el('button', 'link', r.v); b.onclick = () => act(r.k); h.append(b) } }
    return h
  },
  check(r) { const d = el('label', 'chk-tool'), i = el('input'); i.type = 'checkbox'; i.checked = r.on; i.disabled = r.d; i.dataset.k = r.k; i.onchange = () => act(r.k, i.checked); d.title = r.s; d.append(i); d.insertAdjacentHTML('beforeend', ui.icon(r.u)); d.append(el('span', '', r.s)); return d },
  value(r) {
    const d = el('div', 'row value'); d.append(say('span', 'lab', r.s), el('span', 'sp'))
    if (r.d) { const v = say('span', 'val', r.v), i = el('span', 'why', 'ⓘ'); i.title = r.tip; i.setAttribute('aria-label', r.tip); i.setAttribute('role', 'img'); d.append(v, i); return d }
    const b = say('button', 'num-box', r.v), l = el('button', r.on ? 'icon lock on' : 'icon lock')
    b.title = '点一下修改'; b.setAttribute('aria-label', '修改 ' + r.tip); b.setAttribute('aria-description', r.o[0].s); b.onclick = () => { editingKey = ''; act(r.k) }
    l.title = r.on ? '已锁定，拖动时保持不变；点一下解锁' : '锁定：拖动时保持这个数'; l.setAttribute('aria-label', (r.on ? '解锁 ' : '锁定 ') + r.tip); l.onclick = () => act(r.u)
    l.innerHTML = `<svg viewBox="0 0 16 16"><rect x="3.500" y="7" width="9" height="6.500" rx="1.500"${r.on ? ' fill="currentColor"' : ''}/><path d="M5.500 7V5a2.500 2.500 0 0 1 ${r.on ? '5 0v2' : '4.900-.6'}"/></svg>`
    d.append(b, l); return d
  },
  editing(r) {
    const d = el('div', 'row value'), i = el('input'); d.append(say('span', 'lab', r.s), i); if (r.u) d.append(el('span', 'unit', r.u))
    i.type = 'text'; i.value = r.v; i.dataset.k = r.k; i.placeholder = '数或式子'; i.spellcheck = false; i.autocomplete = 'off'; i.setAttribute('aria-label', r.tip)
    i.oninput = () => act(r.k, i.value)
    i.onkeydown = e => { if (e.isComposing) return; if (e.key === 'Enter') { e.preventDefault(); act(r.o[0].k) } else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); act(r.o[1].k) } }
    if (editingKey !== r.k) { editingKey = r.k; requestAnimationFrame(() => { if (i.isConnected) { i.focus(); i.select() } }) }
    return d
  },
  chips(r) { const d = el('div', 'chips'); for (const o of r.o) { const b = el('button', o.on ? 'chip on' : 'chip', o.s); b.title = o.tip; b.setAttribute('aria-pressed', !!o.on); b.onclick = () => act(o.k); d.append(b) } return d },
  text(r) { const d = el('div', 'row'); d.append(say('span', 'lab', keys(r.s)), say('span', 'val', r.v)); return d },
  // 工作区的分栏、分组：拖动工具换组、换栏、隐藏（HTML 拖放，iPad 上也能拖）
  layout(r) {
    // 左边是分栏（一个虚线框一组，只显示图标），右边单独一栏放没用到的工具
    const L = JSON.parse(r.v), box = el('div', 'layout'), main = el('div', 'lmain'), side = el('div', 'lpool'), send = o => act(r.k, JSON.stringify(o))
    const hint = el('div', 'lhint', '悬停查看工具名称')
    const chip = (t, onDrop) => {
      const c = el('span', 'lchip'); c.draggable = true; c.title = L.titles[t] ?? t; c.setAttribute('aria-label', c.title); c.insertAdjacentHTML('beforeend', ui.icon(t, L.space))
      c.onpointerenter = () => { hint.textContent = c.title }
      c.onpointerleave = () => { hint.textContent = '悬停查看工具名称' }
      c.ondragstart = e => { e.dataTransfer.setData('text/plain', t); e.dataTransfer.effectAllowed = 'move' }
      if (onDrop) { c.ondragover = e => e.preventDefault(); c.ondrop = e => { e.preventDefault(); e.stopPropagation(); const x = e.dataTransfer.getData('text/plain'); if (x && x !== t) onDrop(x) } }
      return c
    }
    const zone = (cls, onDrop) => {
      const z = el('div', 'lzone' + (cls ? ' ' + cls : ''))
      z.ondragover = e => { e.preventDefault(); z.classList.add('over') }
      z.ondragleave = () => z.classList.remove('over')
      z.ondrop = e => { e.preventDefault(); z.classList.remove('over'); const x = e.dataTransfer.getData('text/plain'); if (x) onDrop(x) }
      return z
    }
    L.sections.forEach((sec, s) => {
      const h = el('div', 'lhead'), name = el('input'); name.type = 'text'; name.value = sec.name; name.dataset.k = r.k + '#name' + s; name.setAttribute('aria-label', '分栏名字')
      name.onchange = () => send({ op: 'rename', s, name: name.value })
      const fixed = s < L.fixedSections, standard = L.fixedSections > 0
      if (standard) name.readOnly = true
      const btn = (txt, tip, o, off) => { const b = el('button', '', txt); b.title = tip; b.disabled = !!off; b.onclick = () => send(o); return b }
      h.append(name)
      if (fixed) h.append(el('span', 'lfix', '固定'))
      else if (standard) h.append(btn('清空', '去掉自选的工具', { op: 'removeSection', s }))
      else h.append(btn('↑', '上移这一栏', { op: 'moveSection', s, d: -1 }, s === 0), btn('↓', '下移这一栏', { op: 'moveSection', s, d: 1 }, s === L.sections.length - 1),
        btn('删除', '删除这一栏（里面的工具挪到右边“未用的工具”）', { op: 'removeSection', s }))
      const groups = el('div', fixed ? 'lgroups fixed' : 'lgroups')
      sec.groups.forEach((g, gi) => {
        if (fixed) { const z = el('div', 'lzone'); for (const t of g) { const c = chip(t); c.draggable = false; z.append(c) } groups.append(z); return }
        const z = zone('', t => send({ op: 'move', t, kind: 'group', s, g: gi }))
        for (const t of g) z.append(chip(t, x => send({ op: 'move', t: x, kind: 'group', s, g: gi, before: t })))
        groups.append(z)
      })
      if (!fixed) { const n = zone('lnew', t => send({ op: 'move', t, kind: 'new', s })); n.textContent = '+'; n.title = '拖到这里另起一组'; groups.append(n) }
      main.append(h, groups)
    })
    const b = el('div', 'row btns'), add = el('button', '', '新建分栏'), reset = el('button', '', '恢复默认排列')
    add.onclick = () => send({ op: 'addSection' }); reset.disabled = !L.custom; reset.onclick = () => send({ op: 'reset' }); reset.title = '按默认的分栏、分组重新排（显示哪些工具不变）'
    b.append(...(L.fixedSections ? [] : [add]), reset); main.append(b)
    side.append(hint, el('div', 'lhead', `未用的工具（${L.pool.length}）`))
    const pool = zone('lall', t => send({ op: 'move', t, kind: 'pool' }))
    for (const t of L.pool) pool.append(chip(t, x => send({ op: 'move', t: x, kind: 'pool' })))
    side.append(pool)
    box.append(main, side)
    return box
  },
  caption(r) { return say('p', 'cap', keys(r.s)) },
  link(r) { const d = el('div', 'row btns'), a = el('a', r.on ? 'btn primary' : 'btn', r.s); a.href = r.v; a.target = '_blank'; a.rel = 'noopener'; d.append(a); return d },
  warn(r) { return el('p', 'warn', keys(r.s)) },
  latex(r) { const d = el('div', 'tex'), c = el('canvas'); d.append(c); callPaint('tex', { v: r.v, x: 18 }, c); return d },
  button(r) { const b = el('button', r.on ? 'danger' : '', keys(r.s)); b.disabled = r.d; b.title = keys(r.tip); b.onclick = () => act(r.k); const d = el('div', 'row btns'); d.append(b); return d },
  buttons(r) { const d = el('div', 'row btns'); if (r.s) d.append(say('span', 'lab', r.s)); for (const o of r.o) { const b = el('button', o.s.startsWith('删除') ? 'danger' : '', keys(o.s)); b.onclick = () => act(o.k); d.append(b) } return d },
  menu(r) {
    const d = el('div', 'row'), s = el('select')
    s.setAttribute('aria-label', r.s)
    s.append(new Option(r.s, ''))
    for (const o of r.o) s.append(new Option(o.s, o.k))
    // 菜单可能改写输入框。先转移焦点，否则 renderRows 会保留输入框里的旧值。
    s.onchange = () => { if (s.value) { s.focus(); act(s.value) } }
    d.append(s)
    return d
  },
  toggle(r) { const d = el('label', 'row tog'), i = el('input'); i.type = 'checkbox'; i.checked = r.on; i.disabled = r.d; i.dataset.k = r.k; i.onchange = () => act(r.k, i.checked); d.title = keys(r.tip); d.append(say('span', 'lab', keys(r.s)), i); return d },
  number(r) {
    const d = el('div', 'row num'), s = el('input'), t = el('input'); s.type = 'range'; s.min = r.lo; s.max = r.hi; s.step = r.st; s.value = r.v; s.dataset.k = r.k + '~'
    s.setAttribute('aria-label', plainMath(r.s))
    if (r.u === 'mm' || r.u === 'px') t.style.width = '72px'
    t.type = 'text'; t.value = r.v; t.dataset.k = r.k; t.setAttribute('aria-label', plainMath(r.s)); s.oninput = () => { t.value = +(+s.value).toFixed(4); act(r.k, s.value) }; t.onchange = () => act(r.k, t.value.replace(r.u, ''))
    t.onkeydown = e => { if (e.key === 'Enter') { e.stopPropagation(); t.blur() } }
    d.append(say('span', 'lab', r.s), s, t); if (r.u) d.append(el('span', 'unit', r.u)); return d
  },
  field(r) { const d = el('div', 'row'); d.append(say('span', 'lab', r.s), textField(r)); return d },
  fields(r) { const d = el('div', 'row fields'); for (const o of r.o) d.append(say('span', 'lab', o.s), textField(o)); return d },
  picker(r) {
    const d = el('div', 'row'); if (r.s) d.append(say('span', 'lab', keys(r.s)))
    if (r.on) { const g = el('div', 'seg'); r.o.forEach((o, i) => { const b = say('button', String(i) === r.v ? 'on' : '', keys(o.s)); b.onclick = () => act(r.k, i); g.append(b) }); d.append(g) }
    else { const s = el('select'); s.dataset.k = r.k; s.setAttribute('aria-label', plainMath(r.s)); r.o.forEach((o, i) => s.append(new Option(plainMath(o.s), i))); s.value = r.v; s.onchange = () => act(r.k, s.value); d.append(s) }
    return d
  },
  color(r) {
    const d = el('div', 'row'), b = el('button', 'swatch'); b.style.setProperty('--c', r.v); b.style.setProperty('--a', r.lo); b.setAttribute('aria-label', plainMath(r.s))
    b.onclick = () => colorPopup(b, r); d.append(say('span', 'lab', r.s), b); return d
  },
  swatches(r) {
    const d = el('div', 'row swatches')
    r.o.forEach((o, i) => {
      const b = el('button', o.v === r.v ? 'sw on' : 'sw'); b.style.background = o.v; b.title = o.s; b.setAttribute('aria-label', o.s)
      b.onclick = () => act(r.k, i); d.append(b)
    })
    return d
  },
  measure(r) {
    const d = el('div', 'row mea'); d.append(say('span', 'lab', r.s))
    if (r.u) { const c = el('canvas'); callPaint('tex', { v: r.u, x: 16 }, c); d.append(c) }
    d.append(el('span', r.u ? 'val dim' : 'val', r.v))
    const b = r.tip ? el('button', '', r.tip) : el('button', 'icon', '＋')
    b.title = r.tip ? '放一个会随图形实时更新的文本' : '在画布上添加会实时更新的数值'
    b.onclick = () => act(r.k); d.append(b); return d
  },
  item(r) {
    const d = el('button', r.on ? 'item on' : 'item')
    d.append(el('b', '', r.s), say('span', '', r.v))
    if (r.u) {
      d.dataset.hover = r.u; d.dataset.k = r.k
      d.onmouseenter = () => hoverItem(d)
      d.onmouseleave = () => { if (hoveredItem === d) hoverItem(null) }
    }
    d.onclick = () => { hoverItem(null); act(r.k) }
    return d
  },
  area(r) { const t = el('textarea'); t.value = r.v; t.rows = r.lo; t.placeholder = r.u; t.dataset.k = r.k; t.spellcheck = false; t.setAttribute('aria-label', 'LaTeX'); t.oninput = () => act(r.k, t.value); t.onkeydown = e => { if (e.key === 'Enter' && !e.isComposing && (e.metaKey || e.ctrlKey || r.on && !e.shiftKey)) { e.preventDefault(); e.stopPropagation(); document.getElementById('sheet-ok')?.click() } }; return t },
  keys(r) { const d = el('div', 'keys'); for (const o of r.o) { const b = el('button', '', o.s); b.title = o.tip || o.v.replace('#', 'x'); b.tabIndex = -1; b.onmousedown = e => e.preventDefault(); b.onclick = () => insertTemplate(o.v, o.u); d.append(b) } return d },
  math(r) { const m = mathField(r); if (!r.s) return m; const d = el('div', 'row'); d.append(say('span', 'lab', r.s), m); return d },
  code(r) { return el('pre', 'code', r.v) },
  figure(r) { const d = el('div', r.v === 'surface' ? 'figure half' : 'figure'), c = el('canvas'); d.append(c); callPaint('thumb', { v: r.v, x: 480, y: 320 }, c, 480, 320); return d },
  figures(r) { const d = el('div', 'figures'); for (const v of r.v.split('\n')) { const f = el('div', 'figure'), c = el('canvas'); f.append(c); callPaint('thumb', { v, x: 440, y: 280 }, c, 440, 280); d.append(f) } return d },
  card(r) {
    const d = el('div', 'card' + (r.st ? ' look' : '') + (r.hi ? ' on' : '')), b = el('button', 'thumb'), c = el('canvas'); b.append(c)
    const [tip, badge] = r.st ? r.u.split('\n') : [`插入“${r.s}”`, r.u]; b.title = tip; if (r.st) { b.setAttribute('aria-label', r.s); b.setAttribute('aria-pressed', !!r.hi) }
    b.onclick = () => act(r.k); d.append(b)
    const key = r.v + ':' + r.lo; if (thumbs.has(key)) { c.replaceWith(clone(thumbs.get(key))) } else { const [w, h] = r.st ? [120, 80] : [330, 220]; callPaint('thumb', { v: r.v, x: w, y: h }, c, w, h); thumbs.set(key, c) }
    if (r.tip) { const s = el('button', r.on ? 'star on' : 'star', r.on ? '★' : '☆'); s.title = r.on ? '取消收藏' : '收藏'; s.setAttribute('aria-label', s.title); s.onclick = () => act(r.tip); d.append(s) }
    if (r.o?.length) {
      const conv = l => l.map(o => ({ t: o.s, sep: o.t === 'sep', off: o.d, sub: o.o ? conv(o.o) : null, run: () => act(o.k) }))
      const m = el('button', 'more', '⋯'); m.title = r.st ? '更多' : '收藏、编辑、移动分类、重命名、删除…'; m.setAttribute('aria-label', m.title)
      m.onclick = () => { const q = m.getBoundingClientRect(); popupMenu(q.left, q.bottom + 2, conv(r.o)) }
      d.oncontextmenu = e => { e.preventDefault(); popupMenu(e.clientX, e.clientY, conv(r.o)) }
      d.append(m)
    }
    if (r.s || badge) { const n = el('div', 'cname'); n.append(el('span', '', r.s)); if (badge) n.append(el('i', '', badge)); d.append(n) }
    return d
  },
  shortcut(r) {
    const d = el('div', 'row sc'), b = el('button', 'kbd', keys(r.v)); d.insertAdjacentHTML('beforeend', r.u ? ui.icon(r.u, false) : '<svg></svg>'); d.append(say('span', 'lab', r.s), el('span', 'sp'))
    if (r.on) { const u = el('button', 'icon', '↩'); u.title = keys(r.tip); u.setAttribute('aria-label', u.title); u.onclick = () => ui.assign(r.k); d.append(u) }
    b.setAttribute('aria-label', r.s + ' 的快捷键'); b.onclick = () => ui.record(r.k, b); d.append(b)
    const x = el('button', 'icon clr', '✕'); x.title = '清除快捷键'; x.setAttribute('aria-label', x.title); x.style.visibility = r.d ? 'hidden' : ''; x.onclick = () => ui.assign(r.k, ''); d.append(x); return d
  },
}
const thumbs = new Map()
export const resetThumbs = () => thumbs.clear()
const clone = c => { const n = el('canvas'); n.width = c.width; n.height = c.height; n.style.cssText = c.style.cssText; n.getContext('2d').drawImage(c, 0, 0); return n }

const shown = new WeakMap()
const rowData = new WeakMap()
function makeRow(r) {
  const node = makers[r.t](r)
  rowData.set(node, r)
  return node
}
/** 更新一块面板；正在编辑、拖动的控件保留原样 */
// 鼠标在某个面板里按着时先不重建它：动画时属性栏每帧都在变，重建会让按下和松开落在新旧两个按钮上，
// “暂停动画”这类按钮就点不中；滑块也会被拖断。松开后（点击处理完）再补上最新的内容
let pressedBox = null
const waiting = new Map()
addEventListener('pointerdown', e => { pressedBox = [...waiting.keys(), ...shownBoxes].find(b => b.contains(e.target)) ?? null }, true)
const release = () => {
  if (!pressedBox) return
  setTimeout(() => { pressedBox = null; for (const [b, r] of [...waiting]) { waiting.delete(b); renderRows(b, r) } syncKeypad() }, 0)
}
addEventListener('pointerup', release, true); addEventListener('pointercancel', release, true)
const shownBoxes = new Set()

export function renderRows(box, rows) {
  shownBoxes.add(box)
  if (pressedBox === box) { waiting.set(box, rows); return }
  const sig = JSON.stringify(rows)
  if (shown.get(box) === sig) return
  shown.set(box, sig)
  const f = document.activeElement, keep = f && box.contains(f) && f.dataset.k && f.matches('input:not([type=checkbox]),textarea,math-field') ? f : null
  const frag = document.createDocumentFragment()
  let group = null
  for (const r of rows) {
    if (r.t === 'section') { if (r.s) frag.append(makers.section(r)); group = el('div', 'group'); frag.append(group); continue }
    if (!group) { group = el('div', 'group'); frag.append(group) }
    if (r.t === 'check') { let g = group.lastElementChild; if (!g?.classList.contains('checks')) { g = el('div', 'checks'); group.append(g) } g.append(makers.check(r)) }
    else if (r.t === 'card') { let g = group.lastElementChild; if (!g?.classList.contains('cards')) { g = el('div', 'cards'); group.append(g) } g.append(makers.card(r)) }
    else group.append(makeRow(r))
  }
  for (const g of frag.querySelectorAll('.group:empty')) g.remove()
  const top = box.scrollTop
  // 动画等仍可能刷新属性栏。指针下的父、子对象没换时，原地更新说明文字，避免重新触发移入。
  const pointed = hoveredItem && box.contains(hoveredItem) ? hoveredItem : null
  const next = pointed && frag.querySelector(`[data-hover="${pointed.dataset.hover}"][data-k="${CSS.escape(pointed.dataset.k)}"]`)
  if (next) pointed.lastElementChild.textContent = next.lastElementChild.textContent
  const fixed = keep || (next && pointed)
  if (!fixed || !morph(box, frag, fixed)) box.replaceChildren(frag)
  box.scrollTop = top
  if (hoveredItem && !hoveredItem.isConnected) hoverItem(null)
}
/** 把 to 的内容换进 from，但 keep 这个控件原地不动（拆下来会丢焦点、断拖动） */
function morph(from, to, keep) {
  const oldK = [...from.childNodes].find(n => n === keep || n.contains(keep))
  const newK = [...to.childNodes].find(n => n.dataset?.k === keep.dataset.k || n.querySelector?.(`[data-k="${CSS.escape(keep.dataset.k)}"]`))
  if (!oldK || !newK) return false
  if (oldK !== keep && newK.childNodes.length && !morph(oldK, newK, keep)) return false
  // 输入公式时，保留同一组里没变的行。参数方程、分段函数有多个 MathLive，反复挂载会先显示空框。
  if (keep.tagName === 'MATH-FIELD' && from.classList.contains('group')) {
    if (rowData.has(newK)) rowData.set(oldK, rowData.get(newK))
    function patch(before, after, anchor) {
      after.forEach((n, i) => {
        const prev = before[i]
        if (!prev) from.insertBefore(n, anchor)
        else if (!rowData.has(n) || JSON.stringify(rowData.get(prev)) !== JSON.stringify(rowData.get(n))) prev.replaceWith(n)
      })
      for (const n of before.slice(after.length)) n.remove()
    }
    const a = [...from.children], b = [...to.children], i = a.indexOf(oldK), j = b.indexOf(newK)
    patch(a.slice(0, i), b.slice(0, j), oldK)
    patch(a.slice(i + 1), b.slice(j + 1), null)
    return true
  }
  while (from.firstChild !== oldK) from.firstChild.remove()
  while (oldK.nextSibling) oldK.nextSibling.remove()
  const kids = [...to.childNodes], i = kids.indexOf(newK)
  for (const k of kids.slice(0, i)) from.insertBefore(k, oldK)
  for (const k of kids.slice(i + 1)) from.append(k)
  return true
}

// ---------- 弹出菜单 ----------
let openMenus = []
export function closeMenus() { for (const m of openMenus) { m.remove(); m.owner?.classList.remove('open') } openMenus = [] }
// ui.pressClosed：这一下按下去收起的菜单（再点一次弹出它的按钮时，只收起、不重新弹出）
addEventListener('pointerdown', e => { ui.pressClosed = null; if (!e.target.closest('.menu')) { ui.pressClosed = openMenus[0] || null; closeMenus() } }, true)
addEventListener('blur', closeMenus)
/** owner：从哪个按钮弹出来的，开着时它亮着 */
export function popupMenu(x, y, items, depth = 0, owner = null) {
  if (!depth) closeMenus()
  while (openMenus.length > depth) openMenus.pop().remove()
  const m = el('div', 'menu'); m.owner = owner; owner?.classList.add('open'); m.setAttribute('role', 'menu')
  for (const it of items) {
    if (it.sep) { m.append(el('hr')); continue }
    const b = el('button'); b.setAttribute('role', 'menuitem'); b.disabled = !!it.off
    if (it.i) { const s = el('span', 'mi'); s.innerHTML = it.i; b.append(s) } else b.append(el('span', 'chk', it.on ? '✓' : '')); if (it.c) { const s = el('span', 'dot'); s.style.background = it.c; b.append(s) }
    b.append(el('span', 'mt', keys(it.t))); if (it.k) b.append(el('span', 'mk', keys(it.k))); if (it.sub) b.append(el('span', 'mk', '›'))
    if (it.sub) { const open = () => { const r = b.getBoundingClientRect(); popupMenu(r.right - 4, r.top - 5, it.sub, depth + 1) }; b.onmouseenter = open; b.onclick = open }
    else { b.onmouseenter = () => { while (openMenus.length > depth + 1) openMenus.pop().remove() }; b.onclick = () => { closeMenus(); it.run?.(); ui.changed() } }
    m.append(b)
  }
  document.body.append(m); openMenus.push(m)
  const r = m.getBoundingClientRect()
  if (x + r.width > innerWidth - 6) x = depth ? Math.max(6, x - r.width * 2 + 8) : innerWidth - r.width - 6
  m.style.left = Math.max(6, x) + 'px'; m.style.top = Math.max(6, Math.min(y, innerHeight - r.height - 6)) + 'px'
  return m
}

// ---------- 取色器 ----------
const hsv2rgb = ({ h, s, v }) => [5, 3, 1].map(n => { const k = (n + h * 6) % 6; return Math.round(255 * (v - v * s * Math.max(0, Math.min(k, 4 - k, 1)))) })
const hexOf = c => '#' + hsv2rgb(c).map(x => x.toString(16).padStart(2, '0')).join('').toUpperCase()
/** 灰色没有色相、黑色没有饱和度：沿用原来的，拖动时滑块不跳 */
function toHSV(hex, keep) {
  const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255), m = Math.max(r, g, b), d = m - Math.min(r, g, b)
  return { v: m, s: m ? d / m : keep.s, h: d < 1e-9 ? keep.h : ((m === r ? (g - b) / d : m === g ? (b - r) / d + 2 : (r - g) / d + 4) / 6 + 1) % 1 }
}
function colorPopup(b, r) {
  const p = b.getBoundingClientRect(), m = popupMenu(p.left - 200, p.bottom + 4, [])
  m.classList.add('colors')
  let alpha = r.lo, c = toHSV(r.v, { h: 0, s: 0, v: 0 })
  /** 拖动区：f 收到 0…1 的位置，拖出边界停在边上 */
  const drag = (cls, label, f) => {
    const a = el('div', cls), k = el('i'); a.append(k); a.setAttribute('aria-label', label)
    const go = e => { const q = a.getBoundingClientRect(), u = v => Math.min(1, Math.max(0, v)); f(u((e.clientX - q.left) / q.width), u((e.clientY - q.top) / q.height)); update(); send() }
    a.onpointerdown = e => { a.setPointerCapture(e.pointerId); go(e) }; a.onpointermove = e => { if (a.hasPointerCapture(e.pointerId)) go(e) }
    return a
  }
  const sv = drag('sv', '饱和度和亮度', (x, y) => { c.s = x; c.v = 1 - y }), hue = drag('strip hue', '色相', x => { c.h = x })
  const al = r.on && drag('strip al', '不透明度', x => { alpha = Math.round(x * 100) / 100 })
  const hex = el('input'), g = el('div', 'palette'), row = el('div', 'row'), sw = el('span', 'swatch')
  const send = () => act(r.k, hexOf(c) + ',' + alpha), set = h => { c = toHSV(h, c); update(); send() }
  function update() {
    const h = hexOf(c); sv.style.setProperty('--h', hexOf({ h: c.h, s: 1, v: 1 })); sv.firstChild.style.cssText = `left:${c.s * 100}%;top:${(1 - c.v) * 100}%`
    hue.firstChild.style.left = c.h * 100 + '%'; if (al) { al.style.setProperty('--c', h); al.firstChild.style.left = alpha * 100 + '%' }
    if (document.activeElement !== hex) hex.value = h.slice(1); sw.style.setProperty('--c', h); sw.style.setProperty('--a', alpha)
  }
  for (const o of r.o) { const s = el('button', 'swatch'); s.style.setProperty('--c', o.v); s.title = o.v; s.onclick = () => set(o.v); g.append(s) }
  hex.type = 'text'; hex.className = 'hex'; hex.setAttribute('aria-label', '颜色代码'); hex.oninput = () => { const t = hex.value.replace('#', ''); if (/^[0-9a-f]{6}$/i.test(t)) set('#' + t); else if (/^[0-9a-f]{3}$/i.test(t)) set('#' + t.replace(/./g, '$&$&')) }
  row.append(say('span', 'lab', '#'), hex, el('span', 'sp'))
  if (window.EyeDropper) { const e = el('button', 'icon', '取色'); e.title = '从屏幕上取色'; e.onclick = () => new EyeDropper().open().then(x => set(x.sRGBHex.toUpperCase()), () => {}); row.append(e) }
  row.append(sw); m.append(sv, hue, ...(al ? [al] : []), g, row); update()
  const q = m.getBoundingClientRect(); m.style.top = Math.max(6, Math.min(p.bottom + 4, innerHeight - q.height - 6)) + 'px'; m.style.left = Math.max(6, Math.min(p.right - q.width, innerWidth - q.width - 6)) + 'px'
}
