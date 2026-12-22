// Repack the modified GeoSketch Web UI as a portable HTML file and ArkWeb rawfile.
// Run with the Node.js bundled with DevEco Studio. No network or npm packages.
import { readFileSync as read, writeFileSync, mkdirSync, existsSync, copyFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { dirname, join, resolve } from 'node:path'
import { gzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
const site = process.argv[2] && resolve(process.argv[2])
process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const load = f => read(f,'utf8').replace(/\r\n/g, '\n')
const inRepo = existsSync('../../web/site/app.js')
const web = inRepo ? '../../web/site' : '.'
const vendor = inRepo ? '../../web/vendor' : 'vendor'
const mathlive = inRepo ? '../../Resources/MathLive' : 'vendor/mathlive'
const giac = inRepo ? '../../Resources/Giac' : 'giac'
const media = '../entry/src/main/resources/base/media/app_icon.png'
const out = '../entry/src/main/resources/rawfile'
const dist = site || (inRepo ? '../../build/web-dist' : '.')
const kernel = join(dist, 'geo.wasm')
const image = site || inRepo ? join(dist,'icon.png') : media
for (const file of [kernel,image]) {
  if (!existsSync(file)) throw Error('Missing ' + file + '. Pass the path to GeoSketch/site from the matching Windows release.')
}
mkdirSync(out,{recursive:true})
if (inRepo || site) {
  mkdirSync(dirname(media),{recursive:true})
  copyFileSync(image,media)
}
if (inRepo) {
  for (const file of ['LICENSE-ADDITIONAL.md','THIRD-PARTY-NOTICES.md']) copyFileSync('../../'+file,join(out,file))
  copyFileSync('../../LICENSE',join(out,'LICENSE.txt'))
  copyFileSync(join(vendor,'LICENSE-MathJax-Apache-2.0.txt'),join(out,'LICENSE-MathJax-Apache-2.0.txt'))
  copyFileSync(join(mathlive,'LICENSE.txt'),join(out,'LICENSE-MathLive.txt'))
}
// Follow windows/build.sh. A standalone DevEco project has no Git metadata.
const manifest = '../AppScope/app.json5'
let version = process.env.GEOSKETCH_VERSION
if (!version && inRepo && existsSync('../../.git')) {
  try {
    version = execFileSync('git', ['-C','../..','describe','--tags','--abbrev=0','--match','v[0-9]*'],
      { encoding: 'utf8', stdio: ['ignore','pipe','ignore'] }).trim()
  } catch {
    console.warn('No reachable release tag. Using the version in AppScope/app.json5.')
  }
}
version = (version || JSON.parse(load(manifest)).app.versionName).replace(/^v/, '')
if (!/^(0|[1-9]\d*)\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$/.test(version))
  throw Error('Invalid GeoSketch version: ' + version)
const [major,minor,patch] = version.split('.').map(Number)
const versionCode = major * 1000000 + minor * 1000 + patch
if (versionCode < 1 || versionCode > 2147483647) throw Error('Invalid HarmonyOS versionCode')
function syncVersion(file, fields) {
  const original = read(file, 'utf8')
  let updated = original
  for (const [key,value] of Object.entries(fields)) {
    const pattern = new RegExp('("' + key + '"\\s*:\\s*)("[^"]*"|\\d+)')
    if (!pattern.test(updated)) throw Error('Missing ' + key + ' in ' + file)
    updated = updated.replace(pattern, (_,prefix) => prefix + JSON.stringify(value))
  }
  if (updated !== original) writeFileSync(file,updated)
}
syncVersion(manifest,{versionName: version,versionCode})
for (const file of ['../oh-package.json5','../entry/oh-package.json5']) syncVersion(file,{version})
console.log('GeoSketch ' + version + ' (' + versionCode + ')')
const inline = s => s.replace(/<\/script/gi, '<\\/script').replace(/<!--/g,'<\\!--')
const icon = 'data:image/png;base64,' + read(media).toString('base64')
let html = load(join(web,'index.html'))
function replace(a,b) {
  const prev = html
  html = html.replace(a, () => b)
  if (html === prev) throw Error('Missing HTML anchor: ' + a)
}
if (inRepo) replace('<div id="loading">', load('exit.html').trimEnd() + '\n<div id="loading">')
replace('<link rel="manifest" href="manifest.json">','')
replace(/icon\.png/g, icon)
replace('<link rel="stylesheet" href="style.css">','<style>\n' + load(join(web,'style.css')) + '\n' + load('desktop.css') + '</style>')
replace(/<script>\n\/\/ 从磁盘直接打开[\s\S]*?<\/script>/,'')
replace('<script src="vendor/tex-svg-full.js"></script>', '<script>' + inline(load(join(vendor,'tex-svg-full.js'))) + '</script>')
const fonts = load(join(mathlive,'mathlive-fonts.css')).replace(/url\(fonts\/([^)]+)\)/g,
  (_,f) => 'url(data:font/woff2;base64,' + read(join(mathlive,'fonts',f)).toString('base64') + ')')
replace('</head>', '<style>'+fonts+'</style><script id="mathlive-src" type="text/plain">'+inline(load(join(mathlive,'mathlive.min.js')))+'</script></head>')
// The host exports live bindings for X and mem. Preserve them in the outer module.
let js = 'const releaseVersion = ' + JSON.stringify(version) + '\n'
for (const file of ['host','pixels','keypad','ui','video','assistant','desktop','app']) {
  const dir = ['app','desktop','video'].includes(file) ? '.' : web
  const src = load(join(dir,file+'.js')).replace(/^import .*$/gm, '')
  const names = Array.from(src.matchAll(/^export (?:const|async function|function|class) +([\w$]+)/gm), m=>m[1])
  const body = src.replace(/^export /gm,'')
  js += ['host','app','desktop'].includes(file) ? '\n'+body+'\n' :
    '\nconst {'+names.join(',')+'} = (()=>{\n'+body+'\nreturn {'+names.join(',')+'}\n})();\n'
}
const wasm = (id,path) => '<script type="text/plain" id="'+id+'">'+gzipSync(read(path),{level:9}).toString('base64')+'</script>\n'
replace('<script type="module" src="app.js"></script>', wasm('kernel',kernel)+wasm('giac-wasm',join(giac,'giac.wasm'))+
  '<script type="text/plain" id="giac-js">'+inline(load(join(giac,'giac-loader.js')))+'</script>\n'+
  '<script type="module">\n'+inline(js)+'</script>')
replace('<!doctype html>', '<!doctype html>\n<!-- GeoSketch ' + version + ' · HarmonyOS port of Allen-Lofy/GeoSketch (AGPL-3.0-only). Sources in board/ and https://github.com/Allen-Lofy/GeoSketch/tree/v' + version + ' · Giac GPL-3.0-or-later · MathJax Apache-2.0 · MathLive MIT -->')
writeFileSync(out+'/index.html',html)
console.log('Offline board: ' + Buffer.byteLength(html) + ' bytes')
