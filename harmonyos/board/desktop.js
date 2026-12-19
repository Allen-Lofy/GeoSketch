// GeoSketch Desktop. This file is bundled just before app.js, in the same module.
// Keep document access separate from GeoSketch's Windows-only "native" switch.
const deviceFiles = Boolean(window.GeoSketchFiles) || location.protocol === 'resource:'
const pendingFiles = new Map()
let nextFileRequest = 0
window.geoSketchReply = (id, json) => {
  if (id < 0) return replyAI(id, JSON.parse(json))
  const request = pendingFiles.get(id)
  if (!request) return
  pendingFiles.delete(id)
  try {
    const message = JSON.parse(json)
    if (message.error) throw new Error(message.error)
    request.resolve(message.result)
  } catch(e) { request.reject(e) }
}
function requestFile(command, payload = {}) {
  return new Promise((resolve,reject) => {
    if (!window.GeoSketchFiles?.post) return reject(new Error('鸿蒙文件选择器尚未连接'))
    if (pendingFiles.size) return reject(new Error('请先完成当前文件操作'))
    const id = ++nextFileRequest
    pendingFiles.set(id,{resolve,reject})
    try { window.GeoSketchFiles.post(id,command,JSON.stringify(payload)) }
    catch(e) { pendingFiles.delete(id); reject(e) }
  })
}

// ArkWeb may isolate resource: storage. Keep the board usable even if it is denied.
const localStorage = (() => {
  try {
    const store = window.localStorage
    store.setItem('geosketch.probe','1')
    store.removeItem('geosketch.probe')
    return store
  } catch {
    const temp = new Map()
    return { transient:true, get length(){return temp.size}, key:i=>[...temp.keys()][i],
      getItem:k=>temp.get(k)??null, setItem:(k,v)=>temp.set(k,String(v)), removeItem:k=>temp.delete(k) }
  }
})()
async function unpackWasm(id) {
  if (!window.WebAssembly) throw Error('当前环境不支持 WebAssembly，无法运行几何内核')
  const tag = document.getElementById(id)
  const binary = atob(tag.textContent), data = new Uint8Array(binary.length)
  for (let i=0;i<data.length;i++) data[i]=binary.charCodeAt(i)
  tag.remove()
  return new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer()
}
window.GEO_WASM = () => unpackWasm('kernel')
async function loadGiac() {
  try {
    const binary = await unpackWasm('giac-wasm')
    window.giacModule = window.Module = {
      print() {}, printErr() {},
      instantiateWasm(imports, done) {
        WebAssembly.instantiate(binary,imports).then(m=>done(m.instance,m.module)).catch(()=>note('Giac 没有加载'))
        return {}
      },
      onRuntimeInitialized() {
        window.giacReady = true
        call('giacReady')
        ui.changed()
      }
    }
    const tag = document.getElementById('giac-js'), script = document.createElement('script')
    script.textContent = tag.textContent
    tag.remove()
    document.head.append(script)
    script.remove()
  } catch { note('Giac 没有加载') }
}

// Hand off only one block at a time. Videos can exceed the document bridge's size limit.
async function saveMovie(name, data) {
  if (!await requestFile('movieStart',{name,size:data.length})) return false
  try {
    for (let i=0;i<data.length;i+=524288) {
      await requestFile('movieBlock',{offset:i,data:b64(data.subarray(i,i+524288))})
    }
    return await requestFile('movieFinish')
  } catch (error) {
    await requestFile('movieCancel').catch(()=>{})
    throw error
  }
}

// Negative IDs leave the document picker and network streams independent.
let nextAI = 0
const aiRequests = new Map()
const aiTransport = {
  http(args) {
    return new Promise((resolve,reject)=>{
      const id = --nextAI
      aiRequests.set(id,{rid:args.rid,stream:args.stream,decoder:new TextDecoder(),body:'',partial:'',resolve,reject})
      try { window.GeoSketchFiles.post(id,'http',JSON.stringify(args)) }
      catch(e) { aiRequests.delete(id); reject(e) }
    })
  },
  httpCancel({rid}) {
    for (const [id,r] of aiRequests) if (r.rid===rid) {
      aiRequests.delete(id)
      r.reject(new DOMException('已停止','AbortError'))
      window.GeoSketchFiles.post(id,'httpCancel','')
    }
  }
}
function replyAI(id, message) {
  const r = aiRequests.get(id)
  if (!r) return
  const last = !message.chunk
  if (last) aiRequests.delete(id)
  if (message.error) return r.reject(new Error(message.error))
  const text = last ? r.decoder.decode() : r.decoder.decode(bytes(message.chunk),{stream:true})
  // Some providers return a multi-line JSON error instead of an SSE stream.
  if (r.body.length < 2000000) r.body += text.slice(0,2000000-r.body.length)
  if (r.stream && (!last || message.status===200)) {
    const lines=(r.partial+text).split('\n')
    r.partial=last?'':lines.pop()
    for (const line of lines) if (line) aiTransport.onhttp({rid:r.rid,line:line.replace(/\r$/,'')})
  }
  if (last) r.resolve({status:message.status,body:r.stream && message.status===200?'':r.body})
}
const nativeDesktop = location.protocol === 'resource:'
let draftId = '', closing = false, lastTitle = '', readyForBackup = false
const extraDrafts = 'geosketch-window-'
function newWindow() {
  return requestFile('newWindow').catch(e=>note('无法新建窗口 · '+e.message))
}
function syncTitle() {
  if (!nativeDesktop) return
  const title = docName()+(changed() ? ' *' : '')
  if (lastTitle !== title) {
    try {
      window.GeoSketchFiles.post(0,'title',title)
      lastTitle = title
    } catch { /* A missing window title must not disable draft recovery. */ }
  }
}
function retireDraft(discard) {
  closing = true
  clearTimeout(saveTimer)
  if (draftId) localStorage.removeItem(draftId)
  else if (discard) {
    localStorage.removeItem('geosketch-draft')
    localStorage.removeItem('geosketch-name')
    localStorage.removeItem('geosketch-saved')
  }
}
function installCloseHandler() {
  const dialog = $('exit-board')
  window.geoSketchClosing = () => {
    if (closing) return false
    if (pendingFiles.size) { note('请先完成当前操作'); return true }
    if (dialog.open) return true
    if (!changed()) { backup(); retireDraft(false); return false }
    closeMenus()
    $('exit-text').textContent = '“'+docName()+'”有未保存的修改。选择不保存将丢弃这些修改。'
    dialog.showModal()
    return true
  }
  $('exit-cancel').onclick = () => dialog.close()
  dialog.onclose = () => ui.focusCanvas()
  async function finish(discard) {
    dialog.close()
    if (!discard && (!await save() || changed())) return
    retireDraft(discard)
    try { await requestFile('close') }
    catch (e) { closing=false; backup(); note('未能关闭 · '+e.message) }
  }
  $('exit-drop').onclick = () => finish(true)
  $('exit-save').onclick = () => finish(false)
}
async function initDesktop() {
  if (localStorage.transient) note('当前环境无法保留草稿，请及时保存文件')
  let launch = true, failure = ''
  if (nativeDesktop) {
    try { launch = await requestFile('launch') }
    catch(e) { launch=false; failure=e.message }
    if (launch !== true) draftId = extraDrafts+Date.now()+'-'+Math.random().toString(36).slice(2)
    installCloseHandler()
    document.addEventListener('click',e=>{
      const a=e.target.closest('#ai-list a,#prefs-rows a')
      if (!a || !e.isTrusted || a.protocol!=='https:') return
      e.preventDefault()
      requestFile('openLink',{url:a.href}).catch(()=>note('无法打开浏览器'))
    })
  }
  if (launch !== true) {
    if (!launch || !openText(launch.text,launch.name,launch.path)) newDoc(false)
    if (failure) alert('未能打开画板 · '+failure)
  } else if (kept) {
    const error = call('load', {v:kept})
    if (!error) {
      $('doc-name').value = localStorage.getItem('geosketch-name') || '未命名'
      if (localStorage.getItem('geosketch-saved') === '1') savedJSON=call('save')
      if (innerWidth <= 820) $('side').hidden = true
      note('已恢复上次画板')
    } else note('草稿无法恢复，请打开已保存文件')
  } else newDoc(false)
  if (!localStorage.getItem('geosketch-intro-shown')) {
    localStorage.setItem('geosketch-intro-shown','1'); showIntro()
  }
  readyForBackup = true
  syncTitle()
  window.addEventListener('pagehide', () => { try { backup() } catch {} })
  document.addEventListener('visibilitychange',()=>{ if(document.hidden) try { backup() } catch {} })
}
