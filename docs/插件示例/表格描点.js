// @name 表格描点
// @help 读一个两列（x、y）或三列（名字、x、y）的表格，描出每个点。第一行是标题也行
// @version 1.0
// @kind import csv txt
// @param link 不连|依次连线 连线
function run(geo) {
  const rows = geo.file.text.split(/\r?\n/).map(l => l.split(/[,;\t]/).map(s => s.trim())).filter(r => r.length >= 2 && r.at(-1) !== "")
  const made = []
  const lines = []
  for (const r of rows) {
    const [x, y] = r.slice(-2).map(Number)
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue // 标题行
    const name = geo.unique(r.length > 2 && /^[A-Za-z]\w*$/.test(r[0]) ? r[0] : "P")
    made.push(name)
    lines.push(`${name} = (${geo.num(x)}, ${geo.num(y)})`)
  }
  if (!made.length) throw new Error("表格里没有找到坐标")
  if (geo.params.link === "依次连线") for (let i = 1; i < made.length; i++) lines.push(`${geo.unique("s")} = segment(${made[i - 1]}, ${made[i]})`)
  return { script: lines.join("\n"), message: `描出了 ${made.length} 个点` }
}
