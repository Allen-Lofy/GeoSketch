// 桌面端给网页的接口：网页里用 window.geoNative，见 web/site/app.js
(() => {
  if (window.top !== window || !window.chrome?.webview) return
  let n = 0
  const waiting = new Map(), view = window.chrome.webview
  const ask = (cmd, args = {}) => new Promise((ok, no) => { waiting.set(++n, [ok, no]); view.postMessage({ id: n, cmd, args }) })
  const api = { ...__BOOT__ }
  for (const c of ['write', 'read', 'open', 'save', 'exportFile', 'newWindow', 'activate', 'title', 'tab', 'window', 'ask', 'close', 'register', 'http', 'httpCancel', 'theme', 'svgToEmf', 'svgBox', 'exportAny', 'tikzToWsd', 'copyWsd', 'writeSde', 'wsdToObjects', 'tikzBox', 'prefs', 'fill', 'store', 'update', 'updateCancel', 'updateNow']) api[c] = a => ask(c, a)
  view.addEventListener('message', ({ data: m }) => {
    if (m.event) return api['on' + m.event]?.(m.args)
    const w = waiting.get(m.id)
    waiting.delete(m.id)
    if (w) m.error ? w[1](new Error(m.error)) : w[0](m.result)
  })
  window.geoNative = api
})()
