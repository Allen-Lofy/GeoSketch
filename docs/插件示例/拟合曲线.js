// @name 拟合曲线
// @help 选中几个点，作出最接近它们的多项式曲线（最小二乘）
// @version 1.0
// @param n:int 2 1..6 次数
function run(geo) {
  const pts = geo.selected("point"), m = geo.params.n + 1
  if (pts.length < m) throw new Error(`${geo.params.n} 次曲线至少要选 ${m} 个点`)
  // 正规方程，列主元消去
  const a = Array.from({ length: m }, (_, i) => [
    ...Array.from({ length: m }, (_, j) => pts.reduce((s, p) => s + p.x ** (i + j), 0)),
    pts.reduce((s, p) => s + p.y * p.x ** i, 0),
  ])
  for (let i = 0; i < m; i++) {
    let k = i
    for (let r = i + 1; r < m; r++) if (Math.abs(a[r][i]) > Math.abs(a[k][i])) k = r
    ;[a[i], a[k]] = [a[k], a[i]]
    if (Math.abs(a[i][i]) < 1e-12) throw new Error("这些点的横坐标重复太多，定不出曲线")
    for (let r = 0; r < m; r++) if (r !== i) {
      const f = a[r][i] / a[i][i]
      for (let c = i; c <= m; c++) a[r][c] -= f * a[i][c]
    }
  }
  const k = a.map((row, i) => row[m] / row[i])
  const text = k.map((v, i) => `(${geo.num(v)})` + (i ? `*x^${i}` : "")).reverse().join("+")
  const mean = pts.reduce((s, p) => s + p.y, 0) / pts.length
  const rest = pts.reduce((s, p) => s + (p.y - k.reduce((t, v, i) => t + v * p.x ** i, 0)) ** 2, 0)
  const all = pts.reduce((s, p) => s + (p.y - mean) ** 2, 0)
  return { script: `${geo.unique("f")} = function("${text}")`, message: all > 0 ? `R² = ${(1 - rest / all).toFixed(4)}` : undefined }
}
