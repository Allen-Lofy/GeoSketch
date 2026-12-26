using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace GeoSketch
{
    /// [改动 2026-12-21] «从 EduEditor 拷贝回来的 SDE Graphics 也能重新编辑»
    /// 把 SDE Graphics 剪贴板数据（= 一段头 + WSD 记录区 + 尾巴）解析回 GeoSketch 对象片段 JSON
    /// （Clipboard.Fragment 的格式：{"objects":[…] }），再用 GeoSketch 自己的 call('objects') 粘回来。
    ///
    /// 图形由 SdeRecords 读出来，这里把它们变成画板上的对象，结果和 Sources/GeoSketch/WsdImport.swift 相同。
    /// 世界坐标 = WSD / 每单位的刻度数（每毫米 400 刻度），再把 y 翻上来。旧比例为 30bp。
    static class SdeImport
    {
        internal const double LegacyUnit = 4233.4;

        class Node
        {
            public double Wx, Wy;   // WSD 坐标（已应用矩阵）
            public string Id = Guid.NewGuid().ToString().ToUpperInvariant();
            public string Name;
            public byte[] Color = { 0, 0, 0, 255 };
            public bool Dot;
            public bool IsNamed;   // 文件里有名字，不是编号的
            public bool Aux => !IsNamed && !Dot;   // 辅助点（弧的端心、直角符号的折点…）：没点名也没圆点 → 隐藏，不添乱
        }

        class SegRec { public Node A, B; public byte[] Col; public int Lw, Lt; public bool IsVector; }
        class CirRec { public Node C; public double R; public SdeRecords.Stroke Line; }
        class EllRec { public Node F, G, P; public SdeRecords.Stroke Line; }
        class ArcRec { public Node C, S, E; public bool IsSector; public SdeRecords.Stroke Line; }
        class TxtRec { public bool IsNumber; public string Text; public double Wx, Wy; public byte[] Col; }

        /// 坐标轴和它的网格
        class AxesRec { public SdeRecords.Axes A; public GridRec Lines; }

        /// 一条路径里的许多线段，每条是 x0、y0、x1、y1
        class Block { public List<double[]> Lines = new List<double[]>(); public byte[] Col; public int Lw, Lt; }

        /// 画板上的网格。Xs、Ys 是各条线的位置，Ys 从上往下；Left、Down 是原点左边、下面的格数
        class GridRec
        {
            public double[] X, Y;
            public List<Block> Blocks = new List<Block>();
            public List<double> Xs, Ys;
            public int Left, Down, Major;
            public bool Fits(GridRec o) => Near(X[0], o.X[0]) && Near(X[1], o.X[1]) && Near(Y[0], o.Y[0]) && Near(Y[1], o.Y[1]);

            /// 全是横线、竖线，竖线一样长、横线一样长：占的范围
            public static GridRec Outline(Block block)
            {
                double[] x = null, y = null;
                foreach (var l in block.Lines)
                {
                    if (l[0] == l[2] && l[1] != l[3])
                    {
                        double a = Math.Min(l[1], l[3]), b = Math.Max(l[1], l[3]);
                        if (y == null) y = new[] { a, b };
                        else if (!Near(y[0], a) || !Near(y[1], b)) return null;
                    }
                    else if (l[1] == l[3] && l[0] != l[2])
                    {
                        double a = Math.Min(l[0], l[2]), b = Math.Max(l[0], l[2]);
                        if (x == null) x = new[] { a, b };
                        else if (!Near(x[0], a) || !Near(x[1], b)) return null;
                    }
                    else return null;
                }
                if (x == null || y == null) return null;
                return new GridRec { X = x, Y = y, Blocks = { block } };
            }

            static List<double> Positions(IEnumerable<Block> blocks, bool vertical)
            {
                var all = new List<double>();
                foreach (var b in blocks) foreach (var l in b.Lines) if ((l[0] == l[2]) == vertical) all.Add(vertical ? l[0] : l[1]);
                all.Sort();
                var r = new List<double>();
                foreach (var v in all) if (r.Count == 0 || v - r[r.Count - 1] > 2) r.Add(v);
                return r;
            }

            static bool IsEven(List<double> p, double[] span)
            {
                if (p.Count < 2 || p.Count > 201 || !Near(p[0], span[0]) || !Near(p[p.Count - 1], span[1])) return false;
                double step = (p[p.Count - 1] - p[0]) / (p.Count - 1);
                for (int i = 0; i < p.Count; i++) if (Math.Abs(p[i] - p[0] - step * i) > 2) return false;
                return true;
            }

            /// 各条线间隔相等、到边为止时算出格数，否则返回 false
            public bool Measure()
            {
                Xs = Positions(Blocks, true); Ys = Positions(Blocks, false);
                if (!IsEven(Xs, X) || !IsEven(Ys, Y)) return false;
                if (Blocks.Count > 1)
                {
                    // 粗线从原点数起，每隔几格一条
                    var bold = new[] { Blocks[Blocks.Count - 1] };
                    var i = new List<int>(); var j = new List<int>();
                    foreach (var v in Positions(bold, true)) { int k = Xs.FindIndex(a => Near(a, v)); if (k >= 0) i.Add(k); }
                    foreach (var v in Positions(bold, false)) { int k = Ys.FindIndex(a => Near(a, v)); if (k >= 0) j.Add(Ys.Count - 1 - k); }
                    j.Sort();
                    if (i.Count == 0 || j.Count == 0) return false;
                    Left = i[0]; Down = j[0];
                    Major = Math.Min(50, i.Count > 1 ? i[1] - i[0] : j.Count > 1 ? j[1] - j[0] : Math.Max(Xs.Count, Ys.Count));
                }
                return true;
            }
        }

        static bool Near(double a, double b) => Math.Abs(a - b) <= 2;

        static string Plain(string s) => s.Replace("\\", "").Replace("{", "").Replace("}", "");
        static string Bool(bool v) => v ? "true" : "false";

        static long Key(int x, int y) => ((long)x << 32) | (uint)y;

        // ---------- 小 JSON 工具 ----------
        static string Num(double v) => v.ToString("0.######", CultureInfo.InvariantCulture);

        static string Esc(string s)
        {
            var sb = new StringBuilder();
            foreach (char c in s)
            {
                switch (c)
                {
                    case '\\': sb.Append("\\\\"); break;
                    case '"': sb.Append("\\\""); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default: sb.Append(c); break;
                }
            }
            return sb.ToString();
        }

        static string ColJson(byte[] bgra)
        {
            // WSD 的 color 是 B,G,R,A
            return "{\"r\":" + Num(bgra[2] / 255.0) + ",\"g\":" + Num(bgra[1] / 255.0) + ",\"b\":" + Num(bgra[0] / 255.0) + ",\"a\":" + Num(bgra[3] / 255.0) + "}";
        }

        static string StyleJson(byte[] col, double lwPt, string dash = "solid", bool showDot = true)
        {
            return "{\"color\":" + ColJson(col) + ",\"lineWidth\":" + Num(lwPt) + ",\"dash\":\"" + dash + "\",\"pointSize\":4,\"fillOpacity\":0,\"marks\":0,\"showDot\":" + (showDot ? "true" : "false") + ",\"arrowSize\":1,\"pattern\":\"solid\"}";
        }

        /// 线型：1 点线，其余的都算虚线
        static string LineJson(SdeRecords.Stroke s) => StyleJson(s.Col, s.Lw * 72.0 / 25.4 / 400.0, s.Lt == 0 ? "solid" : s.Lt == 1 ? "dotted" : "dashed");

        static string LabelJson(bool visible, string text = null)
        {
            return "{\"visible\":" + (visible ? "true" : "false") + ",\"offset\":{\"x\":6,\"y\":6},\"fontSize\":16,\"auto\":false" + (text != null ? ",\"text\":\"" + Esc(text) + "\"" : "") + "}";
        }

        /// EduEditor 复制的图里没有文字时，头里没有字体，只有 33 字节：从 20 起找，不然会漏掉第一个图形
        public static string ToObjects(byte[] b, int scanFrom = 20, int scanTo = -1, double unit = LegacyUnit)
        {
            if (!(unit >= 40 && unit <= 40000)) unit = LegacyUnit;
            if (b == null || b.Length < 120) return null;
            if (scanTo < 0) scanTo = Math.Min(b.Length - 4, 500);
            int p = SdeRecords.Start(b, scanFrom, scanTo);
            if (p < 0) return null;

            var nodes = new List<Node>();
            var index = new Dictionary<long, Node>();
            var segs = new List<SegRec>();
            var circles = new List<CirRec>();
            var ellipses = new List<EllRec>();
            var curves = new List<SdeRecords.Item>();
            var halves = new List<SdeRecords.Item>();
            var arcs = new List<ArcRec>();
            var texts = new List<TxtRec>();
            AxesRec axes = null;
            // 画板上的坐标轴对象、网格
            var frames = new List<AxesRec>();
            var grids = new List<GridRec>();
            var blocks = new List<Block>();

            Node GetNode(double wx, double wy, byte[] col = null, bool dot = false)
            {
                int kx = (int)Math.Round(wx), ky = (int)Math.Round(wy);
                for (int dx = -1; dx <= 1; dx++)
                    for (int dy = -1; dy <= 1; dy++)
                    {
                        Node n0;
                        if (index.TryGetValue(Key(kx + dx, ky + dy), out n0))
                        {
                            if (dot) n0.Dot = true;
                            if (dot && col != null) n0.Color = col;
                            return n0;
                        }
                    }
                var nn = new Node { Wx = wx, Wy = wy, Dot = dot };
                if (col != null) nn.Color = col;
                nodes.Add(nn);
                index[Key(kx, ky)] = nn;
                return nn;
            }

            var records = new SdeRecords(b, p);
            records.Read();
            foreach (var it in records.Items)
            {
                var s = it.Line;
                switch (it.Kind)
                {
                    case "dot": GetNode(it.P[0][0], it.P[0][1], s.Col, true); break;
                    case "lines":
                        // 每组一条线段：可能是网格，也可能是刻度，读完再认
                        if (it.Flag)
                        {
                            blocks.Add(new Block { Lines = it.Chains.Select(c => new[] { c[0][0], c[0][1], c[1][0], c[1][1] }).ToList(), Col = s.Col, Lw = s.Lw, Lt = s.Lt });
                            break;
                        }
                        for (int n = 0; n < it.Chains.Count; n++)
                        {
                            var c = it.Chains[n];
                            for (int i = 1; i < c.Count; i++)
                            {
                                double[] u = c[i - 1], v = c[i];
                                bool isLast = n == it.Chains.Count - 1 && i == c.Count - 1, isFirst = n == 0 && i == 1;
                                bool isVector = s.End && isLast || s.Start && isFirst;
                                // 一条线两头都有箭头：画板上的向量只有一头，从中间分成两条
                                if (isFirst && isLast && s.Start && s.End)
                                {
                                    var mid = GetNode((u[0] + v[0]) / 2, (u[1] + v[1]) / 2);
                                    segs.Add(new SegRec { A = mid, B = GetNode(u[0], u[1]), Col = s.Col, Lw = s.Lw, Lt = s.Lt, IsVector = true });
                                    segs.Add(new SegRec { A = mid, B = GetNode(v[0], v[1]), Col = s.Col, Lw = s.Lw, Lt = s.Lt, IsVector = true });
                                    continue;
                                }
                                // 只有起点那头有箭头：反过来画
                                if (isVector && !(s.End && isLast)) { var w = u; u = v; v = w; }
                                segs.Add(new SegRec { A = GetNode(u[0], u[1]), B = GetNode(v[0], v[1]), Col = s.Col, Lw = s.Lw, Lt = s.Lt, IsVector = isVector });
                            }
                        }
                        break;
                    case "circle":
                        // 很小的圆是点的圆点
                        if (it.Flag && it.R < 1000 * (unit / LegacyUnit)) GetNode(it.P[0][0], it.P[0][1], s.Col, true);
                        else circles.Add(new CirRec { C = GetNode(it.P[0][0], it.P[0][1]), R = it.R, Line = s });
                        break;
                    case "ellipse": ellipses.Add(new EllRec { F = GetNode(it.P[0][0], it.P[0][1]), G = GetNode(it.P[1][0], it.P[1][1]), P = GetNode(it.P[2][0], it.P[2][1]), Line = s }); break;
                    case "arc": arcs.Add(new ArcRec { C = GetNode(it.P[0][0], it.P[0][1]), S = GetNode(it.P[1][0], it.P[1][1]), E = GetNode(it.P[2][0], it.P[2][1]), IsSector = it.Flag, Line = s }); break;
                    case "curve": curves.Add(it); break;
                    case "half": halves.Add(it); break;
                    case "text": texts.Add(new TxtRec { IsNumber = it.Flag, Text = it.Text, Wx = it.P[0][0], Wy = it.P[0][1], Col = new byte[] { 0x29, 0x2e, 0x3d, 0xff } }); break;
                    case "axes":
                        if (it.Axes.IsFrame) frames.Add(new AxesRec { A = it.Axes });
                        else axes = axes ?? new AxesRec { A = it.Axes };
                        break;
                }
            }

            // ---- 网格：横竖线排成一张网格的认作网格（粗线、细线各是一条路径），其余的当普通线段 ----
            Action<Block> loosen = k =>
            {
                foreach (var l in k.Lines) segs.Add(new SegRec { A = GetNode(l[0], l[1]), B = GetNode(l[2], l[3]), Col = k.Col, Lw = k.Lw, Lt = k.Lt });
            };
            var found = new List<GridRec>();
            var every = new List<AxesRec>(frames);
            if (axes != null) every.Insert(0, axes);
            foreach (var k in blocks)
            {
                // EE 画不了、由我们画的刻度和数字：位置都对得上时并回坐标轴
                var ticks = every.Find(a => k.Lines.TrueForAll(l =>
                {
                    double upward = a.A.Y[0] - l[3], right = l[2] - a.A.X[0];
                    return l[0] == l[2] && Near(l[1], a.A.Y[0]) && upward > 0 && upward <= 600 || l[1] == l[3] && Near(l[0], a.A.X[0]) && right > 0 && right <= 600;
                }));
                if (ticks != null) { ticks.A.Ticks = true; continue; }
                var g = GridRec.Outline(k);
                if (g == null) loosen(k);
                else if (found.Count > 0 && found[found.Count - 1].Fits(g)) found[found.Count - 1].Blocks.Add(k);
                else found.Add(g);
            }
            foreach (var g in found)
            {
                g.Blocks = g.Blocks.OrderBy(k => k.Lw).ToList();
                if (!g.Measure()) { foreach (var k in g.Blocks) loosen(k); continue; }
                // 和坐标轴对象的边对得上，就是它的网格
                var f = frames.Find(a => a.Lines == null && Near(a.A.X[1], g.Xs[0]) && Near(a.A.Y[2], g.Ys[g.Ys.Count - 1])
                    && g.Xs.Exists(v => Near(v, a.A.X[0])) && g.Ys.Exists(v => Near(v, a.A.Y[0])));
                if (f != null) f.Lines = g; else grids.Add(g);
            }
            texts.RemoveAll(t =>
            {
                double v;
                if (!Regex.IsMatch(t.Text, "^-?[0-9]{1,9}([.][0-9]{1,9})?\\z") || !double.TryParse(t.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out v)) return false;
                var a = every.Select(k => k.A).FirstOrDefault(e =>
                {
                    double downward = t.Wy - e.Y[0], left = e.X[0] - t.Wx;
                    return Math.Abs(t.Wx - e.X[0] - v * e.Unit) <= 600 && downward > 0 && downward <= 2400 || Math.Abs(e.Y[0] - t.Wy - v * e.Unit) <= 600 && left > 0 && left <= 2400;
                });
                if (a != null) a.Numbers = true;
                return a != null;
            });

            if (nodes.Count == 0 && texts.Count == 0 && axes == null && frames.Count == 0 && grids.Count == 0 && curves.Count == 0 && halves.Count == 0) return null;

            // ---- 文字：靠近某个点的，当那个点的名字；否则做文字对象 ----
            var used = new HashSet<string>();
            var consumed = new bool[texts.Count];
            for (int ti = 0; ti < texts.Count; ti++)
            {
                var t = texts[ti];
                if (t.IsNumber) continue;
                if (t.Text.Length == 0 || t.Text.Length > 12) continue;
                bool nameLike = true;
                foreach (char ch in t.Text)
                {
                    if (ch <= 0x20 || ch >= 0x2E80) { nameLike = false; break; }
                }
                if (!nameLike) continue;
                // 先在「有点圆点的点」里找最近的（弧的端点/圆心这些辅助点不该抢走点名）；找不到再从所有点里找
                Node best = null; double bd = 2000 * (unit / LegacyUnit);
                for (int pass = 0; pass < 2 && best == null; pass++)
                {
                    foreach (var n in nodes)
                    {
                        if (pass == 0 && !n.Dot) continue;
                        double d = Math.Sqrt((n.Wx - t.Wx) * (n.Wx - t.Wx) + (n.Wy - t.Wy) * (n.Wy - t.Wy));
                        if (d < bd) { bd = d; best = n; }
                    }
                }
                if (best != null && best.Name == null && !used.Contains(t.Text))
                {
                    best.Name = t.Text;
                    best.IsNamed = true;
                    used.Add(t.Text);
                    consumed[ti] = true;
                }
            }

            // ---- 名字补齐 ----
            int bi = 1;
            foreach (var n in nodes)
            {
                if (n.Name != null) continue;
                string nm;
                do { nm = "P" + (bi++); } while (used.Contains(nm));
                n.Name = nm; used.Add(nm);
            }
            var segNames = new HashSet<string>();
            int li = 1;
            var segNameList = new List<string>();
            for (int k2 = 0; k2 < segs.Count; k2++)
            {
                string nm;
                do { nm = "s" + (li++); } while (used.Contains(nm));
                used.Add(nm); segNames.Add(nm); segNameList.Add(nm);
            }
            var circNameList = new List<string>();
            li = 1;
            for (int k2 = 0; k2 < circles.Count; k2++)
            {
                string nm;
                do { nm = "c" + (li++); } while (used.Contains(nm));
                used.Add(nm); circNameList.Add(nm);
            }
            Func<string, int, List<string>> names = (prefix, count) =>
            {
                var list = new List<string>();
                for (int i = 0, n = 1; i < count; i++)
                {
                    string nm;
                    do { nm = prefix + (n++); } while (used.Contains(nm));
                    used.Add(nm); list.Add(nm);
                }
                return list;
            };
            var ellipseNameList = names("e", ellipses.Count);
            var arcNameList = new List<string>();
            li = 1;
            for (int k2 = 0; k2 < arcs.Count; k2++)
            {
                string nm;
                do { nm = "a" + (li++); } while (used.Contains(nm));
                used.Add(nm); arcNameList.Add(nm);
            }
            var curveNameList = names("k", curves.Count);
            var halfNameList = names("h", halves.Count);
            var textNameList = new List<string>();
            li = 1;
            for (int k2 = 0; k2 < texts.Count; k2++)
            {
                if (consumed[k2]) { textNameList.Add(null); continue; }
                string nm;
                do { nm = "t" + (li++); } while (used.Contains(nm));
                used.Add(nm); textNameList.Add(nm);
            }

            // ---- 输出 Clipboard.Fragment JSON ----
            var sb = new StringBuilder();
            sb.Append(axes == null ? "{\"objects\":[" : "{\"fixed\":true,\"objects\":[");
            bool first = true;
            void Sep() { if (!first) sb.Append(','); first = false; }
            double ox = 0, oy = 0;
            // 坐标轴的刻度、名字；画板的坐标系再加上范围
            // 间距是 π、分数时写够位数，和式子才对得上
            Func<SdeRecords.Axes, int, string> step = (a, i) => a.Formulas[i] == "" ? Num(a.Steps[i]) : a.Steps[i].ToString("0.00000000000000e+00", CultureInfo.InvariantCulture);
            Func<SdeRecords.Axes, string> spec = a => "\"showGrid\":" + Bool(a.Grid) + ",\"showTicks\":" + Bool(a.Ticks) + ",\"showNumbers\":" + Bool(a.Numbers) + ",\"showArrows\":" + Bool(a.Line.End)
                + ",\"tickStep\":" + step(a, 0) + ",\"yTickStep\":" + step(a, 1) + ",\"tickText\":\"" + Esc(a.Formulas[0]) + "\",\"yTickText\":\"" + Esc(a.Formulas[1]) + "\",\"ownSteps\":true"
                + ",\"originLabel\":\"" + Esc(Plain(a.Names[0])) + "\",\"xLabel\":\"" + Esc(Plain(a.Names[1])) + "\",\"yLabel\":\"" + Esc(Plain(a.Names[2]))
                + "\",\"showOrigin\":" + Bool(a.Names[0] != "");
            if (axes == null && frames.Count > 0) unit = frames[0].A.Unit;
            if (axes != null)
            {
                var a = axes.A;
                unit = a.Unit; ox = a.X[0]; oy = a.Y[0];
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"axes\",\"definition\":{\"axes\":{\"_0\":{").Append(spec(a));
                sb.Append(",\"xFinite\":true,\"yFinite\":true");
                sb.Append(",\"xMin\":").Append(Num((a.X[1] - ox) / unit)).Append(",\"xMax\":").Append(Num((a.X[2] - ox) / unit));
                sb.Append(",\"yMin\":").Append(Num(-(a.Y[2] - oy) / unit)).Append(",\"yMax\":").Append(Num(-(a.Y[1] - oy) / unit)).Append("}}}");
                sb.Append(",\"style\":").Append(LineJson(a.Line)).Append(",\"label\":").Append(LabelJson(false)).Append(",\"hidden\":false,\"locked\":false}");
            }

            int gi = 1;
            Action<double, double, double, double, int[], int, bool, string, string> grid = (x, y, cx, cy, cells, major, shows, ax, style) =>
            {
                string nm;
                do { nm = "grid" + (gi++); } while (used.Contains(nm));
                used.Add(nm);
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(nm).Append("\",\"definition\":{\"grid\":{\"_0\":{");
                sb.Append("\"origin\":{\"x\":").Append(Num((x - ox) / unit)).Append(",\"y\":").Append(Num(-(y - oy) / unit)).Append("},\"cell\":{\"x\":").Append(Num(cx)).Append(",\"y\":").Append(Num(cy));
                sb.Append("},\"left\":").Append(cells[0]).Append(",\"right\":").Append(cells[1]).Append(",\"down\":").Append(cells[2]).Append(",\"up\":").Append(cells[3]);
                sb.Append(",\"showGrid\":").Append(Bool(shows)).Append(",\"major\":").Append(major).Append(",\"axes\":{").Append(ax).Append("}}}}");
                sb.Append(",\"style\":").Append(style).Append(",\"label\":").Append(LabelJson(false)).Append(",\"hidden\":false,\"locked\":false}");
            };
            foreach (var frame in frames)
            {
                var a = frame.A;
                Func<double, double, int> cells = (length, cell) => (int)Math.Max(0, Math.Min(200, Math.Floor(length / cell + 0.2)));
                double cx = a.Steps[0] * unit, cy = a.Steps[1] * unit;
                grid(a.X[0], a.Y[0], a.Steps[0], a.Steps[1], new[] { cells(a.X[0] - a.X[1], cx), cells(a.X[2] - a.X[0], cx), cells(a.Y[2] - a.Y[0], cy), cells(a.Y[0] - a.Y[1], cy) },
                    frame.Lines?.Major ?? 0, frame.Lines != null, spec(a), LineJson(a.Line));
            }
            foreach (var g in grids)
            {
                int nx = g.Xs.Count - 1, ny = g.Ys.Count - 1; var thin = g.Blocks[0];
                grid(g.Xs[g.Left], g.Ys[ny - g.Down], (g.Xs[nx] - g.Xs[0]) / nx / unit, (g.Ys[ny] - g.Ys[0]) / ny / unit, new[] { g.Left, nx - g.Left, g.Down, ny - g.Down },
                    g.Major, true, "\"showXAxis\":false,\"showYAxis\":false,\"ownSteps\":true", StyleJson(thin.Col, thin.Lw * 72.0 / 25.4 / 400.0, thin.Lt == 0 ? "solid" : thin.Lt == 1 ? "dotted" : "dashed"));
            }

            foreach (var n in nodes)
            {
                Sep();
                sb.Append("{\"id\":\"").Append(n.Id).Append("\",\"name\":\"").Append(Esc(n.Name)).Append("\"");
                sb.Append(",\"definition\":{\"freePoint\":{\"x\":").Append(Num((n.Wx - ox) / unit)).Append(",\"y\":").Append(Num(-(n.Wy - oy) / unit)).Append("}}");
                sb.Append(",\"style\":").Append(StyleJson(n.Color, 1.5, "solid", n.Dot));
                sb.Append(",\"label\":").Append(LabelJson(n.IsNamed));
                sb.Append(",\"hidden\":").Append(n.Aux ? "true" : "false").Append(",\"locked\":false}");
            }

            for (int k2 = 0; k2 < segs.Count; k2++)
            {
                var s = segs[k2];
                double lwPt = s.Lw * 72.0 / 25.4 / 400.0;   // WSD 线宽 → pt（400 单位 = 1mm）
                string dash = s.Lt == 0 ? "solid" : s.Lt == 1 ? "dotted" : "dashed";   // EE 线型：1 点线，3 虚线
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(segNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"lineThrough\":{\"a\":\"").Append(s.A.Id).Append("\",\"b\":\"").Append(s.B.Id).Append("\",\"kind\":\"").Append(s.IsVector ? "vector" : "segment").Append("\"}}");
                sb.Append(",\"style\":").Append(StyleJson(s.Col, lwPt, dash, true));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            for (int k2 = 0; k2 < circles.Count; k2++)
            {
                var c = circles[k2];
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(circNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"circleRadius\":{\"center\":\"").Append(c.C.Id).Append("\",\"radius\":\"").Append(Num(c.R / unit)).Append("\"}}");
                sb.Append(",\"style\":").Append(LineJson(c.Line));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            Action<string, string, SdeRecords.Stroke> put = (name, definition, line) =>
            {
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(name).Append("\",\"definition\":{").Append(definition);
                sb.Append("},\"style\":").Append(LineJson(line)).Append(",\"label\":").Append(LabelJson(false)).Append(",\"hidden\":false,\"locked\":false}");
            };
            for (int k2 = 0; k2 < ellipses.Count; k2++)
            {
                var e = ellipses[k2];
                put(ellipseNameList[k2], "\"ellipse\":{\"f1\":\"" + e.F.Id + "\",\"f2\":\"" + e.G.Id + "\",\"through\":\"" + e.P.Id + "\"}", e.Line);
            }

            for (int k2 = 0; k2 < arcs.Count; k2++)
            {
                var a = arcs[k2];
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(arcNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"arc\":{\"center\":\"").Append(a.C.Id).Append("\",\"start\":\"").Append(a.S.Id).Append("\",\"end\":\"").Append(a.E.Id).Append("\",\"sector\":").Append(Bool(a.IsSector)).Append("}}");
                sb.Append(",\"style\":").Append(LineJson(a.Line));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            // 曲线照原样子写成一笔批注，能拖动、改颜色和粗细
            for (int k2 = 0; k2 < curves.Count; k2++)
                put(curveNameList[k2], "\"ink\":{\"_0\":{\"points\":[" + string.Join(",", curves[k2].P.Select(q => "{\"x\":" + Num((q[0] - ox) / unit) + ",\"y\":" + Num(-(q[1] - oy) / unit) + "}")) + "],\"highlighter\":false}}", curves[k2].Line);

            Func<double, double, double, string> term = (c, a, b1) => "(" + Num(c + 0.0) + ")+(" + Num(a + 0.0) + ")*cos(t)+(" + Num(b1 + 0.0) + ")*sin(t)";
            for (int k2 = 0; k2 < halves.Count; k2++)
            {
                var h = halves[k2].P;
                string x = term((h[0][0] - ox) / unit, h[1][0] / unit, h[2][0] / unit), y = term(-(h[0][1] - oy) / unit, -h[1][1] / unit, -h[2][1] / unit);
                put(halfNameList[k2], "\"parametric\":{\"x\":\"" + x + "\",\"y\":\"" + y + "\",\"tMin\":0,\"tMax\":3.141593}", halves[k2].Line);
            }

            for (int k2 = 0; k2 < texts.Count; k2++)
            {
                if (consumed[k2]) continue;
                var t = texts[k2];
                string latex = "\\text{" + t.Text.Replace("\\", "").Replace("{", "").Replace("}", "") + "}";
                // 位置是字的正中，画板从左下角放起：按 16 号字往左、往下挪半个字框
                string left = Num(-SdeDimensions.Width(t.Text) * 8 / 1481.7);
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(textNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"text\":{\"x\":").Append(Num((t.Wx - ox) / unit)).Append(",\"y\":").Append(Num(-(t.Wy - oy) / unit)).Append("}}");
                sb.Append(",\"style\":").Append(StyleJson(t.Col, 1.5, "solid", true));
                sb.Append(",\"label\":{\"visible\":true,\"offset\":{\"x\":").Append(left).Append(",\"y\":-6},\"fontSize\":16,\"auto\":false,\"text\":\"").Append(Esc(latex)).Append("\"}");
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            sb.Append("]}");
            return sb.ToString();
        }

        /// [改动 2026-12-21] .wsd 文件（EduEditor 文档）→ 同样的对象片段
        /// .wsd 的头很大（~60KB，字体/样式表…）且 EE 保存后头长度会变 → 全文扫描第一条记录的位置
        public static string ToObjectsFromWsd(byte[] wsd, double unit = LegacyUnit)
        {
            if (wsd == null || wsd.Length < 200) return null;
            int from = 0;
            for (int tries = 0; tries < 20; tries++)
            {
                int start = SdeRecords.Start(wsd, from, wsd.Length - 4);
                if (start < 0) return null;
                var r = ToObjects(wsd, start, start + 4, unit);
                if (r != null) return r;
                from = start + 1;
            }
            return null;
        }
    }
}
