// MCP 工具的用例，Mac 版（scripts/mcp-all.cjs）和 Windows 版（web/tests/mcp.cjs）共用：
// 每个工具正常用一遍，再把每个参数换成乱七八糟的值、给一批刁钻的脚本：不能崩、不能卡、报错要看得懂
const fs = require('fs'), path = require('path'), assert = require('assert')

const tri = 'A = point(0, 0)\nB = point(4, 0)\nC = point(0, 3)\nt = polygon(A, B, C)'
const cube = 'O = point3(0, 0, 0)\nc = cube(O, 2)'
// 报错里不该出现的程序内部的话
const inner = /Error Domain|DecodingError|typeMismatch|keyNotFound|dataCorrupted|ToolError|Failure\(|Optional\(|内核出错|The operation couldn|The data couldn|没有返回结果/

/** part、parts：乱填和刁钻的部分分成几路同时跑时，这是第几路 */
// can：这个环境里能做的。images：打开图片（认图、对照）；mp4：写视频
exports.run = async ({ rpc, dir, can = {}, out, part = 0, parts = 1 }) => {
  let turn = 0; const mine = () => turn++ % parts === part
  let slowest = ['', 0]
  const send = async (name, args) => {
    const t = Date.now(), r = await rpc('tools/call', { name, arguments: args }), ms = Date.now() - t
    if (ms > slowest[1]) slowest = [name + ' ' + JSON.stringify(args).slice(0, 80), ms]
    assert(r.result, name + ' 没有结果：' + JSON.stringify(r).slice(0, 300) + ' ' + JSON.stringify(args).slice(0, 300))
    const text = r.result.content[0].text
    assert(typeof text === 'string' && text.length > 0, name + ' 的回答是空的')
    assert(!inner.test(text), name + ' 把程序内部的话露出来了：' + text.slice(0, 300) + '\n参数 ' + JSON.stringify(args).slice(0, 300))
    return { bad: r.result.isError, text, png: r.result.content.filter(c => c.type === 'image').map(c => Buffer.from(c.data, 'base64')) }
  }
  const used = new Set()
  const call = async (name, args = {}, bad = false) => {
    used.add(name)
    const r = await send(name, args)
    assert.equal(r.bad, bad, name + ' ' + JSON.stringify(args).slice(0, 200) + '\n' + r.text)
    return r
  }
  const has = (r, ...s) => { for (const x of s) assert(r.text.includes(x), `没有“${x}”：\n${r.text.slice(0, 600)}`); return r }
  const keep = (name, png) => { assert(png && png.length > 2000 && png[0] === 0x89, name + ' 没有图'); if (out) fs.writeFileSync(path.join(out, name), png) }
  const p = n => path.join(dir, n)

  // ---------- 正常用一遍 ----------
  const formats = ['png', 'svg', 'tikz', 'geosketch', 'pdf']
  const many = await call('draw_figures', { output_dir: p('图'), formats, figures: [
    { name: '三角形', script: tri, check: ['len(B,C)=5'] },
    { name: '抛物线', script: 'a = slider(-0.7, -5, 5)\nax = axes()\nf = function("ax^2+1")' },
    { name: '正方体', script: cube }, { name: '错的', script: 'x = 没有这个(1)' }, { name: '不成立', script: tri, check: ['len(B,C)=6'] }] })
  has(many, '画好 4 张', '✗ 错的', '不成立'); keep('总览.png', many.png[0])
  for (const n of ['三角形', '抛物线', '正方体']) for (const f of formats) assert(fs.statSync(p(`图/${n}.${f === 'tikz' ? 'tex' : f}`)).size > 100, n + f)
  const saved = fs.readFileSync(p('图/三角形.png'))
  has(await call('draw_figures', { output_dir: p('图'), figures: [{ name: '三角形', script: 'A = point(1, 1)\nB = point(2, 3)\ns = segment(A, B)' }] }), '画好 1 张')   // 自己写的可以直接覆盖
  assert(!fs.readFileSync(p('图/三角形.png')).equals(saved))
  fs.writeFileSync(p('图/别人的.png'), '别人的')
  has(await call('draw_figures', { output_dir: p('图'), figures: [{ name: '别人的', script: tri }] }, true), '已存在')
  assert.equal(fs.readFileSync(p('图/别人的.png'), 'utf8'), '别人的')
  fs.writeFileSync(p('批.txt'), '=== 一\n' + tri + '\n=== 二\nO = point(0,0)\nk = circle(O, 2)\n')
  has(await call('draw_figures', { file: p('批.txt') }), '画好 2 张')
  keep('预览.png', (await call('preview', { script: tri })).png[0])
  await call('preview', { template: '三棱锥' })
  await call('preview', { path: p('图/抛物线.png') })
  for (const f of formats.filter(f => f !== 'geosketch')) {
    const file = p('导出.' + (f === 'tikz' ? 'tex' : f)), args = { script: tri, format: f, output: file }
    await call('export_figure', args); assert(fs.statSync(file).size > 100)
    has(await call('export_figure', args, true), '已存在')
    await call('export_figure', { ...args, overwrite: true })
  }
  has(await call('export_figure', { script: tri, format: 'tikz' }), '\\begin{tikzpicture}')
  has(await call('export_figure', { script: tri, format: 'png', output: 'a.png' }, true), '绝对路径')

  const board = p('画板.geosketch'), board3 = p('三维.geosketch')
  await call('create_sketch', { path: board, script: tri }); await call('create_sketch', { path: board3, script: cube })
  has(await call('create_sketch', { path: board, script: tri }, true), '已存在')
  has(await call('open_sketch', { path: board }), '已经在 GeoSketch'); await call('open_sketch')
  has(await call('open_sketch', { path: p('没有.geosketch') }, true), '没有这个文件')
  has(await call('create_sketch', { path: p('没有/a.geosketch'), script: tri }, true), '文件夹不存在')
  await call('edit_objects', { path: board, set: 'C = point(0, 6)', rename: [{ from: 'A', to: 'O' }] })
  const before = fs.readFileSync(board, 'utf8')
  has(await call('edit_objects', { path: board, remove: ['O'], set: 'Z = point(1, 1)' }, true), '依赖')
  assert.equal(fs.readFileSync(board, 'utf8'), before)
  await call('edit_objects', { path: board3, set: 'P = point3(1, 1, 5)' })
  // 凑坐标的正方形换成构造，拖 B 时整个跟着变；看得见却没字母的点要说；AI 估的标签位置不用
  const drag = p('拖动.geosketch'), sq = 'A = point(0,0) [labelDx=9]\nB = point(3,0)\nC = point(3,3)\nD = point(0,3)\nE = point(1,0)\nQ = point(2,1) [showLabel=false]\nR = point(1,2) [showLabel=false, dot=false]\np = polygon(A,B,C,D)\nAB = segment(A,B)'
  has(await call('create_sketch', { path: drag, script: sq }), '正方形 ABCD', 'E 是 AB 上的点', '没有字母的点：Q')
  await call('edit_objects', { path: drag, set: 'B = point(2, 2)' }); has(await call('measure', { path: drag, expressions: ['len(A,D)', 'angle(A,D,C)', 'len(A,E)/len(A,B)'] }), '2\\sqrt{2}', '= 90', '1}{3}')
  const dragged = JSON.parse(fs.readFileSync(drag, 'utf8')).objects, pt = n => dragged.find(o => o.name === n); assert(pt('A').label.auto && pt('Q').label.auto && pt('R').hidden && !pt('Q').hidden)
  has(await call('draw_figures', { figures: [{ name: '凑坐标', script: sq }] }), '正方形 ABCD'); assert(!(await call('draw_figures', { figures: [{ name: '凑坐标', script: sq }], style: 'none' })).text.includes('正方形 ABCD'))
  // 一行画完、列出关系；字母压线要说，relabel 一次重排
  has(await call('draw_figures', { figures: [{ name: '一行', script: 'A = point(0,0)\nB = point(4,0)\nsquare(A,B,C,D)\nE = midpoint(BC)\nAE = segment(A,E)' }] }), '图里现在是', 'C、D 由 AB 作正方形', '实线：AB、BC、CD、DA、AE')
  const old = p('旧图.geosketch'); await call('create_sketch', { path: old, script: 'A = point(0,0) [labelDx=2, labelDy=2, autoLabel=false]\nB = point(3,0)\nC = point(3,3)\ntriangle(A,B,C)' })
  has(await call('preview', { path: old }), '字母压在线上（位置是固定的）：A', 'relabel'); has(await call('export_figure', { path: old, format: 'png', output: p('旧图.png') }), '字母压在线上')
  has(await call('edit_objects', { path: old, relabel: true }), '重新排了 1 个字母'); assert(!(await call('preview', { path: old })).text.includes('压在线上'))
  has(await call('script_reference', { topic: 'examples' }), '题目 → 写法', 'square(A, B, C, D)')
  // 折叠：撇号随便写哪种，平行、共线、试拖；作不出来说原因；角标记取小角
  has(await call('draw_figures', { figures: [{ name: '折叠', script: "A = point(1,2)\nC = point(0,0)\nD = point(4,0)\nCD = segment(C,D)\nA′ = reflect(A,CD)\ns = segment(A,A')\nCA = segment(C,A)\nk = angleMark(A,C,D)", check: ['len(C,A)=len(C,A′)', "perpendicular(A,A',C,D)", 'len(A,A’)>0'], check_drag: true }] }), '检查全部通过', '∠DCA = 63.43°')
  has(await call('draw_figures', { figures: [{ name: '平行', script: 'A = point(0,0)\nB = point(4,0)\nC = point(0,2)\nl = line(A,B)\nm = parallel(l,C)\nX = intersection(l,m)' }] }), '两条线平行，没有交点')
  // 写法不同但看得懂的照样能用；看不懂的报错，不能改一半还说改好了；多写的参数要说出来
  const loose = p('写法.geosketch'); await call('create_sketch', { path: loose, script: tri.split('\n') })
  has(await call('edit_objects', { path: loose, set: ['M = point(1, 1)', 'N = point(2, 2)'], remove: 't' }), '已修改'); has(await call('read_sketch', { path: loose }), 'M = point(1, 1)', 'N = point(2, 2)')
  has(await call('edit_objects', { path: loose, remove: '["M"]', rename: '[{"from":"N","to":"K"}]' }), '已修改'); has(await call('measure', { path: loose, expressions: 'x(K)' }), '2')
  has(await call('edit_objects', { path: loose, remove: ['K'], set: { a: 1 } }, true), 'set 要写成'); has(await call('read_sketch', { path: loose }), 'K = point(2, 2)')
  has(await call('edit_objects', { path: loose, remove: ['K'], add: 'Q = point(5, 5)' }), '没有参数 add')
  has(await call('create_sketch', { path: loose, script: tri, overwrite: 'true' }), '已覆盖')
  has(await call('read_sketch', { path: board }), 'C = point(0, 6)'); has(await call('read_sketch', { path: board3 }), 'cube(O, 2)', 'P = point3')
  has(await call('measure', { path: board, expressions: ['len(O,C)', 'area(t)'] }), '6', '12')
  await call('measure', { path: board3 })
  // 新画的标签自动避让；写了位置的、原来就有的不动
  const labels = p('标签.geosketch'), auto = () => Object.fromEntries(JSON.parse(fs.readFileSync(labels, 'utf8')).objects.map(o => [o.name, !!o.label.auto]))
  const fn = 'A = point(0, 0)\nB = point(1, 1) [labelDx=12]\nf = function("x^2") [label="y=x^2"]'
  await call('create_sketch', { path: labels, script: fn }); assert.deepEqual(auto(), { A: true, B: true, f: true })
  await call('create_sketch', { path: labels, overwrite: true, script: 'A = point(0, 0) [autoLabel=false]' })
  await call('edit_objects', { path: labels, set: 'A = point(2, 0)\nC = point(1, 2)' }); assert.deepEqual(auto(), { A: false, C: true })
  await call('update_sketch', { path: labels, script: 'A = point(0, 0)\nC = point(1, 2)\nD = point(3, 3)' }); assert.deepEqual(auto(), { A: false, C: true, D: true })
  await call('update_sketch', { path: board, script: 'a = slider(1, 0, 5)\nax = axes()\nf = function("ax^2")' })
  await call('update_sketch', { path: board3, script: cube + '\nQ = point3(3, 0, 0)' })
  has(await call('update_sketch', { path: board, script: cube }, true), '平面画板')
  has(await call('set_animation', { path: board, objects: [{ name: 'a', speed: 2, from: 1, to: 3, direction: 'bounce' }] }), '范围 1…3')
  has(await call('set_animation', { path: board, objects: [{ name: 'f' }] }, true), '不能动')
  const backups = fs.readdirSync(p('Backups')).length; assert(backups >= 5, '备份只有 ' + backups)
  for (const f of [board, board3]) JSON.parse(fs.readFileSync(f, 'utf8'))
  for (const ext of can.mp4 ? ['mp4', 'gif'] : ['gif']) {
      const r = has(await call('export_animation', { path: board, output: p('动画.' + ext), seconds: 0.5, fps: 10, width: 240, height: 160, scale: 1 }), '动画已导出')
      keep('动画帧.png', r.png[0]); assert(fs.statSync(p('动画.' + ext)).size > 1000)
      has(await call('export_animation', { path: board3, output: p('三维.' + ext), seconds: 0.3, fps: 10, width: 200, height: 160, scale: 1 }), '动画已导出')
  }
  has(await call('export_animation', { script: 'A = point(0,0)\nB = point(1,0)\ns = segment(A, B)', output: p('不动.gif') }, true), '没有会动的对象')
  assert(fs.readFileSync(p('图/抛物线.pdf')).subarray(0, 5).toString() === '%PDF-')
  if (can.images) {
    const read = await call('read_images', { images: [p('图/抛物线.png'), { path: p('图/三角形.png'), box: [0, 0, 100, 100] }] }); has(read, '原来的脚本')
    has(await call('read_images', { images: [p('没有.png')] }, true), '没有这个文件')
    const cmp = has(await call('compare_images', { pairs: [{ image: p('图/抛物线.png'), script: 'a = slider(-0.7, -5, 5)\nax = axes()\nf = function("ax^2+1")' }] }), '线条一致', '对齐后比的'); keep('对照.png', cmp.png[0])
    has(await call('compare_images', { pairs: [{ image: p('图/三角形.png'), script: 'ax = axes()\nf = function("x^3")' }] }), '没对上')
  }
  has(await call('validate_script', { script: tri }), '脚本正确'); has(await call('validate_script', { script: cube }), '三维脚本正确')
  assert((await call('script_reference')).text.length > 3000); assert((await call('script_reference', { topic: ['3d'] })).text.length > 500)

  has(await call('list_templates'), '平面几何')
  const id = /id：([0-9A-F-]{36})/.exec((await call('create_template', { name: '测试模板', script: tri, favorite: true })).text)[1]
  has(await call('get_template', { template: '测试模板' }), '已收藏', 'polygon(A, B, C)')
  await call('update_template', { template: id, name: '改名', script: tri + '\nM = midpoint(A, B)' })
  await call('edit_objects', { template: id, remove: ['M'] })
  await call('delete_template', { template: id })
  has(await call('restore_template'), '改名'); await call('restore_template', { id }); has(await call('get_template', { template: id }), '已收藏')
  has(await call('list_templates', { favorites_only: false }), '改名')
  await call('set_favorite', { template: id, favorite: true }); await call('set_favorite', { template: id, favorite: false })
  await call('update_template', { template: '三角形', script: tri }); has(await call('delete_template', { template: '三角形' }), '恢复默认')

  has(await call('update_settings', { changes: { labelAuto: false, snapStrength: 1.5, newBackground: '#FFFDF5' } }), 'snapStrength：1 → 1.5')
  has(await call('get_settings'), 'snapStrength = 1.5', 'labelAuto = false', '#FFFDF5')
  has(await call('update_settings', { changes: { snapStrength: '很强' } }, true), 'snapStrength')
  await call('update_settings', { reset: ['all'] })
  assert(!(await call('get_settings')).text.includes('（默认 '), '没有全部恢复默认')
  await call('set_shortcut', { action: 'tool:divide', combo: 'cmd+shift+9' }); has(await call('get_settings'), 'tool:divide'); await call('set_shortcut', { restore_all: true })
  has(await call('change_workspace', { action: 'create', name: '我的', tools: ['点', 'segment'], use: true }), '正在使用')
  has(await call('change_workspace', { action: 'update', workspace: '我的', add: ['圆'] }, true), '相近的')
  has(await call('change_workspace', { action: 'update', workspace: '我的', add: ['直线', '射线'], group: ['线段', '直线', '射线'], folded: true }), '[线段、直线、射线]', '折叠的')
  has(await call('change_workspace', { action: 'update', workspace: '我的', ungroup: ['射线'], folded: false }), '[线段、直线] 射线', '展开的')
  has(await call('change_workspace', { action: 'update', workspace: '我的', sections: [{ name: '线', groups: [['线段', '直线'], ['点']] }, { name: '圆', groups: [['圆心+点', 'circle3']] }] }, true), '没有“圆心+点”')
  has(await call('change_workspace', { action: 'update', workspace: '我的', sections: [{ name: '线', groups: [['线段', '直线'], ['点']] }, { name: '圆', groups: [['circle', 'circle3']] }] }), '  线：选择 [线段、直线] 点', '  圆：[')
  await call('change_workspace', { action: 'update', workspace: '我的', reset_layout: true })
  // 三维工具栏
  const bar = '三维工具栏'
  const changed = await call('change_workspace', { action: 'update', workspace: bar, group: ['外接球', '内切球', 'net'] }); has(changed, '[外接球、内切球、展开图]'); assert(!changed.text.includes('## 工作区'))
  has(await call('change_workspace', { action: 'update', workspace: bar, add: ['圆规'] }, true), '三维工具里没有“圆规”'); has(await call('change_workspace', { action: 'delete', workspace: bar }, true), '不能删除')
  has(await call('change_workspace', { action: 'update', workspace: bar, sections: [{ name: '画线', groups: [['线段', '直线'], ['平面 α']] }] }), '  画线：选择 [线段、直线] 平面 α')
  has(await call('list_workspaces'), '## 三维画板', '自带·已改', '## 全部三维工具', '画线：'); has(await call('change_workspace', { action: 'restore', workspace: bar }), '  球和视图：[外接球、内切球]')
  await call('change_workspace', { action: 'update', workspace: '我的', add: ['midpoint'] }); has(await call('list_workspaces'), '我的', '中点')

  const tools = (await rpc('tools/list')).result.tools, missed = tools.map(t => t.name).filter(n => !used.has(n) && (can.images || !/_images$/.test(n)))
  assert.deepEqual(missed, [], '没有测到的工具')
  console.log(`正常用法：${tools.length} 个工具都通过`)

  // ---------- 乱填参数 ----------
  // 每个工具一份正常的参数，一次换掉一个
  const base = {
    draw_figures: { figures: [{ name: 'z', script: tri }] }, preview: { script: tri }, export_figure: { script: tri, format: 'tikz' },
    set_animation: { path: board, objects: [{ name: 'a', speed: 1 }] }, export_animation: { path: board, output: p('z.gif'), seconds: 0.2, fps: 5, width: 120, height: 90, scale: 1, overwrite: true },
    open_sketch: { path: board }, read_sketch: { path: board }, create_sketch: { path: p('z.geosketch'), script: tri, overwrite: true }, update_sketch: { path: p('z.geosketch'), script: tri },
    edit_objects: { path: p('z.geosketch'), set: 'Z = point(1, 2)' }, measure: { path: board, expressions: ['x(f)'] }, get_settings: {}, update_settings: { reset: ['all'] },
    set_shortcut: { action: 'tool:divide', combo: 'cmd+shift+9' }, list_workspaces: {}, change_workspace: { action: 'update', workspace: '我的', sections: [{ name: '线', groups: [['线段']] }], group: ['线段', '直线'], ungroup: ['线段'], reset_layout: true, folded: false },
    list_templates: {}, get_template: { template: id }, create_template: { name: 'z', script: tri }, update_template: { template: id }, delete_template: { template: '没有的' }, restore_template: {},
    set_favorite: { template: id, favorite: false }, validate_script: { script: tri }, script_reference: { topic: ['3d'] },
    read_images: { images: [p('图/抛物线.png')] }, compare_images: { pairs: [{ image: p('图/抛物线.png'), script: tri }] },
  }
  fs.copyFileSync(board, p('z.geosketch'))
  const junk = [null, '', '乱写 {', 0, -1, 1e300, true, [], [1], [null], {}, [{}], ['']]
  let n = 0
  for (const t of tools) {
    const b = base[t.name]; assert(b, '没有乱填用的参数：' + t.name)
    const jobs = [{}, ...Object.keys(t.inputSchema.properties).flatMap(k => junk.map(v => ({ ...b, [k]: v })))]
    // 数组里每一项的参数也换
    const [list, items] = Object.entries(t.inputSchema.properties).find(([k, v]) => v.items?.properties && Array.isArray(b[k])) ?? []
    if (list) for (const k of Object.keys(items.items.properties)) for (const v of junk) jobs.push({ ...b, [list]: [{ ...(typeof b[list][0] === 'object' ? b[list][0] : { path: b[list][0] }), [k]: v }] })
    for (const a of jobs) if (mine()) { await send(t.name, a); n++ }
  }
  console.log(`乱填参数：${n} 次都有正常的回答`)

  // ---------- 刁钻的脚本 ----------
  const nested = 'f = function("' + '('.repeat(3000) + 'x' + ')'.repeat(3000) + '")'
  const scripts = [nested, 'f = function("' + '-'.repeat(20000) + 'x")', 'f = function("x^x^x^x^x^x")', 'f = function("1/0")', 'f = function("")', 'f = function("ax^2")',
    'a = slider(1, 0, 5, 0)', 'a = slider(5, 5, -5)', 'a = slider(1e300, -1e300, 1e300, 1e-300)', 'a = slider(1, 0, 5)\na = slider(2, 0, 5)', 'ax = axes(xStep=0, yStep=0)', 'ax = axes(xStep=1e-12)', 'ax = axes(xMin=5, xMax=-5)',
    'A = point(1e300, -1e300)\nB = point(0, 0)\nc = circle(A, B)', 'A = point(0, 0)\nc = circle(A, 0)', 'A = point(0, 0)\nc = circle(A, -3)', 'A = midpoint(A, A)', 'A = point(0, 0)\nB = point(0, 0)\nl = line(A, B)\nm = perpendicular(l, A)',
    'A = point(0, 0)\np = polygon(A)', 'A = point(0, 0) [label="\\frac{"]', 'T = text(0, 0) [label="{{1/0}} {{没有}} 😀\u0000"]', 'A = point(0, 0)\r\nB = point(1, 1)\r\ns = segment(A, B)\r\n', 'A　＝　point（0，0）', '# 只有注释', '\n\n\n', 'A = ', '= point(0, 0)', 'A = point(', 'A = point(0, 0) [color=没有的颜色, width=-5]',
    's = sequence("1/n", count=1000000000)', 's = sequence("n^n^n", count=50)', 'ax = axes()\nf = function("tan(1/x)")\ng = function("floor(1000x)")', 'c = implicit("x^2+y^2=-1")', 'c = implicit("sin(x*y*100)=0")',
    'O = point3(0, 0, 0)\nc = cube(O, 0)', 'O = point3(0, 0, 0)\nc = cube(O, -2)', 'O = point3(0, 0, 0)\nc = cube(O, 1e300)', 's = surface3("x^2+y^2")', 's = surface3("1/(x-x)")', 'O = point3(0, 0, 0)\nv = pyramid3(O, 0, 1, 1)', 'O = point3(0, 0, 0)\nv = prism3(O, 100000, 1, 1)',
    'f = function("' + '\\\\log_{'.repeat(800) + 'x")', 'f = function("' + '1+'.repeat(1900) + 'x")', 'f = function("' + '|'.repeat(501) + 'x")', 'f = function("' + '2^'.repeat(900) + 'x")', 'f = function("' + '\\\\sqrt{'.repeat(90) + 'x' + '}'.repeat(90) + '")',
    'f = function("10^300*x")', 'f = function("10^(10^x)")', 'x1 = param("10^300")\nT = text(0, 0) [label="{{x1}} {{x1^2}} {{floor(x1)}}"]', 'A = point(0, 0)\nB = point(1e12, 1e12)\ns = segment(A, B)\nC = point(3, 4)', 'A = point(-1e9, 1e9)\nB = point(1e9, -1e9)\nC = point(1e9, 1e9)\np = polygon(A, B, C) [pattern=hatch]',
    'g = grid(columns=3, rows=3, cell=1e300)', 'g = grid(columns=1e8, rows=3)', 'g = grid(columns=4, rows=4, major=1e300, left=1e300)', 'ax = axes(polar=true, xStep=1e-9)', 'A = point(0, 0)\nB = point(1e-300, 0)\nc = circle(A, B)\nC = point(1e-299, 1e-300)\nt = polygon(A, B, C)',
    'O = point3(1e300, 0, 0)\nP = point3(0, 0, 1e300)\ns = segment3(O, P)', 'O = point3(0, 0, 0)\nP = point3(1e-300, 0, 0)\nl = line3(O, P)', 's = surface3("10^300*x*y")',
    Array.from({ length: 400 }, (_, i) => `P${i} = point(${i % 20}, ${Math.floor(i / 20)})`).join('\n')]
  for (const s of scripts) if (mine()) { await send('validate_script', { script: s }); await send('draw_figures', { figures: [{ name: 'q', script: s }] }); await send('export_figure', { script: s, format: 'svg', output: p('q.svg'), overwrite: true }) }
  for (const x of ['1/0', 'len(', 'len(A,没有)', '((((', '', 'A', '1e999', 'area(t)+x']) await send('measure', { script: tri, expressions: [x] })
  has(await call('validate_script', { script: tri }), '脚本正确')      // 还活着
  console.log(`刁钻的脚本：${scripts.length} 段都有正常的回答。最慢的一次 ${slowest[1]} 毫秒：${slowest[0]}`)
  await call('update_settings', { reset: ['all'] }); await call('set_shortcut', { restore_all: true }); await call('change_workspace', { action: 'restore' })
}
exports.tri = tri
