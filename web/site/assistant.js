// AI 助手（Windows 桌面版）：对话、联网、右侧面板。画板上的工具在内核里（AssistantCanvas，和 Mac 版共用），
// 这里只管和服务商来回。联网经桌面程序转发（geoNative.http），网页直接请求会被跨域限制挡住
import { call, hooks } from './host.js'
import { el, splitMath, texNode, ui } from './ui.js'
import { recordVideo } from './video.js'

const $ = id => document.getElementById(id)
let native = null, openSettings = () => {}

// ---------- 录动画（canvas_record）：在网页里编码，视频显示在对话里 ----------

async function recordForChat(args) {
  activity = '正在录视频…'; draw()
  call('videoPrepare', args.seconds > 0 ? { x: args.seconds } : {})
  try {
    const bytes = await recordVideo(() => true)
    const n = items.filter(i => i.kind === 'video').length + 1
    items.push({ kind: 'video', url: URL.createObjectURL(new Blob([bytes], { type: 'video/mp4' })), bytes, name: '动画 ' + n + '.mp4' })
    const info = call('videoInfo')
    return { text: `已录好：${info.seconds.toFixed(1)} 秒，${info.w}×${info.h}，动的是 ${info.names}。视频已经显示在对话里，用户可以播放和保存，不用再说文件在哪。` }
  } catch (e) { return { text: '没有录成：' + (e.message || e), failed: true } }
}

// ---------- 联网 ----------

let rid = 0
const lines = new Map()
async function http(url, { body, headers = {}, stream, onLine, signal }) {
  const id = 'r' + ++rid, stop = () => native.httpCancel({ rid: id })
  if (stream) lines.set(id, onLine)
  signal?.addEventListener('abort', stop)
  try {
    // 点了停止就立刻结束，不等请求返回
    const stopped = new Promise((_, no) => signal?.addEventListener('abort', () => no(new DOMException('已停止', 'AbortError'))))
    const r = await Promise.race([native.http({ rid: id, url, headers, ...(body ? { body: JSON.stringify(body) } : {}), ...(stream ? { stream: true } : {}) }), stopped])
    if (signal?.aborted) throw new DOMException('已停止', 'AbortError')
    return r
  } catch (e) {
    if (signal?.aborted) throw new DOMException('已停止', 'AbortError')
    throw e
  } finally { lines.delete(id); signal?.removeEventListener('abort', stop) }
}
const auth = c => c.key ? { Authorization: 'Bearer ' + c.key } : {}

/** 服务商的错误说明；wants：它要求换用 /responses 接口 */
function failure(status, body) {
  let d = null; try { d = JSON.parse(body) } catch {}
  if (Array.isArray(d)) d = d[0]
  const detail = d?.error?.message ?? d?.message ?? (typeof d?.error === 'string' ? d.error : null)
  const why = { 401: '密钥不对', 402: '账户余额不足', 403: '没有权限用这个模型', 404: '接口地址或模型名字不对', 413: '内容太长', 429: '请求太频繁，或额度用完了' }[status]
    ?? (status >= 500 ? '服务商出错了，稍后再试' : `请求失败（${status}）`)
  const e = new Error(why + (detail ? '：' + String(detail).slice(0, 300) : ''))
  e.wants = (status === 400 || status === 404) && /\/responses/.test(detail || '')
  const param = d?.error?.param ?? d?.param
  e.summary = param === 'reasoning.summary' || /reasoning[ .]summar|推理摘要/i.test(detail || '')
  return e
}

/** 流式请求：服务端每推一条 JSON 就交给 each */
async function streamLive(c, path, body, each, signal, lines = false) {
  let error = null
  const r = await http(c.baseURL + path, { body, headers: auth(c), stream: true, signal, onLine: l => {
    if (error || !lines && !l.startsWith('data:')) return
    const p = lines ? l : l.slice(5).trim()
    if (p === '[DONE]') return
    let d; try { d = JSON.parse(p) } catch { return }
    if (d.error) { error = new Error(typeof d.error === 'string' ? d.error : d.error.message || '服务商返回了错误'); return }
    try { each(d) } catch (e) { error = e }
  } })
  if (r.status !== 200) throw failure(r.status, r.body)
  if (error) throw error
}

/** 把一段增量并进回答。各家的差别：有的不给 index，有的一次给完整的调用，有的附带自己的字段 */
export function merge(delta, r) {
  r.text += delta.content ?? ''
  r.reasoning += delta.reasoning_content ?? ''
  for (const c of delta.tool_calls ?? []) {
    const id = c.id ?? ''
    let i = c.index ?? (!id || id === r.calls.at(-1)?.id ? Math.max(0, r.calls.length - 1) : r.calls.length)
    i = Math.min(Math.max(i, 0), r.calls.length)
    if (i === r.calls.length) r.calls.push({ type: 'function', function: { name: '', arguments: '' } })
    const call = r.calls[i]
    for (const k in c) if (k !== 'index' && k !== 'function' && c[k] !== null && !(k === 'id' && !id)) call[k] = c[k]
    if (c.function) { call.function.name += c.function.name ?? ''; call.function.arguments += c.function.arguments ?? '' }
  }
}

const usesResponses = new Set(), noSummary = new Set()
async function chat(c, messages, tools, onProgress, signal) {
  if (c.ollama) return ollama(c, messages, tools, onProgress, signal)
  const key = c.baseURL + '|' + c.model
  if (!usesResponses.has(key)) {
    try { return await completions(c, messages, tools, onProgress, signal) }
    catch (e) { if (!e.wants) throw e; usesResponses.add(key) }
  }
  return responses(c, messages, tools, onProgress, signal)
}

/** 本机的 Ollama 走它自己的 /api/chat：兼容 OpenAI 的接口不能指定上下文长度，默认的装不下构造脚本的说明。和 Mac 版 OllamaAPI.swift 一致 */
export function ollamaBody(c, messages, tools) {
  const names = {}
  const body = { model: c.model, stream: true, options: { num_ctx: c.ollama, ...c.ollamaOptions }, messages: messages.map(m => {
    const out = { role: m.role }
    if (Array.isArray(m.content)) {
      out.content = m.content.map(p => p.text).filter(Boolean).join('\n')
      const images = m.content.filter(p => p.image_url).map(p => p.image_url.url.split('base64,').pop())
      if (images.length) out.images = images
    } else out.content = m.content ?? ''
    if (m.reasoning_content) out.thinking = m.reasoning_content
    if (m.tool_calls) out.tool_calls = m.tool_calls.map(t => {
      names[t.id] = t.function.name
      let args = {}; try { args = JSON.parse(t.function.arguments) } catch {}
      return { function: { name: t.function.name, arguments: args } }
    })
    if (m.tool_call_id) out.tool_name = names[m.tool_call_id] ?? ''
    return out
  }) }
  if (tools.length) body.tools = tools
  if (c.effort === 'low' || c.effort === 'off') body.think = false
  if (c.effort === 'high' || c.effort === 'medium') body.think = true
  return body
}
async function ollama(c, messages, tools, onProgress, signal) {
  const r = { text: '', reasoning: '', calls: [] }
  let done = false
  await streamLive({ ...c, baseURL: 'http://localhost:11434/api/' }, 'chat', ollamaBody(c, messages, tools), d => {
    const m = d.message ?? {}
    r.text += m.content ?? ''; r.reasoning += m.thinking ?? ''
    for (const t of m.tool_calls ?? []) r.calls.push({ id: 'call_' + r.calls.length + '_' + Date.now(), type: 'function', function: { name: t.function?.name ?? '', arguments: JSON.stringify(t.function?.arguments ?? {}) } })
    if (m.content || m.thinking) onProgress(r.text, r.reasoning)
    done ||= !!d.done
  }, signal, true)
  if (!done) throw new Error('连接中断了，请再试一次')
  return r
}

async function completions(c, messages, tools, onProgress, signal) {
  const body = { model: c.model, messages: messages.map(({ _output, ...m }) => m), stream: true }
  if (tools.length) body.tools = tools
  Object.assign(body, JSON.parse(c.thinking || '{}'))
  Object.assign(body, c.chatOptions)
  const r = { text: '', reasoning: '', calls: [] }
  await streamLive(c, 'chat/completions', body, d => { const delta = d.choices?.[0]?.delta; if (!delta) return; const before = r.text, thinking = r.reasoning; merge(delta, r); if (r.text !== before || r.reasoning !== thinking) onProgress(r.text, r.reasoning) }, signal)
  r.calls.forEach((x, i) => { if (!x.id) x.id = 'call_' + i + '_' + Date.now() })
  return r
}

/** Responses 的 reasoning 输出：优先摘要，其次原文 */
function reasoningOf(output) {
  const items = output.filter(o => o.type === 'reasoning')
  const summary = items.flatMap(o => o.summary ?? []).map(p => p.text ?? '').filter(Boolean)
  if (summary.length) return summary.join('\n\n')
  return items.flatMap(o => o.content ?? []).map(p => p.text ?? '').filter(Boolean).join('\n\n')
}

/** OpenAI 的新接口：对话仍按 Chat Completions 的格式存，发送时转换 */
async function responses(c, messages, tools, onProgress, signal) {
  const input = messages.flatMap(m => {
    if (m._output) return m._output
    if (m.role === 'tool') return [{ type: 'function_call_output', call_id: m.tool_call_id, output: m.content }]
    const out = []
    if (m.role === 'system') return []
    if (typeof m.content === 'string' && m.content) out.push({ role: m.role, content: m.content })
    if (Array.isArray(m.content)) out.push({ role: m.role, content: m.content.map(p => p.image_url ? { type: 'input_image', image_url: p.image_url.url } : { type: 'input_text', text: p.text }) })
    for (const t of m.tool_calls ?? []) out.push({ type: 'function_call', call_id: t.id, name: t.function.name, arguments: t.function.arguments })
    return out
  })
  const system = messages.find(m => m.role === 'system')?.content
  const key = c.baseURL + '|' + c.model
  const blocked = noSummary.has(key)
  const ask = c.showReasoning && !blocked
  const attempt = async summary => {
    const body = { model: c.model, input, stream: true, store: false, include: ['reasoning.encrypted_content'] }
    if (system) body.instructions = system
    if (tools.length) body.tools = tools.map(t => ({ type: 'function', strict: false, ...t.function }))
    Object.assign(body, c.responsesOptions)
    if (c.effort || summary) {
      body.reasoning = {}
      if (c.effort) body.reasoning.effort = c.effort === 'off' ? 'none' : c.effort
      if (summary && c.effort !== 'off') body.reasoning.summary = 'auto'
    }
    const r = { text: '', reasoning: '', calls: [], output: [] }
    let done = false, summaryText = '', thought = ''
    await streamLive(c, 'responses', body, d => {
      switch (d.type) {
        case 'response.output_text.delta': r.text += d.delta ?? ''; onProgress(r.text, r.reasoning); break
        case 'response.reasoning_summary_text.delta': summaryText += d.delta ?? ''; r.reasoning = summaryText; onProgress(r.text, r.reasoning); break
        case 'response.reasoning_text.delta': thought += d.delta ?? ''; if (!summaryText) r.reasoning = thought; onProgress(r.text, r.reasoning); break
        case 'response.output_item.done': if (d.item) r.output.push(d.item); break
        case 'response.completed': done = true; if (d.response?.output?.length) r.output = d.response.output; break
        case 'response.incomplete': throw new Error('回答太长，被截断了')
        case 'response.failed': throw new Error(d.response?.error?.message ?? '服务商返回了错误')
        case 'error': throw new Error(d.message ?? '服务商返回了错误')
      }
    }, signal)
    if (!done) throw new Error('连接中断了，请再试一次')
    const text = r.output.filter(o => o.type === 'message').flatMap(o => o.content ?? []).map(p => p.text ?? p.refusal ?? '').join('')
    if (text) r.text = text
    r.reasoning = reasoningOf(r.output) || r.reasoning
    r.calls = r.output.filter(o => o.type === 'function_call').map(o => ({ id: o.call_id, type: 'function', function: { name: o.name, arguments: o.arguments } }))
    return r
  }
  try {
    const r = await attempt(ask)
    if (c.showReasoning && blocked) r.summaryRefused = true
    return r
  } catch (e) {
    if (!ask || !e.summary) throw e
    noSummary.add(key)
    const r = await attempt(false)
    r.summaryRefused = true
    return r
  }
}

const assistantMessage = r => {
  const m = { role: 'assistant', content: r.text }
  if (r.reasoning) m.reasoning_content = r.reasoning      // 有些服务商要求把思考过程传回去
  if (r.calls.length) m.tool_calls = r.calls
  if (r.output?.length) m._output = r.output
  return m
}
const user = (text, images = []) => images.length
  ? { role: 'user', content: [{ type: 'text', text }, ...images.map(b => ({ type: 'image_url', image_url: { url: (b.startsWith('/9j/') ? 'data:image/jpeg;base64,' : 'data:image/png;base64,') + b } }))] }
  : { role: 'user', content: text }

/** 设置页“检查并取模型列表” */
export async function checkModels() {
  const c = call('aiConfig', { f: true })   // 设置页里检查：用还没保存的草稿
  try {
    if (!c.baseURL) throw new Error('接口地址不对')
    const r = await http(c.baseURL + 'models', { headers: auth(c) })
    if (r.status !== 200) throw failure(r.status, r.body)
    const ids = (JSON.parse(r.body).data ?? []).map(m => String(m.id).replace(/^models\//, '')).sort()
    if (!ids.length) throw new Error('没有取到模型列表，请直接填写模型的名字')
    call('aiModels', { v: JSON.stringify(ids) })
  } catch (e) { call('aiModels', { v: e.message }) }
  ui.changed()
}

/** 找本机的 Ollama：在不在运行、有哪些模型、各会什么（/api/show 的 capabilities） */
export async function findOllama() {
  const base = 'http://localhost:11434', get = async (path, body) => { const r = await http(base + path, body ? { body } : {}); if (r.status !== 200) throw 0; return JSON.parse(r.body) }
  let found = ''
  try {
    const tags = await get('/api/tags'), show = {}
    await Promise.all((tags.models ?? []).map(async m => { try { const { capabilities } = await get('/api/show', { model: m.name }); show[m.name] = { capabilities } } catch {} }))
    found = JSON.stringify({ tags, show })
  } catch {}
  call('aiOllama', { v: found })
  ui.changed()
}

// ---------- 对话 ----------

const items = []          // {kind: user|reply|step|error, text, images, undo}
let messages = [], busy = false, activity = '', controller = null, lastModel = '', attached = []

async function send() {
  const box = $('ai-text'), text = box.value.trim(), pictures = attached
  if (busy || !text && !pictures.length) return
  const c = call('aiConfig')
  if (c.missing) return openSettings()
  box.value = ''; attached = []; grow()
  for (const i of items) i.undo = false
  items.push({ kind: 'user', text, images: pictures })
  busy = true; activity = '正在思考…'; controller = new AbortController()
  draw()
  await turn(text, pictures, c, controller.signal)
  busy = false; controller = null
  draw()
}

async function turn(text, pictures, c, signal) {
  // 换了模型：各家的思考过程互不相认，之前的对话只带文字
  if (lastModel && lastModel !== c.baseURL + c.model && messages.length) {
    messages = [user('[之前的对话]\n' + items.slice(0, -1).filter(i => i.kind === 'user' || i.kind === 'reply').map(i => (i.kind === 'user' ? '用户：' : '助手：') + i.text).join('\n'))]
    call('aiForget')
  }
  lastModel = c.baseURL + c.model
  const tools = call('aiTools').map(t => JSON.parse(t)), system = { role: 'system', content: call('aiInstructions') }
  messages.push(user(call('aiBegin', { v: text }), pictures))
  ui.changed()
  let live = null, thinking = null, reasoningShown = '', reasoningAt = 0, noticeShown = false
  const show = (t, r = '', flush = false) => {
    let changed = false
    if (r && c.showReasoning && r !== reasoningShown) {
      const now = performance.now()
      if (flush || !thinking || now - reasoningAt >= 100) {
        if (!thinking) { thinking = { kind: 'reasoning', text: r }; items.push(thinking) } else thinking.text = r
        reasoningShown = r; reasoningAt = now; changed = true
      }
    }
    if (t && (!live || live.text !== t)) { if (!live) { live = { kind: 'reply', text: t }; items.push(live) } else live.text = t; changed = true }
    if (changed) draw()
  }
  try {
    for (let round = 0; ; round++) {
      if (round === 39) throw new Error('步骤太多，先停下了。可以说“继续”')
      const r = await chat(c, [system, ...messages], tools, show, signal)
      show(r.text, r.reasoning, true)
      if (r.summaryRefused && c.showReasoning && !noticeShown) {
        const note = { kind: 'reasoning-note', text: '这个账号拿不到思考过程' }
        const i = live ? items.indexOf(live) : -1
        if (i >= 0) items.splice(i, 0, note); else items.push(note)
        noticeShown = true; draw()
      }
      live = null; thinking = null; reasoningShown = ''; reasoningAt = 0
      messages.push(assistantMessage(r))
      if (!r.calls.length) {
        // 画了不少东西却没看过：让它看一眼再交
        const review = call('aiReview')
        if (!review) break
        if (items.at(-1)?.kind === 'reply') items.pop()
        activity = '正在检查…'; draw()
        messages.push(user(review.text, [review.png]))
        continue
      }
      const pics = []
      for (const t of r.calls) {
        let out
        if (signal.aborted) out = { text: '用户停止了', failed: true }
        else {
          const name = t.function?.name ?? ''
          activity = name === 'canvas_edit' ? '正在作图…' : name === 'canvas_look' ? '正在看图…' : name === 'canvas_motion' ? '正在设置动画…' : activity; draw()
          let args = t.function?.arguments?.trim() || '{}'
          try { JSON.parse(args) } catch { args = null }
          if (args !== null && name === 'canvas_record') out = await recordForChat(JSON.parse(args))
          else out = args === null ? { text: '参数不是正确的 JSON', failed: true } : call('aiExec', { v: name, k: args })
          for (const s of out.steps ?? []) items.push({ kind: 'step', text: s })
          ui.changed()
        }
        // 每个调用都要有结果，否则后面的对话服务商不认
        messages.push({ role: 'tool', tool_call_id: t.id, content: (out.failed ? '失败：' : '') + out.text })
        if (out.png && c.vision) pics.push(out.png)
      }
      // 图片放在用户消息里：工具消息带图只有部分服务商支持
      if (pics.length) messages.push(user('[工具返回的图]', pics))
      if (signal.aborted) throw new DOMException('已停止', 'AbortError')
      if (activity !== '正在检查…') activity = '正在思考…'
      draw()
    }
  } catch (e) {
    live = null
    if (signal.aborted || e.name === 'AbortError') {
      items.push({ kind: 'step', text: '已停止' })
      messages.push({ role: 'assistant', content: '（用户停止了这次回答）' })
    } else {
      items.push({ kind: 'error', text: e.message || String(e) })
      // 没得到回答的这一问留在对话里没有意义，重发时会再带上
      if (messages.at(-1)?.role === 'user') { messages.pop(); call('aiForget') }
    }
  }
  if (call('aiEnd')) {
    let u = items.length - 1
    while (u >= 0 && (items[u].kind === 'reasoning' || items[u].kind === 'reasoning-note')) u--
    if (u >= 0) items[u].undo = true
  }
  ui.changed()
}

function clear() {
  controller?.abort()
  items.length = 0; messages = []; call('aiForget'); draw()
}

// ---------- 面板 ----------

/** 粗体、行内代码、公式，其余原样（不当 HTML）。公式先换成占位符，粗体里也能夹公式 */
function rich(text) {
  const tex = []
  const s = splitMath(text.replaceAll('\uFFFC', '')).map(p => p.t ?? (tex.push(p), '\uFFFC')).join('')
  const put = (to, t) => {
    t.split('\uFFFC').forEach((x, i) => {
      if (i) { const p = tex.shift(), n = texNode(p.tex, p.block); if (p.block) { const d = el('span', 'ai-tex'); d.append(n); to.append(d) } else to.append(n) }
      if (x) to.append(x)
    })
    return to
  }
  const f = document.createDocumentFragment()
  for (const part of s.split(/(\*\*[^*]+\*\*|`[^`]+`)/)) {
    if (/^\*\*.+\*\*$/s.test(part)) f.append(put(el('b'), part.slice(2, -2)))
    else if (/^`.+`$/.test(part)) f.append(el('code', '', part.slice(1, -1)))
    else put(f, part)
  }
  return f
}
const thumb = b64 => { const i = el('img'); i.src = (b64.startsWith('/9j/') ? 'data:image/jpeg;base64,' : 'data:image/png;base64,') + b64; return i }

function draw() {
  const L = $('ai-list'), c = call('aiConfig')
  L.replaceChildren()
  if (!items.length) {
    const d = el('div', 'ai-empty')
    if (c.missing) {
      d.append(el('b', '', '还没有填' + c.missing), el('p', '', `AI 助手用你自己在服务商那里申请的密钥，按用量由服务商收费。现在选的是 ${c.provider}：`))
      const ol = el('ol', 'ai-steps')
      for (const s of c.steps) ol.append(el('li', '', s.replaceAll('上面的', '设置里的').replaceAll('点下面的按钮', '点“获取密钥”')))
      d.append(ol)
      const row = el('div', 'ai-setup')
      if (c.keyPage) { const a = el('a', 'btn', c.needsKey ? '获取密钥' : '下载 Ollama'); a.href = c.keyPage; a.target = '_blank'; a.rel = 'noopener'; row.append(a) }
      const b = el('button', 'primary', '去设置…'); b.onclick = openSettings; row.append(b)
      d.append(row, el('p', 'cap', c.note))
    } else {
      for (const t of call('aiExamples')) { const b = el('button', 'ai-ex', t); b.onclick = () => { $('ai-text').value = t; grow(); $('ai-text').focus() }; d.append(b) }
      d.append(el('p', 'cap', `提问时会把当前画板发给 ${c.provider}。`))
    }
    L.append(d)
  }
  for (const i of items) {
    if ((i.kind === 'reasoning' || i.kind === 'reasoning-note') && !c.showReasoning) continue
    const d = el('div', 'ai-' + i.kind)
    if (i.kind === 'user') { for (const b of i.images ?? []) d.append(thumb(b)); if (i.text) { const p = el('p'); p.append(rich(i.text)); d.append(p) } }
    else if (i.kind === 'reply') d.append(rich(i.text))
    else if (i.kind === 'reasoning') {
      const s = el('details'); s.open = !!i.open
      const sum = el('summary', '', '思考过程'); sum.onclick = () => { i.open = !s.open }
      const body = el('div', 'ai-reasoning-text'); body.append(rich(i.text)); s.append(sum, body)
      d.append(s)
    }
    else if (i.kind === 'reasoning-note') d.append(i.text)
    else if (i.kind === 'video') {
      const v = el('video'); v.src = i.url; v.controls = true; v.muted = true; v.loop = true; v.style.cssText = 'width:100%;border-radius:8px;background:#fff'
      const b = el('button', 'link', '存储视频…'); b.onclick = () => hooks.download(i.name, 'video/mp4', i.bytes)
      d.append(v, b)
    }
    else d.append(i.kind === 'step' ? '✓ ' : '⚠ ', i.text)
    L.append(d)
    if (i.undo && !busy && call('aiCanUndo')) { const u = el('button', 'link', '撤销这次修改'); u.onclick = () => { call('aiUndo'); i.undo = false; ui.changed(); draw() }; L.append(u) }
  }
  if (busy) L.append(el('div', 'ai-busy', activity))
  L.scrollTop = L.scrollHeight
  $('ai-images').replaceChildren(...attached.map((b, n) => { const s = el('span'); s.append(thumb(b)); const x = el('button', 'icon', '✕'); x.title = '去掉这张图'; x.onclick = () => { attached.splice(n, 1); draw() }; s.append(x); return s }))
  $('ai-images').hidden = !attached.length
  $('ai-pic').hidden = !c.vision
  $('ai-send').hidden = busy; $('ai-stop').hidden = !busy
  $('ai-send').disabled = !!c.missing
  $('ai-new').hidden = !items.length
}

const grow = () => { const t = $('ai-text'); t.style.height = 'auto'; t.style.height = Math.min(t.scrollHeight, 160) + 'px' }

/** 图片缩到长边不超过 1600，交出 base64 */
async function addImage(blob) {
  try {
    const im = await createImageBitmap(blob), k = Math.min(1, 1600 / Math.max(im.width, im.height))
    const cv = el('canvas'); cv.width = Math.round(im.width * k); cv.height = Math.round(im.height * k)
    const x = cv.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, cv.width, cv.height); x.drawImage(im, 0, 0, cv.width, cv.height)
    attached.push(cv.toDataURL('image/jpeg', 0.9).split(',')[1]); draw()
  } catch { }
}

export function setupAssistant(n, settings) {
  native = n; openSettings = settings
  const t = $('ai-text')
  t.oninput = grow
  t.onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); e.stopPropagation(); send() } else if (e.key === 'Escape') { e.stopPropagation(); ui.focusCanvas() } }
  t.onpaste = e => { const f = [...e.clipboardData.files].filter(f => f.type.startsWith('image/')); if (f.length && call('aiConfig').vision) { e.preventDefault(); f.forEach(addImage) } }
  const panel = $('p-a')
  panel.ondragover = e => { e.preventDefault(); e.stopPropagation() }
  panel.ondrop = e => { e.preventDefault(); e.stopPropagation(); if (call('aiConfig').vision) [...e.dataTransfer.files].filter(f => f.type.startsWith('image/')).forEach(addImage) }
  $('ai-send').onclick = send
  $('ai-stop').onclick = () => controller?.abort()
  $('ai-new').onclick = clear
  $('ai-pic').onclick = () => { const i = $('file'); i.accept = 'image/*'; i.value = ''; i.onchange = () => [...i.files].forEach(addImage); i.click() }
  native.onhttp = a => lines.get(a.rid)?.(a.line)
  return { draw, focus: () => { draw(); t.focus() } }
}
