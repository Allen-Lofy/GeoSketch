// 公式小键盘：可视化输入框右边的键盘图标打开（触屏上点进输入框就打开）。
// 代替 MathLive 自带的那个：放在输入框所在的面板里，不盖住别的东西，按键是高中常用的

const coarse = matchMedia('(pointer: coarse)').matches
const num = s => ({ s, put: s })
const tex = (t, put, tip = '') => ({ t, put, tip })
const cmd = (s, run, tip, cls = '') => ({ s, run, tip, cls })
const icon = d => ({ d })
const B = '{\\color{#808}\\square}'   // 空位，换成强调色（见 label）
const fn = (name, tip) => tex('\\' + name, `\\${name}\\left(#0\\right)`, tip)

const letter = (...a) => a.map(c => tex(c, c.length > 1 ? c + ' ' : c))
const wrap = (l, r, tip) => tex(`${l}${B}${r}`, `\\left${l}#0\\right${r}`, tip)

const digits = [num('7'), num('8'), num('9'), tex(`\\tfrac{${B}}{${B}}`, '\\frac{#@}{#?}', '分式（也可以打 /）'), num('4'), num('5'), num('6'), { s: '×', put: '\\times ' },
  num('1'), num('2'), num('3'), { s: '−', put: '-' }, num('0'), num('.'), num('='), num('+')]
const square = tex(`${B}^2`, '#@^{2}', '平方'), power = tex(`${B}^n`, '#@^{#?}', '乘方（也可以打 ^）'), root = tex(`\\sqrt{${B}}`, '\\sqrt{#0}', '平方根'), nthRoot = tex(`\\sqrt[n]{${B}}`, '\\sqrt[#?]{#0}', 'n 次方根')
const sub = tex('a_n', '#@_{#?}', '下标（也可以打 _）'), expo = tex(`e^${B}`, 'e^{#0}', 'e 的幂'), log = tex('\\log_a', '\\log_{#?}\\left(#0\\right)', '以 a 为底的对数'), e = tex('e', 'e', '自然常数')
const trig = [fn('sin', '正弦'), fn('cos', '余弦'), fn('tan', '正切')], arc = [fn('arcsin', '反正弦'), fn('arccos', '反余弦'), fn('arctan', '反正切')]
const ln = fn('ln', '自然对数'), lg = fn('lg', '以 10 为底的对数'), abs = wrap('|', '|', '绝对值')
const integral = tex('\\int_a^b', '\\int_{#?}^{#?}#?\\,\\mathrm{d}t', '定积分（积分变量 t）')
const sign = (t, tip) => tex(t, t + ' ', tip)
const sets = {
  // 画曲线：只放内核会算的
  curve: {
    letters: letter('x', 'y', 't', '\\theta', 'a', 'b', 'n', '\\pi'),
    pages: [
      ['常用', [num('('), num(')'), abs, num(','), square, power, root, nthRoot, ...trig, expo, ln, lg, log, e, sub, tex(`\\lfloor ${B}\\rfloor`, '\\lfloor #0\\rfloor ', '向下取整'), ...letter('r', 'k')]],
      ['更多函数', [...arc, fn('cot', '余切'), fn('sec', '正割'), fn('csc', '余割'), tex('\\sin^2', '\\sin^{2}\\left(#0\\right)', '正弦的平方'), tex('\\cos^2', '\\cos^{2}\\left(#0\\right)', '余弦的平方'),
        fn('sinh', '双曲正弦'), fn('cosh', '双曲余弦'), fn('tanh', '双曲正切'), integral, tex(`${B}^3`, '#@^{3}', '立方'), tex(`${B}^{-1}`, '#@^{-1}', '负一次方'), tex('\\bmod', '\\bmod ', '取模：x mod 3'), tex(`\\lceil ${B}\\rceil`, '\\lceil #0\\rceil ', '向上取整'),
        tex(`\\{${B}\\}`, '\\{#0\\}', '小数部分 x − ⌊x⌋'), tex('\\operatorname{sgn}', '\\operatorname{sgn}\\left(#0\\right)', '符号函数'), tex('\\max', '\\max\\left(#0,#?\\right)', '较大的一个'), tex('\\min', '\\min\\left(#0,#?\\right)', '较小的一个')]],
      ['字母', letter('\\alpha', '\\beta', '\\gamma', '\\delta', '\\lambda', '\\mu', '\\varphi', '\\omega', '\\rho', '\\sigma', '\\tau', 'c', 'd', 'h', 'm', 'p', 'q', 's', 'u', 'v')],
    ],
  },
  // 写标注、文本：几何、集合、逻辑
  text: {
    letters: letter('x', 'y', '\\theta', '\\pi', 'A', 'B', 'C', 'D'),
    pages: [
      ['常用', [num('('), num(')'), abs, num(','), square, power, root, nthRoot, sub, tex(`\\vec{${B}}`, '\\vec{#0}', '向量'), tex(`\\overline{${B}}`, '\\overline{#0}', '上划线'), tex('{}^\\circ', '^{\\circ}', '度'),
        sign('\\angle', '角'), sign('\\triangle', '三角形'), sign('\\perp', '垂直'), sign('\\parallel', '平行'), sign('\\le', '小于等于'), sign('\\ge', '大于等于'), sign('\\ne', '不等于'), sign('\\pm', '正负')]],
      ['函数', [...trig, expo, ln, lg, log, e, ...arc, sign('\\infty', '无穷大'), integral, tex('\\sum', '\\sum_{#?}^{#?}', '求和'), tex('\\lim', '\\lim_{#?\\to #?}', '极限'), tex("f'", "'", '导数的一撇'),
        wrap('[', ']', '方括号、闭区间'), tex(`\\{${B}\\}`, '\\left\\{#0\\right\\}', '花括号、集合'), sign('<', '小于'), sign('>', '大于')]],
      ['几何、集合', [sign('\\cong', '全等'), sign('\\sim', '相似'), sign('\\odot', '圆'), sign('\\approx', '约等于'), sign('\\in', '属于'), sign('\\notin', '不属于'), sign('\\subseteq', '包含于'), sign('\\subsetneqq', '真包含于'),
        sign('\\cap', '交集'), sign('\\cup', '并集'), sign('\\complement', '补集'), sign('\\varnothing', '空集'), sign('\\because', '因为'), sign('\\therefore', '所以'), sign('\\Rightarrow', '推出'), sign('\\Leftrightarrow', '等价于'),
        sign('\\to', '箭头'), sign('\\cdot', '点乘'), tex('\\mathbb{R}', '\\mathbb{R}', '实数集'), sign('\\cdots', '省略号')]],
      ['字母', letter('\\alpha', '\\beta', '\\gamma', '\\lambda', '\\varphi', '\\omega', 'a', 'b', 'c', 'm', 'n', 'r', 't', 'E', 'F', 'M', 'N', 'O', 'P', 'S')],
    ],
  },
}
const editing = close => [cmd(icon('M8 5h10.5v12H8l-5-6zM11 8.5l4.5 5m0-5-4.5 5'), 'deleteBackward', '退格', 'w2 rep'), cmd(icon('M13.5 5.5 8 11l5.5 5.5'), 'moveToPreviousChar', '光标左移', 'rep'), cmd(icon('M8.5 5.5 14 11l-5.5 5.5'), 'moveToNextChar', '光标右移', 'rep'),
  cmd('清空', 'deleteAll', '清空输入框', 'w2'), cmd('收起', close, '收起键盘（Esc）', 'w2')]

function label(b, k) {
  if (k.s?.d) { b.innerHTML = `<svg class="ic" viewBox="0 0 22 22" aria-hidden="true"><path d="${k.s.d}"/></svg>`; return }
  if (!k.t) { b.textContent = k.s; return }
  const svg = window.MathJax?.tex2svg?.(k.t, { display: false, em: 16, ex: 8 }).querySelector('svg')
  if (!svg) { b.textContent = k.t.replace(/[\\{}]/g, ''); return }
  for (const a of ['width', 'height']) svg.style[a] = (parseFloat(svg.getAttribute(a)) / 2 * 1.02).toFixed(3) + 'em'
  svg.style.verticalAlign = ''; svg.setAttribute('aria-hidden', 'true')
  for (const e of svg.querySelectorAll('[fill="#808"]')) { e.setAttribute('class', 'slot'); e.removeAttribute('fill'); e.removeAttribute('stroke') }
  b.append(svg)
}

let pad = null, field = null, home = null
const onScreen = e => !!e?.isConnected && e.getClientRects().length > 0
export const keypadShown = () => !!pad

function press(k) {
  if (!onScreen(field)) return hideKeypad()
  if (typeof k.run === 'function') return k.run()
  field.focus()
  if (k.run) field.executeCommand(k.run)
  else field.insert(k.put, { insertionMode: 'replaceSelection', selectionMode: /#[0?@]/.test(k.put) && /#[0?]/.test(k.put) ? 'placeholder' : 'after', format: 'latex' })
  field.dispatchEvent(new Event('input', { bubbles: true }))
}

function key(k) {
  const b = document.createElement('button')
  b.type = 'button'; b.tabIndex = -1; b.className = k.cls || ''; if (k.run) b.classList.add('ed')
  if (k.tip) b.title = k.tip
  b.setAttribute('aria-label', k.tip || k.s || k.put.replace('\\', '').trim())
  label(b, k)
  // 按下不抢输入框的焦点；退格、左右键按住连发
  let wait = 0
  const stop = () => { clearTimeout(wait); wait = 0 }
  b.addEventListener('mousedown', e => e.preventDefault())
  b.addEventListener('pointerdown', e => {
    if (e.button) return
    e.preventDefault()
    if (!b.classList.contains('rep')) return
    const again = () => { press(k); wait = setTimeout(again, 60) }
    press(k); wait = setTimeout(again, 400)
  })
  for (const n of ['pointerup', 'pointerleave', 'pointercancel']) b.addEventListener(n, stop)
  b.onclick = e => { if (!b.classList.contains('rep') || !e.detail) press(k) }
  return b
}

const lastPage = { curve: 0, text: 0 }   // 下次打开还在上次那页
/** 符号区：上下几页，滚轮、手指滑动或右边的箭头翻页 */
function pager(kind) {
  const { pages } = sets[kind], view = box('kf', pages.map(([name, ks]) => { const p = box('kpage', ks.map(key)); p.setAttribute('role', 'group'); p.setAttribute('aria-label', name); return p }))
  const rail = box('kr'), dots = box('dots', pages.map(() => document.createElement('i')))
  const now = () => Math.round(view.scrollTop / Math.max(1, view.clientHeight + gap()))
  const gap = () => parseFloat(getComputedStyle(view).rowGap) || 0
  const go = (i, behavior = 'smooth') => view.scrollTo({ top: i * (view.clientHeight + gap()), behavior })
  const arrow = (d, step) => {
    const b = document.createElement('button'); b.type = 'button'; b.tabIndex = -1; b.className = 'ar'
    b.innerHTML = `<svg class="ic" viewBox="0 0 22 22" aria-hidden="true"><path d="${d}"/></svg>`
    b.addEventListener('mousedown', e => e.preventDefault()); b.addEventListener('pointerdown', e => e.preventDefault())
    b.onclick = () => go(lastPage[kind] = Math.min(pages.length - 1, Math.max(0, lastPage[kind] + step)))
    return b
  }
  const up = arrow('M5.5 13.5 11 8l5.5 5.5', -1), down = arrow('M5.5 8.5 11 14l5.5-5.5', 1)
  rail.append(up, dots, down)
  const mark = () => {
    const i = lastPage[kind]
    for (const [j, d] of [...dots.children].entries()) d.classList.toggle('on', j === i)
    up.disabled = i === 0; down.disabled = i === pages.length - 1
    up.title = i ? '上一页：' + pages[i - 1][0] : '已经是第一页'; down.title = i < pages.length - 1 ? '下一页：' + pages[i + 1][0] : '已经是最后一页'
    up.setAttribute('aria-label', up.title); down.setAttribute('aria-label', down.title)
  }
  let settle = 0
  view.addEventListener('scroll', () => { clearTimeout(settle); settle = setTimeout(() => { if (view.clientHeight) { lastPage[kind] = Math.min(pages.length - 1, now()); mark() } }, 90) })
  for (const b of [up, down]) b.addEventListener('click', mark)
  mark()
  return { view, rail, restore: () => go(lastPage[kind], 'instant') }
}
function box(cls, kids = []) { const d = document.createElement('div'); d.className = cls; d.append(...kids); return d }

let restorePage = () => {}
function build(kind) {
  const p = box('keypad' + (coarse ? ' touch' : '')); p.setAttribute('role', 'group'); p.setAttribute('aria-label', '公式键盘')
  const { view, rail, restore } = pager(kind)
  restorePage = restore
  p.append(box('kp', [box('kl', sets[kind].letters.map(key)), box('kd', digits.map(key)), view, rail, box('ke', editing(hideKeypad).map(key))]))
  return p
}

/** 曲线面板够宽时，键盘放在输入区右边，整个面板不变高，画面不变小；别的地方放在下面 */
const watch = new ResizeObserver(() => arrange())
function arrange() {
  if (!pad) return
  const w = home.clientWidth, side = home.id === 'curve' && w >= 600 && !home.classList.contains('parked'), was = pad.className
  home.classList.toggle('kp-side', side); home.classList.toggle('kp-tight', side && w < 860)
  pad.classList.toggle('wide', !side && w >= 560)
  if (was !== pad.className || !pad.dataset.placed) { pad.dataset.placed = '1'; restorePage() }
}

export function showKeypad(f) {
  const h = f?.closest('#curve,.sheet,#side')
  if (!h) return
  field = f
  if (pad && home === h) return
  hideKeypad()
  const tall = h.offsetHeight
  field = f; home = h; pad = build(h.id === 'curve' ? 'curve' : 'text')
  h.classList.add('has-keypad')
  if (h.id === 'curve') h.style.minHeight = Math.min(tall, 340) + 'px'   // 打开前后一样高，画面不跳
  const foot = h.querySelector(':scope>.foot')
  if (foot) foot.before(pad); else h.append(pad)
  arrange(); watch.observe(h)
  requestAnimationFrame(() => field?.scrollIntoView({ block: 'nearest' }))
}
export function hideKeypad() {
  if (!pad) return
  watch.disconnect(); home.classList.remove('has-keypad', 'kp-side', 'kp-tight'); home.style.minHeight = ''; pad.remove(); pad = field = home = null
}
/** 输入框换了一个（切换曲线类型），键盘接着给新的用；面板关了，键盘跟着收起 */
export function syncKeypad() {
  if (!pad || onScreen(field)) return
  const next = onScreen(home) && home.querySelector('math-field')
  if (!next) return hideKeypad()
  field = next
  if (next.dataset.ready) next.focus(); else next.dataset.focus = '1'
}

/** MathLive 加载好以后调用一次：输入框里的键盘图标改成开关这个键盘 */
export function setupKeypad() {
  let last = null
  const mathField = e => e.composedPath().find(n => n.tagName === 'MATH-FIELD')
  window.mathVirtualKeyboard.addEventListener('before-virtual-keyboard-toggle', e => {
    if (!e.detail.visible) return
    e.preventDefault()
    if (pad && field === last) hideKeypad(); else if (onScreen(last)) { showKeypad(last); last.focus() }
  })
  addEventListener('focusin', e => {
    const f = mathField(e)
    if (f) { last = f; if (pad) showKeypad(f); else if (coarse) showKeypad(f) }
    else if (e.target.matches?.('input[type=text],textarea')) hideKeypad()
  })
  addEventListener('pointerdown', e => {
    last = mathField(e) ?? last
    if (pad && !home.contains(e.target) && !e.target.closest?.('[id^=mathlive-]')) hideKeypad()
  }, true)
  addEventListener('keydown', e => {
    if (e.key !== 'Escape' || !pad || field?.mode === 'latex' || document.querySelector('.menu')) return
    e.preventDefault(); e.stopImmediatePropagation(); hideKeypad()   // 第一下 Esc 只收键盘，再按才取消
  }, true)
}
