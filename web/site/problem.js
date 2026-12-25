// 题目栏：画板左边放题目，公式写在 $…$ 里。文字存在画板里（Sketch.problem），这里只管显示、改字和从 Word 导入
import { call } from './host.js'
import { el, splitMath, texNode, ui } from './ui.js'

const $ = id => document.getElementById(id)
const store = (k, v) => { try { if (v === undefined) return localStorage.getItem(k); localStorage.setItem(k, v) } catch { return null } }
let size = +(store('geosketch-problem-size') || 18), editing = false, shown = null, timer = 0, host = {}

/** 一段题目：文字和公式。单独一行的公式居中 */
export function problemText(text) {
  const f = document.createDocumentFragment()
  const parts = splitMath(text)
  for (const [i, p] of parts.entries()) {
    if (p.t !== undefined) { if (p.t) f.append(p.t.replaceAll('\\$', '$')); continue }
    const n = texNode(p.tex, p.block)
    if (p.block) { const d = el('span', 'ai-tex'); d.append(n); f.append(d); continue }
    // 公式后面的标点跟着公式走，不单独落到下一行
    const next = parts[i + 1], mark = next?.t?.match(/^[，。、；：！？）」』”,.;:!?)]+/)?.[0]
    if (!mark) { f.append(n); continue }
    const s = el('span', 'nobr'); s.append(n, mark); f.append(s)
    next.t = next.t.slice(mark.length)
  }
  return f
}

export function drawProblem(state) {
  $('problem').hidden = !state.showProblem
  $('b-problem').hidden = !state.problemOn
  $('b-problem').classList.toggle('on', !!state.showProblem)
  if (!state.showProblem) { if (editing) finish(); return }
  if (editing) return
  const t = state.problem ?? '', key = size + '|' + state.is3D + '|' + t
  if (key === shown) return
  shown = key
  const body = $('problem-body')
  body.style.fontSize = size + 'px'
  $('problem-less').disabled = size <= 12; $('problem-more').disabled = size >= 44
  if (t) {
    body.replaceChildren(...t.split('\n').filter(l => l.trim()).map(l => { const p = el('p'); p.append(problemText(l)); return p }))
    return
  }
  const d = el('div', 'problem-empty'), write = el('button', '', '写题目')
  write.onclick = edit
  d.append(el('p', '', '把题目放在图旁边，讲课时一起看。题目和画板存在同一个文件里。'), write)
  if (!state.is3D) { const w = el('button', '', '从 Word 导入…'); w.title = '每道题一个标签页，题里的图放到画板上'; w.onclick = host.pickWord; d.append(w) }
  body.replaceChildren(d)
}

function edit() {
  editing = true
  $('problem').classList.add('editing')
  const t = $('problem-text'); t.value = host.state().problem ?? ''; t.focus()
}
function save() { clearTimeout(timer); if (editing) { call('problem', { v: $('problem-text').value }); ui.changed() } }
function finish() { save(); editing = false; shown = null; $('problem').classList.remove('editing') }

/** Word 里的题目：选要哪些，每道题一张画板 */
export async function importWord(data, name, only) {
  const found = call('wordProblems', { v: data })
  const list = found?.problems ?? []
  if (!list.some(p => p.text)) return false
  const many = !!host.native
  const back = el('div', 'overlay'), sheet = el('div', 'sheet wide'), rows = el('div', 'word-list'), foot = el('div', 'foot')
  sheet.setAttribute('role', 'dialog'); sheet.setAttribute('aria-modal', 'true'); sheet.setAttribute('aria-label', '从 Word 导入题目')
  const inputs = list.map((p, i) => {
    const l = el('label'), c = el('input'), t = el('div'), h = el('b', '', p.title), s = el('div', 'word-text')
    c.type = many ? 'checkbox' : 'radio'; c.name = 'word'; c.checked = many ? i < 10 : i === 0; c.onchange = refresh
    if (p.pictures.length) h.append(el('span', 'word-count', p.pictures.length + ' 张图'))
    s.append(problemText(p.text.replaceAll('\n', ' ')))
    t.append(h, s); l.append(c, t); rows.append(l)
    return c
  })
  const all = el('button'), pics = el('button', '', '只要图'), no = el('button', '', '取消'), ok = el('button', 'primary')
  const chosen = () => list.filter((_, i) => inputs[i].checked)
  function refresh() {
    const n = chosen().length
    all.textContent = n === list.length ? '全不选' : '全选'
    ok.textContent = `导入 ${n} 道题`; ok.disabled = !n
    pics.hidden = !chosen().some(p => p.pictures.length)
  }
  const close = () => { back.remove(); removeEventListener('keydown', key, true); ui.focusCanvas() }
  const key = e => {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close() }
    else if (e.key === 'Enter' && e.target.tagName !== 'BUTTON') { e.preventDefault(); e.stopPropagation(); ok.click() }
    else if (!sheet.contains(e.target)) e.stopPropagation()
  }
  all.onclick = () => { const on = chosen().length !== list.length; for (const c of inputs) c.checked = on; refresh() }
  all.hidden = !many
  no.onclick = close
  pics.onclick = () => { const b = chosen().flatMap(p => p.pictures); close(); only(b) }
  ok.onclick = async () => { const p = chosen(); close(); await place(p) }
  const sp = el('span', 'sp')
  foot.append(all, pics, sp, no, ok)
  sheet.append(el('h2', '', '从 Word 导入题目'), rows, foot)
  rows.before(el('p', 'cap', `“${name}”里有 ${list.length} 道题。` + (many ? '每道题一个标签页，题目在左边，图在画板上。' : '浏览器里一次放一道题；Windows 版可以一次把每道题开成一个标签页。')))
  if (found.lost) foot.before(el('p', 'warn', `有 ${found.lost} 个公式是用 MathType 插入的，读不出来，文字里写着“〔公式〕”，要自己补上。Word 自带的公式不受影响。`))
  back.append(sheet); document.body.append(back); addEventListener('keydown', key, true)
  refresh(); inputs[0].focus()
  return true
}

/** 第一道放进现在这张空画板，其余各开一个标签页 */
async function place(list) {
  let bad = 0, blocked = false
  for (const [i, p] of list.entries()) {
    const pictures = []
    for (const b of p.pictures) { const q = await host.plainImage(b); q ? pictures.push(q) : bad++ }
    const text = call('problemBoard', { v: JSON.stringify({ text: p.text, pictures }), f: i === 0 })
    if (!text) host.named(p.title)
    else if (!host.open(text, p.title)) blocked = true
  }
  ui.changed()
  if (blocked) return void alert('浏览器拦住了新标签页。请允许这个网站弹出窗口，再试一次。')
  host.note(`已导入 ${list.length} 道题` + (bad ? `。有 ${bad} 张图是 WMF、EMF 格式，放不进来，可以截图后粘贴` : ''))
}

export function setupProblem(h) {
  host = h
  const width = v => { $('problem').style.width = Math.min(640, Math.max(200, v)) + 'px' }
  width(+(store('geosketch-problem-width') || 300))
  const scale = d => { size = Math.min(44, Math.max(12, size + d)); store('geosketch-problem-size', size); ui.changed() }
  $('b-problem').onclick = $('problem-close').onclick = () => { if (editing) finish(); call('problemToggle'); ui.changed() }
  $('problem-less').onclick = () => scale(-2); $('problem-more').onclick = () => scale(2)
  $('problem-edit').onclick = edit; $('problem-done').onclick = () => { finish(); ui.changed(); ui.focusCanvas() }
  $('problem-body').ondblclick = () => { if (h.state().problem) edit() }
  const t = $('problem-text')
  t.oninput = () => { clearTimeout(timer); timer = setTimeout(save, 600) }
  t.onblur = save
  t.onkeydown = e => { e.stopPropagation(); if (e.key === 'Escape' || e.key === 'Enter' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); $('problem-done').click() } }
  addEventListener('beforeunload', save)
  const g = $('problem-grip')
  g.onpointerdown = e => {
    g.setPointerCapture(e.pointerId)
    const from = e.clientX, w = $('problem').offsetWidth
    g.onpointermove = m => width(w + m.clientX - from)
    g.onpointerup = () => { g.onpointermove = null; store('geosketch-problem-width', $('problem').offsetWidth) }
  }
}
