using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace GeoSketch
{
    /// [改动 2026-12-21] «从 EduEditor 拷贝回来的 SDE Graphics 也能重新编辑»
    /// 把 SDE Graphics 剪贴板数据（= 一段头 + WSD 记录区 + 尾巴）解析回 GeoSketch 对象片段 JSON
    /// （Clipboard.Fragment 的格式：{"objects":[…] }），再用 GeoSketch 自己的 call('objects') 粘回来。
    ///
    /// 记录（和 TikzWsd.cs 里写出去的是同一套）：
    ///   0f 33 ff 00 … 0x4701 线段：0x10 线宽、0x0c 线型、0x1f 段类型、0x21 mflag+变换矩阵、0x22+ 点数/点
    ///   0f 33 ff 00 … 0x4307 圆弧：… 点之后 4 字节 0、r、angle1、angle2、cx、cy、0x64
    ///   0f 33 cf 10 … 闭合形状：0x4284 圆（r,cx,cy）、0x4702 多边形（点串）；同样带 mflag
    ///   09 31 文字标注：0x0d 的 i32 x、0x11 的 i32 y；0x26 起 UTF-16LE，到 01 ff 结束（后面 10 字节）
    /// 每条记录里的 mflag 按位给 a,b,c,d,tx,ty（bit0..5；只读有值的 bit）。
    /// 世界坐标 = WSD / 每单位的刻度数（每毫米 400 刻度），再把 y 翻上来。旧比例为 30bp。
    static class SdeImport
    {
        internal const double LegacyUnit = 4233.4;

        static int U16(byte[] b, int i) => b[i] | (b[i + 1] << 8);
        static int I32(byte[] b, int i) => BitConverter.ToInt32(b, i);
        static float F32(byte[] b, int i) => BitConverter.ToSingle(b, i);
        static int Pop(int v) { int n = 0; while (v != 0) { n += v & 1; v >>= 1; } return n; }

        class Node
        {
            public double Wx, Wy;   // WSD 坐标（已应用矩阵）
            public string Id = Guid.NewGuid().ToString().ToUpperInvariant();
            public string Name;
            public byte[] Color = { 0, 0, 0, 255 };
            public bool Dot;
            public bool Aux;   // 辅助点（弧的端心、直角符号的折点…）：没点名也没圆点 → 隐藏，不添乱
        }

        class SegRec { public Node A, B; public byte[] Col; public int Lw, Lt; }
        class CirRec { public Node C; public double R; public byte[] Col; public int Lw; }
        class ArcRec { public Node C, S, E; public byte[] Col; public int Lw; }
        class TxtRec { public string Text; public double Wx, Wy; public byte[] Col; }

        static long Key(int x, int y) => ((long)x << 32) | (uint)y;

        static double[] ReadMatrix(byte[] b, ref int p, int mflag)
        {
            // 只把 mflag 后面的 float 跳过去：EduEditor 改过属性后写的变换值（例如 mflag 0x30 → −90000, −11600）
            // 不是可以直接加到坐标上的平移（原坐标没变、显示也没动），所以这里按「位置以记录里的原始点为准」处理。
            int mask = mflag & 0x3f;
            for (int bit = 0; bit < 6; bit++)
                if ((mask & (1 << bit)) != 0) p += 4;
            return new double[] { 1, 0, 0, 1, 0, 0 };
        }

        static double[] Apply(double[] m, double x, double y)
        {
            return new[] { m[0] * x + m[1] * y + m[4], m[2] * x + m[3] * y + m[5] };
        }

        static bool IsIdentity(double[] m)
        {
            return m[0] == 1 && m[1] == 0 && m[2] == 0 && m[3] == 1 && m[4] == 0 && m[5] == 0;
        }

        static int FindStart(byte[] b, int from, int to)
        {
            int lim = Math.Min(to, b.Length - 6);
            for (int k = Math.Max(0, from); k < lim; k++)
            {
                // 要连后面的固定字节一起看：WSD 的 60KB 文件头里也有 09 31 这种两字节巧合
                if (b[k] == 0x0f && b[k + 1] == 0x33 && b[k + 4] == 0x07 && b[k + 5] == 0x04)
                {
                    if (b[k + 2] == 0xff && b[k + 3] == 0x00) return k;
                    if (b[k + 2] == 0xcf && b[k + 3] == 0x10) return k;
                }
                if (b[k] == 0x09 && b[k + 1] == 0x31 && (b[k + 2] == 0x07 && b[k + 3] == 0x10 || b[k + 2] == 0x05 && b[k + 3] == 0 && b[k + 5] == 0x04)) return k;
            }
            return -1;
        }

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
            int p = FindStart(b, scanFrom, scanTo);
            if (p < 0) return null;

            var nodes = new List<Node>();
            var index = new Dictionary<long, Node>();
            var segs = new List<SegRec>();
            var circles = new List<CirRec>();
            var arcs = new List<ArcRec>();
            var texts = new List<TxtRec>();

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

            int guard = 0;
            while (p >= 0 && p + 8 <= b.Length && guard++ < 20000)
            {
                if (b[p] == 0x0f && b[p + 1] == 0x33 && b[p + 2] == 0xff && b[p + 3] == 0x00)
                {
                    if (p + 0x24 > b.Length) break;
                    int rec = p;
                    int tag = U16(b, rec + 0x1f);
                    int mflag = b[rec + 0x21];
                    int q = rec + 0x22;
                    double[] mm = ReadMatrix(b, ref q, mflag);
                    if (q + 2 > b.Length) break;
                    int np = U16(b, q); q += 2;
                    if (q + 8 * np > b.Length) break;
                    var wpts = new List<double[]>(np);
                    for (int k2 = 0; k2 < np; k2++)
                    {
                        double x = I32(b, q), y = I32(b, q + 4); q += 8;
                        wpts.Add(Apply(mm, x, y));
                    }
                    byte[] col = { b[rec + 8], b[rec + 9], b[rec + 10], b[rec + 11] };
                    int lw = I32(b, rec + 0x10);
                    int lt = b[rec + 0x0c];

                    if (tag == 0x4701)
                    {
                        if (q >= b.Length || b[q] != 0x64) break;
                        p = q + 1;
                        for (int k2 = 0; k2 + 1 < wpts.Count; k2++)
                            segs.Add(new SegRec { A = GetNode(wpts[k2][0], wpts[k2][1]), B = GetNode(wpts[k2 + 1][0], wpts[k2 + 1][1]), Col = col, Lw = lw, Lt = lt });
                    }
                    else if (tag == 0x4307)
                    {
                        if (q + 25 > b.Length || b[q + 24] != 0x64) break;
                        double r = F32(b, q + 4), a1 = F32(b, q + 8), a2 = F32(b, q + 12);
                        double cx = I32(b, q + 16), cy = I32(b, q + 20);
                        p = q + 25;
                        // WSD 的弧从 a2 到 a1（a 增大方向）；换到 GeoSketch（逆时针从 start 到 end）→ start = a1 点、end = a2 点
                        double sx = cx + r * Math.Sin(a1), sy = cy - r * Math.Cos(a1);
                        double ex = cx + r * Math.Sin(a2), ey = cy - r * Math.Cos(a2);
                        double[] cc = Apply(mm, cx, cy), ss = Apply(mm, sx, sy), ee = Apply(mm, ex, ey);
                        arcs.Add(new ArcRec
                        {
                            C = GetNode(cc[0], cc[1]),
                            S = GetNode(ss[0], ss[1]),
                            E = GetNode(ee[0], ee[1]),
                            Col = col, Lw = lw
                        });
                    }
                    else break;
                }
                else if (b[p] == 0x0f && b[p + 1] == 0x33 && b[p + 2] == 0xcf && b[p + 3] == 0x10)
                {
                    int rec = p;
                    int q = rec + 0x14;
                    if (q + 3 > b.Length) break;
                    int fill = b[q]; q += 1;
                    int nsl = U16(b, q); q += 2;
                    byte[] col = { b[rec + 8], b[rec + 9], b[rec + 10], b[rec + 11] };
                    int lw = I32(b, rec + 0x10);
                    bool ok = true;
                    for (int sl = 0; sl < nsl && ok; sl++)
                    {
                        if (q + 4 > b.Length) { ok = false; break; }
                        int sc = I32(b, q); q += 4;
                        for (int s2 = 0; s2 < sc; s2++)
                        {
                            if (q + 5 > b.Length) { ok = false; break; }
                            int tg = U16(b, q); q += 2;
                            int mf = b[q]; q += 1;
                            double[] mm2 = ReadMatrix(b, ref q, mf);
                            if (tg == 0x4284)
                            {
                                if (q + 2 > b.Length) { ok = false; break; }
                                int np2 = U16(b, q); q += 2;
                                if (q + 16 > b.Length) { ok = false; break; }
                                double r = F32(b, q), cx = F32(b, q + 4), cy = F32(b, q + 8);
                                q += 16;
                                double[] c2 = Apply(mm2, cx, cy);
                                if (r < 1000 * (unit / LegacyUnit))
                                {
                                    // 点圆点（点的大小）→ GeoSketch 的点
                                    GetNode(c2[0], c2[1], col, true);
                                }
                                else
                                {
                                    circles.Add(new CirRec { C = GetNode(c2[0], c2[1]), R = r, Col = col, Lw = lw });
                                }
                            }
                            else if (tg == 0x4702)
                            {
                                if (q + 2 > b.Length) { ok = false; break; }
                                int np2 = U16(b, q); q += 2;
                                if (q + 8 * np2 > b.Length) { ok = false; break; }
                                var wpts = new List<double[]>(np2);
                                for (int k2 = 0; k2 < np2; k2++)
                                {
                                    double x = I32(b, q), y = I32(b, q + 4); q += 8;
                                    wpts.Add(Apply(mm2, x, y));
                                }
                                // 多边形（闭合线）→ 连成首尾相接的线段（不建 GeoSketch 的多边形对象，免得丢填充/形状规则）
                                for (int k2 = 0; k2 + 1 < wpts.Count; k2++)
                                    segs.Add(new SegRec { A = GetNode(wpts[k2][0], wpts[k2][1]), B = GetNode(wpts[k2 + 1][0], wpts[k2 + 1][1]), Col = col, Lw = lw, Lt = b[rec + 0x0c] });
                            }
                            else { ok = false; break; }
                        }
                    }
                    if (!ok) break;
                    if (fill != 0)
                    {
                        if (q + 6 <= b.Length && b[q] == 0x01 && b[q + 1] == 0xff) q += 6;
                    }
                    if (q >= b.Length || b[q] != 0x64) break;
                    p = q + 1;
                }
                else if (b[p] == 0x09 && b[p + 1] == 0x31 && p + 0x0b <= b.Length && U16(b, p + 8) == 0x6001)
                {
                    // EduEditor 的“点”：坐标，然后是颜色
                    int q = p + 0x0b + 4 * Pop(b[p + 0x0a] & 0x3f);
                    if (q + 2 > b.Length) break;
                    int n = U16(b, q); q += 2;
                    if (q + 8 * n + 12 > b.Length) break;
                    var col = new byte[4];
                    Array.Copy(b, q + 8 * n, col, 0, 4);
                    for (int k2 = 0; k2 < n; k2++) GetNode(I32(b, q + 8 * k2), I32(b, q + 8 * k2 + 4), col, true);
                    p = q + 8 * n + 12;
                }
                else if (b[p] == 0x09 && b[p + 1] == 0x31)
                {
                    if (p + 0x26 > b.Length) break;
                    // [改动 2026-12-21] EduEditor 改过属性后，文字记录 0x0a 会变成 mflag 并插入几个 float（0x0d 起整体后移 delta）
                    int tmf = b[p + 0x0a];
                    int delta = 4 * Pop(tmf & 0x3f);
                    if (p + 0x26 + delta > b.Length) break;
                    int x = I32(b, p + 0x0d + delta), y = I32(b, p + 0x11 + delta);
                    int j = -1;
                    for (int k2 = p + 0x26 + delta; k2 + 1 < b.Length; k2++)
                        if (b[k2] == 0x01 && b[k2 + 1] == 0xff) { j = k2; break; }
                    if (j < 0) break;
                    string txt = Encoding.Unicode.GetString(b, p + 0x26 + delta, j - (p + 0x26 + delta));
                    texts.Add(new TxtRec { Text = txt, Wx = x, Wy = y, Col = new byte[] { 0x29, 0x2e, 0x3d, 0xff } });
                    p = j + 12;
                }
                else break;
            }

            if (nodes.Count == 0 && texts.Count == 0) return null;

            // ---- 文字：靠近某个点的，当那个点的名字；否则做文字对象 ----
            var used = new HashSet<string>();
            var consumed = new bool[texts.Count];
            for (int ti = 0; ti < texts.Count; ti++)
            {
                var t = texts[ti];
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
                    used.Add(t.Text);
                    consumed[ti] = true;
                }
            }

            // ---- 名字补齐 ----
            int bi = 1;
            foreach (var n in nodes)
            {
                if (n.Name != null) continue;
                // 既不是圆点、又没点到名的 → 辅助点（弧端点、直角符号折点…）→ 隐藏起来，免得画面上一堆 P1…P6
                n.Aux = true;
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
            var arcNameList = new List<string>();
            li = 1;
            for (int k2 = 0; k2 < arcs.Count; k2++)
            {
                string nm;
                do { nm = "a" + (li++); } while (used.Contains(nm));
                used.Add(nm); arcNameList.Add(nm);
            }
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
            sb.Append("{\"objects\":[");
            bool first = true;
            void Sep() { if (!first) sb.Append(','); first = false; }

            foreach (var n in nodes)
            {
                Sep();
                sb.Append("{\"id\":\"").Append(n.Id).Append("\",\"name\":\"").Append(Esc(n.Name)).Append("\"");
                sb.Append(",\"definition\":{\"freePoint\":{\"x\":").Append(Num(n.Wx / unit)).Append(",\"y\":").Append(Num(-n.Wy / unit)).Append("}}");
                sb.Append(",\"style\":").Append(StyleJson(n.Color, 1.5, "solid", n.Dot));
                sb.Append(",\"label\":").Append(LabelJson(!n.Aux));
                sb.Append(",\"hidden\":").Append(n.Aux ? "true" : "false").Append(",\"locked\":false}");
            }

            for (int k2 = 0; k2 < segs.Count; k2++)
            {
                var s = segs[k2];
                double lwPt = s.Lw * 72.0 / 25.4 / 400.0;   // WSD 线宽 → pt（400 单位 = 1mm）
                string dash = s.Lt == 0 ? "solid" : s.Lt == 1 ? "dotted" : "dashed";   // EE 线型：1 点线，3 虚线
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(segNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"lineThrough\":{\"a\":\"").Append(s.A.Id).Append("\",\"b\":\"").Append(s.B.Id).Append("\",\"kind\":\"segment\"}}");
                sb.Append(",\"style\":").Append(StyleJson(s.Col, lwPt, dash, true));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            for (int k2 = 0; k2 < circles.Count; k2++)
            {
                var c = circles[k2];
                double lwPt = c.Lw * 72.0 / 25.4 / 400.0;
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(circNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"circleRadius\":{\"center\":\"").Append(c.C.Id).Append("\",\"radius\":\"").Append(Num(c.R / unit)).Append("\"}}");
                sb.Append(",\"style\":").Append(StyleJson(c.Col, lwPt, "solid", true));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            for (int k2 = 0; k2 < arcs.Count; k2++)
            {
                var a = arcs[k2];
                double lwPt = a.Lw * 72.0 / 25.4 / 400.0;
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(arcNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"arc\":{\"center\":\"").Append(a.C.Id).Append("\",\"start\":\"").Append(a.S.Id).Append("\",\"end\":\"").Append(a.E.Id).Append("\",\"sector\":false}}");
                sb.Append(",\"style\":").Append(StyleJson(a.Col, lwPt, "solid", true));
                sb.Append(",\"label\":").Append(LabelJson(false));
                sb.Append(",\"hidden\":false,\"locked\":false}");
            }

            for (int k2 = 0; k2 < texts.Count; k2++)
            {
                if (consumed[k2]) continue;
                var t = texts[k2];
                string latex = "\\text{" + t.Text.Replace("\\", "").Replace("{", "").Replace("}", "") + "}";
                Sep();
                sb.Append("{\"id\":\"").Append(Guid.NewGuid().ToString().ToUpperInvariant()).Append("\",\"name\":\"").Append(textNameList[k2]).Append("\"");
                sb.Append(",\"definition\":{\"text\":{\"x\":").Append(Num(t.Wx / unit)).Append(",\"y\":").Append(Num(-t.Wy / unit)).Append("}}");
                sb.Append(",\"style\":").Append(StyleJson(t.Col, 1.5, "solid", true));
                sb.Append(",\"label\":{\"visible\":true,\"offset\":{\"x\":0,\"y\":0},\"fontSize\":16,\"auto\":false,\"text\":\"").Append(Esc(latex)).Append("\"}");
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
                int start = FindStart(wsd, from, wsd.Length - 4);
                if (start < 0) return null;
                var r = ToObjects(wsd, start, start + 4, unit);
                if (r != null) return r;
                from = start + 1;
            }
            return null;
        }
    }
}
