import Foundation

/// 运行插件程序的地方：一个空网页，每次运行开一个新的 Worker，算完或超时就关掉。
/// Mac、iPad 放在看不见的 WKWebView 里，网页版和 Windows 版放在隔离的 iframe 里，用的是同一份。
///
/// 网页没有自己的来源，内容安全策略不许联网：程序碰不到网络、本地存储、页面和画板的接口。
enum PluginRuntime {
    /// 接在程序后面：把输入变成 geo，调用 run，把结果整理成一种样子交回去。
    /// 放在后面，出错时的行号就是程序自己的行号
    private static let harness = #"""

    ;(() => {
      const lines = __LINES__
      const line = e => { for (const m of String(e?.stack ?? '').matchAll(/:(\d+):\d+/g)) if (+m[1] <= lines) return +m[1]; return undefined }
      // 程序自己 throw new Error 的是说给用户听的，不带行号
      const send = r => postMessage(JSON.stringify(r))
      const fail = e => send({ error: String(e?.message ?? e).slice(0, 500), line: e?.constructor === Error ? undefined : line(e) })
      const b64 = u => { let s = ''; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode(...u.subarray(i, i + 32768)); return btoa(s) }
      // SVG 里的每个图形变成一个对象：坐标以磅为单位，y 向下
      const shapes = svg => {
        const out = [], groups = [], plain = s => s.replace(/<[^>]*>/g, '').replace(/&(lt|gt|quot|apos|amp);/g, (_, c) => ({ lt: '<', gt: '>', quot: '"', apos: "'", amp: '&' })[c])
        const body = svg.replace(/<defs>[\s\S]*?<\/defs>/, '')
        for (const m of body.matchAll(/<(\/?)(g|line|polyline|polygon|rect|circle|ellipse|path|text|image)\b([^>]*?)(\/?)>/g)) {
          if (m[2] === 'g') { if (m[1]) groups.pop(); else groups.push((/\bid="([^"]*)"/.exec(m[3]) ?? [])[1] ?? ''); continue }
          if (m[1]) continue
          const o = { type: m[2], object: groups.at(-1) ?? '' }
          for (const [, k, v] of m[3].matchAll(/([\w:-]+)="([^"]*)"/g)) {
            const key = k.replace(/[-:](\w)/g, (_, c) => c.toUpperCase())
            o[key] = k === 'points' ? v.trim().split(/\s+/).map(p => p.split(',').map(Number)) : k === 'stroke-dasharray' ? v.split(' ').map(Number) : v !== '' && !isNaN(v) ? Number(v) : v
          }
          if (o.type === 'text') o.text = plain(body.slice(m.index + m[0].length, body.indexOf('</text>', m.index)))
          out.push(o)
        }
        return out
      }
      onmessage = async e => {
        try {
          const d = JSON.parse(e.data), taken = new Set(d.objects.map(o => o.name))
          const geo = {
            version: d.version, objects: d.objects, script: d.script, view: d.view, params: { ...d.numbers, ...d.texts },
            selection: d.selection.map(n => d.objects.find(o => o.name === n)),
            selected: kind => geo.selection.filter(o => !kind || o.kind === kind),
            find: name => d.objects.find(o => o.name === name),
            // 画板上没有的名字：A 用过了就给 A1、A2……
            unique: name => { let n = name; for (let i = 1; taken.has(n); i++) n = name + i; taken.add(n); return n },
            // 脚本里能写的小数
            num: x => { if (!Number.isFinite(x)) throw new Error('算出来的不是数'); const s = String(+x.toFixed(9)); return s.includes('e') ? x.toFixed(9) : s },
          }
          if (d.svg) { geo.svg = d.svg; geo.shapes = shapes(d.svg); const s = /<svg[^>]*\bwidth="([\d.]+)[^"]*"[^>]*\bheight="([\d.]+)/.exec(d.svg); geo.size = { width: +(s?.[1] ?? 0), height: +(s?.[2] ?? 0) } }
          if (d.file) {
            const bytes = Uint8Array.from(atob(d.file.base64), c => c.charCodeAt(0)); let text
            // 不是 UTF-8 的当作 GBK（Windows 上存的表格常常是）
            try { text = new TextDecoder('utf-8', { fatal: true }).decode(bytes) } catch { text = new TextDecoder('gb18030').decode(bytes) }
            geo.file = { name: d.file.name, bytes, text }
          }
          if (typeof run !== 'function') throw new Error('要有一个 function run(geo) { … }')
          const r = await run(geo)
          if (typeof r === 'string') send({ text: r })
          else if (r instanceof Uint8Array) send({ base64: b64(r) })
          else if (r && typeof r === 'object') send({ script: r.script === undefined ? undefined : String(r.script), text: r.text === undefined ? undefined : String(r.text), message: r.message === undefined ? undefined : String(r.message).slice(0, 300), base64: r.bytes instanceof Uint8Array ? b64(r.bytes) : undefined })
          else send({ error: 'run 没有交回内容（要 return）' })
        } catch (e) { fail(e) }
      }
    })()
    """#

    static func source(_ code: String) -> String {
        code + harness.replacingOccurrences(of: "__LINES__", with: "\(code.split(separator: "\n", omittingEmptySubsequences: false).count)")
    }

    /// 那个空网页。Mac 上用 geoRun(任务) 运行，结果从 messageHandlers.geo 交回；网页版用 postMessage
    static let page = #"""
    <!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; worker-src blob:"></head><body><script>
    const send = m => window.webkit?.messageHandlers?.geo ? webkit.messageHandlers.geo.postMessage(m) : parent.postMessage(m, '*')
    let stop = () => {}
    function geoRun(job) {
      stop()
      const url = URL.createObjectURL(new Blob([job.source], { type: 'text/javascript' })), worker = new Worker(url)
      let over = false
      stop = () => { over = true; worker.terminate(); URL.revokeObjectURL(url); clearTimeout(timer) }
      const end = json => { if (over) return; stop(); send({ geo: 'result', id: job.id, json }) }
      const timer = setTimeout(() => end(JSON.stringify({ error: `算了 ${job.limit / 1000} 秒还没算完，已经停掉` })), job.limit)
      worker.onmessage = e => end(typeof e.data === 'string' ? e.data : JSON.stringify({ error: '交回的内容读不懂' }))
      worker.onerror = e => { e.preventDefault(); end(JSON.stringify({ error: String(e.message || '程序打不开').replace(/^Uncaught /, ''), line: e.lineno || undefined })) }
      worker.postMessage(job.input)
    }
    addEventListener('message', e => { if (e.source === parent && e.data?.geo === 'run') geoRun(e.data.job) })
    send({ geo: 'ready' })
    </script></body></html>
    """#
}
