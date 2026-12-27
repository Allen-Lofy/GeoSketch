// 和 Mac 版 MathJaxEngine.swift、网页版 index.html 的配置一样（CONFIG 由 snapshot.mjs 从 index.html 里取）
var console = { log() {}, warn() {}, error() {} }
var setTimeout = f => { Promise.resolve().then(f); return 0 }, clearTimeout = () => {}
function geoLoad(name) {
  var i = name.indexOf('es5/')
  if (i >= 0) name = name.slice(i + 4); else if (name.startsWith('[mathjax]/')) name = name.slice(10)
  if (!name.endsWith('.js')) name += '.js'
  return (0, eval)(geoFiles[name])
}
var MathJax = CONFIG
MathJax.loader = { load: ['input/tex-full', 'output/svg', 'adaptors/liteDOM'], require: geoLoad }
MathJax.startup = { typeset: false, adaptor: 'liteAdaptor' }
delete MathJax.options
function geoTex(t, display) {
  try { return MathJax.startup.adaptor.innerHTML(MathJax.tex2svg(t, { display: display, em: 16, ex: 8, containerWidth: 1e7 })) }
  catch (e) { return '!' + (e && e.message || String(e)) }
}
