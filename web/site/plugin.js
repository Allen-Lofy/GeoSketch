// 运行插件程序。每次开一个隔离的 iframe（没有自己的来源，不许联网，见 PluginRuntime.swift），里面再开 Worker；
// 碰不到这个页面、本地存储和文件
import { call } from './host.js'

let frame = null, ready = null
function open() {
  frame = document.createElement('iframe')
  frame.hidden = true
  frame.title = '插件'
  frame.setAttribute('sandbox', 'allow-scripts')
  frame.srcdoc = call('pluginPage')
  ready = new Promise(ok => {
    addEventListener('message', function on(e) { if (e.source === frame.contentWindow && e.data?.geo === 'ready') { removeEventListener('message', on); ok() } })
  })
  document.body.append(frame)
}

let changed = () => {}
export function setupPlugins(refresh) {
  changed = refresh
  addEventListener('message', e => {
    if (!frame || e.source !== frame.contentWindow || e.data?.geo !== 'result') return
    call('pluginResult', { x: e.data.id, v: String(e.data.json) })
    changed()
  })
}

const b64 = u => { let s = ''; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode(...u.subarray(i, i + 32768)); return btoa(s) }

/** 内核有事要做：运行一段程序，或选一个文件 */
export async function pluginAsk(pick) {
  for (const a of call('pluginAsk')) {
    if (a.types) pick(a.types.map(t => '.' + t).join(','), async f => { call('pluginFile', { k: f.name, v: b64(new Uint8Array(await f.arrayBuffer())) }); changed() })
    else if (a.job) { if (!frame) open(); await ready; frame.contentWindow.postMessage({ geo: 'run', job: a.job }, '*') }
  }
}
