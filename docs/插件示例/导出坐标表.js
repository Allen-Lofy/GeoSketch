// @name 导出坐标表
// @help 把画板上看得见的点存成表格，能用 Excel 打开
// @version 1.0
// @kind export csv
function run(geo) {
  const pts = geo.objects.filter(o => o.kind === "point" && o.visible && Number.isFinite(o.x))
  if (!pts.length) throw new Error("画板上没有点")
  const cell = s => (/[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s)
  // 开头的 \ufeff 让 Excel 认出中文
  return { text: "\ufeff名字,x,y\n" + pts.map(p => [cell(p.name), +p.x.toFixed(9), +p.y.toFixed(9)].join(",")).join("\n") + "\n", message: `导出了 ${pts.length} 个点` }
}
