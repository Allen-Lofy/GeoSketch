using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace GeoSketch
{
    /// <summary>
    /// GeoSketch 导出的 TikZ(.tex) → EduEditor .wsd 转换器。
    /// 移植自本地脚本 tikz2wsd.py + wsd_pure_builder.py（只取需要的部分，常量在 TikzWsdData.cs）。
    /// 对应关系：
    ///   TikZ 类        → 解析 .tex（颜色、点、线/弧/圆、文字）
    ///   Build()        → 画布贴合 + 图元 → 记录
    ///   WsdBuilder     → 文件头 + 块头 + 记录 + 块尾 + 大小/FFFF
    /// 详细背景见 D:\桌面\TikZ转WSD_转换方法.md
    /// </summary>
    static class TikzWsd
    {
        const double MM = 400.0;                  // 1mm = 400 WSD 单位
        const double BP_MM = 25.4 / 72.0;         // 1bp = 0.3528mm
        const double BP_UNIT = BP_MM * MM;        // 1bp ≈ 141.1 WSD 单位

        static readonly Dictionary<string, double[]> Named = new Dictionary<string, double[]>
        {
            { "black", new[] { 0.0, 0.0, 0.0 } }, { "white", new[] { 1.0, 1.0, 1.0 } }, { "red", new[] { 1.0, 0.0, 0.0 } },
            { "green", new[] { 0.0, 0.5, 0.0 } }, { "blue", new[] { 0.0, 0.0, 1.0 } }, { "cyan", new[] { 0.0, 1.0, 1.0 } },
            { "magenta", new[] { 1.0, 0.0, 1.0 } }, { "yellow", new[] { 1.0, 1.0, 0.0 } }, { "gray", new[] { 0.5, 0.5, 0.5 } },
            { "darkgray", new[] { 0.25, 0.25, 0.25 } }, { "orange", new[] { 1.0, 0.5, 0.0 } },
        };

        // ---------------- 基础工具 ----------------
        static int Rnd(double v) => (int)Math.Round(v, MidpointRounding.ToEven);

        static double Num(string s)
        {
            s = s.Trim().Replace("pt", "").Replace("bp", "").Trim();
            if (s.StartsWith(".")) s = "0" + s;
            if (s.StartsWith("-.")) s = "-0" + s.Substring(1);
            return double.Parse(s, NumberStyles.Float, CultureInfo.InvariantCulture);
        }

        /// 带单位的长度（如 2.4bp）换算成 TikZ 坐标单位；不带单位的按坐标单位
        static double Len(string s, double unitBp)
        {
            s = s.Trim();
            bool abs = s.Contains("bp") || s.Contains("pt");
            double v = Num(s);
            return abs ? v / unitBp : v;
        }

        static byte[] Bgra(double[] rgb)
        {
            double r = rgb.Length > 0 ? rgb[0] : 0, g = rgb.Length > 1 ? rgb[1] : 0, b = rgb.Length > 2 ? rgb[2] : 0;
            return new[] { (byte)(Rnd(b * 255) & 0xff), (byte)(Rnd(g * 255) & 0xff), (byte)(Rnd(r * 255) & 0xff), (byte)0xff };
        }

        static List<string> SplitCommas(string s)
        {
            var outp = new List<string>();
            int depth = 0; var cur = new StringBuilder();
            foreach (var ch in s ?? "")
            {
                if (ch == '(' || ch == '{' || ch == '[') depth++;
                else if (ch == ')' || ch == '}' || ch == ']') depth--;
                if (ch == ',' && depth == 0) { outp.Add(cur.ToString()); cur.Clear(); }
                else cur.Append(ch);
            }
            if (cur.ToString().Trim().Length > 0) outp.Add(cur.ToString());
            return outp.Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
        }

        static void PutU16(List<byte> b, int off, int v) { b[off] = (byte)(v & 0xff); b[off + 1] = (byte)((v >> 8) & 0xff); }
        static void PutI32(List<byte> b, int off, int v) { PutU32(b, off, (uint)v); }
        static void PutU32(List<byte> b, int off, uint v)
        {
            b[off] = (byte)(v & 0xff); b[off + 1] = (byte)((v >> 8) & 0xff);
            b[off + 2] = (byte)((v >> 16) & 0xff); b[off + 3] = (byte)((v >> 24) & 0xff);
        }
        static void PutF32(List<byte> b, int off, float v)
        {
            var a = BitConverter.GetBytes(v);
            b[off] = a[0]; b[off + 1] = a[1]; b[off + 2] = a[2]; b[off + 3] = a[3];
        }
        static void AddU32(List<byte> b, uint v) { b.Add((byte)(v & 0xff)); b.Add((byte)((v >> 8) & 0xff)); b.Add((byte)((v >> 16) & 0xff)); b.Add((byte)((v >> 24) & 0xff)); }
        static void AddI32(List<byte> b, int v) { AddU32(b, (uint)v); }
        static void AddF32(List<byte> b, float v) { b.AddRange(BitConverter.GetBytes(v)); }
        static void AddU16(List<byte> b, int v) { b.Add((byte)(v & 0xff)); b.Add((byte)((v >> 8) & 0xff)); }
        static void PutU32(byte[] b, int off, uint v)
        {
            b[off] = (byte)(v & 0xff); b[off + 1] = (byte)((v >> 8) & 0xff);
            b[off + 2] = (byte)((v >> 16) & 0xff); b[off + 3] = (byte)((v >> 24) & 0xff);
        }

        internal static byte[] Hex(string h)
        {
            h = h.Replace(" ", "").Replace("\n", "").Replace("\r", "");
            var r = new byte[h.Length / 2];
            for (int i = 0; i < r.Length; i++) r[i] = byte.Parse(h.Substring(i * 2, 2), NumberStyles.HexNumber);
            return r;
        }

        // ---------------- TikZ 解析（对应 tikz2wsd.py 的 TikZ 类） ----------------
        class Shape { public string Kind; public List<double[]> Pts; public double[] P; public double R; public double A0, A1; public Dictionary<string, object> Style; }
        class TextItem { public string Text; public double X, Y, Fs; }

        class TikZ
        {
            public string Src;
            public Dictionary<string, double[]> Colors = new Dictionary<string, double[]>();
            public Dictionary<string, double[]> Coords = new Dictionary<string, double[]>();
            public double UnitBp = 28.4527;
            public List<Shape> Shapes = new List<Shape>();
            public List<TextItem> Texts = new List<TextItem>();
            public List<string> Warn = new List<string>();
            public bool UseClip;   // [改动 2026-12-24] 有坐标系：tex 带 % gsclip 标记时，BBox 直接用 \clip 矩形（画布=坐标系范围）
            public double[] ClipRect;

            public TikZ(string src) { Src = src; foreach (var kv in Named) Colors[kv.Key] = kv.Value; }

            public TikZ Parse()
            {
                string s = Regex.Replace(Src, @"(?<!\\)%.*", ""); UseClip = Src.Contains("gsclip");
                var opt = Regex.Match(s, @"\\begin\{tikzpicture\}\s*\[(.*?)\]", RegexOptions.Singleline);
                if (opt.Success)
                {
                    var m = Regex.Match(opt.Groups[1].Value, @"x\s*=\s*(-?[\d.]+)\s*bp");
                    if (m.Success) UnitBp = double.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture);
                    else
                    {
                        m = Regex.Match(opt.Groups[1].Value, @"x\s*=\s*(-?[\d.]+)\s*(cm|mm|pt)");
                        if (m.Success)
                        {
                            double k = m.Groups[2].Value == "cm" ? 28.4527 : m.Groups[2].Value == "mm" ? 2.84527 : 1.0;
                            UnitBp = Num(m.Groups[1].Value) * k;
                        }
                    }
                }
                string body = Regex.Replace(s, @"\\begin\{tikzpicture\}.*?\]", "", RegexOptions.Singleline);
                var stmts = body.Split(';').Select(x => x.Trim()).Where(x => x.Length > 0).ToList();

                foreach (Match m in Regex.Matches(s, @"\\definecolor\s*\{(\w+)\}\s*\{(\w+)\}\s*\{([^}]*)\}"))
                    DefineColor(m.Groups[1].Value, m.Groups[2].Value, m.Groups[3].Value);
                foreach (var st in stmts) if (st.StartsWith("\\coordinate")) Coordinate(st);
                foreach (var st in stmts)
                {
                    if (st.StartsWith("\\draw") || st.StartsWith("\\fill") || st.StartsWith("\\path")) Draw(st);
                    else if (st.StartsWith("\\node")) Node(st);
                    else if (st.Contains("\\clip"))   // \clip 前面可能粘着 definecolor 语句（按 ; 切分），不能只 StartsWith
                    {
                        var mc = Regex.Match(st, @"\\clip\s*\(([-\d.]+),([-\d.]+)\)\s*rectangle\s*\(([-\d.]+),([-\d.]+)\)");
                        if (mc.Success) ClipRect = new[] { Num(mc.Groups[1].Value), Num(mc.Groups[2].Value), Num(mc.Groups[3].Value), Num(mc.Groups[4].Value) };
                    }
                }
                return this;
            }

            void DefineColor(string name, string model, string vals)
            {
                try
                {
                    if (model.ToLowerInvariant() == "html")
                    {
                        var h = vals.Trim();
                        Colors[name] = new[]
                        {
                            int.Parse(h.Substring(0, 2), NumberStyles.HexNumber) / 255.0,
                            int.Parse(h.Substring(2, 2), NumberStyles.HexNumber) / 255.0,
                            int.Parse(h.Substring(4, 2), NumberStyles.HexNumber) / 255.0,
                        };
                    }
                    else if (model.ToLowerInvariant() == "rgb" || model.ToLowerInvariant() == "rgb1")
                    {
                        var v = vals.Split(',').Select(x => Num(x)).ToArray();
                        if (v.Length >= 3) Colors[name] = new[] { v[0], v[1], v[2] };
                    }
                }
                catch { }
            }

            void Coordinate(string st)
            {
                var m = Regex.Match(st, @"\\coordinate\s*\(([^)]*)\)\s*at\s*\(([^)]*)\)");
                if (m.Success) Coords[m.Groups[1].Value.Trim()] = Pt(m.Groups[2].Value);
            }

            double[] Pt(string spec)
            {
                spec = spec.Trim();
                if (Coords.ContainsKey(spec)) return Coords[spec];
                if (Regex.IsMatch(spec, @"^\$?\(?.*\)?\$$") && !spec.Contains(",")) throw new KeyNotFoundException(spec);
                var parts = SplitCommas(spec);
                if (parts.Count >= 2) return new[] { Num(parts[0]), Num(parts[1]) };
                throw new FormatException("无法解析坐标: " + spec);
            }

            Dictionary<string, object> Style(string opt)
            {
                var st = new Dictionary<string, object> { { "lw_bp", 0.4 }, { "color", "black" }, { "dash", false }, { "dot", false } };
                foreach (var kv0 in SplitCommas(opt ?? ""))
                {
                    string kv = kv0;
                    string k = kv.ToLowerInvariant();
                    if (k == "gspoint") { st["gsPoint"] = true; continue; }   // [改动 2026-12-23] GeoSketch 的点 → EE 原生点（149B 记录，实测可贴）
                    if (k.StartsWith("line width"))
                    {
                        try
                        {
                            var v = kv.Split('=')[1].Trim();
                            st["lw_bp"] = (v.Contains("bp") || v.Contains("pt")) ? Num(v) : Num(v) * 28.4527;
                        }
                        catch { }
                    }
                    else if (k == "very thick") st["lw_bp"] = 1.2;
                    else if (k == "thick") st["lw_bp"] = 0.8;
                    else if (k == "thin") st["lw_bp"] = 0.4;
                    else if (k == "dashed" || k == "dotted" || k == "dashdotted" || k == "loosely dashed") { st["dash"] = true; st["dot"] = k == "dotted"; }
                    else if (k.StartsWith("dash pattern"))
                    {
                        // GeoSketch 的点线写成“on 0.01bp off …”（圆头线帽画出来就是点），虚线的 on 有几 bp
                        var on = Regex.Match(k, @"\bon\s+([0-9.]+)");
                        st["dash"] = true;
                        st["dot"] = on.Success && double.Parse(on.Groups[1].Value, CultureInfo.InvariantCulture) < 0.1;
                    }
                    else if (k.StartsWith("fill=")) st["fill"] = kv.Split('=')[1].Trim();
                    else if (k.StartsWith("draw=")) st["color"] = kv.Split('=')[1].Trim();
                    else if (Colors.ContainsKey(kv.Trim())) st["color"] = kv.Trim();
                    else if (k.StartsWith("draw opacity=")) { try { st["alpha"] = double.Parse(kv.Split('=')[1].Trim(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture); } catch { } }
                    else if (k.StartsWith("fill opacity=")) { try { st["falpha"] = double.Parse(kv.Split('=')[1].Trim(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture); } catch { } }
                    else if (k.StartsWith("opacity=")) { try { st["alpha"] = st["falpha"] = double.Parse(kv.Split('=')[1].Trim(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture); } catch { } }
                }
                return st;
            }

            void Draw(string st)
            {
                var m = Regex.Match(st, @"\\(draw|filldraw|fill|path)\s*(\[[^\]]*\])?\s*(.*)$", RegexOptions.Singleline);
                if (!m.Success) return;
                string cmd = m.Groups[1].Value;
                string opt = m.Groups[2].Success && m.Groups[2].Value.Length > 0 ? m.Groups[2].Value : "";
                if (opt.StartsWith("[")) opt = opt.Substring(1, opt.Length - 2);
                var style = Style(opt);
                // [改动 2026-12-21] \fill（坐标轴箭头、填充多边形等）：做成带填充色的闭合多边形
                if (cmd == "fill")
                {
                    int before = Shapes.Count;
                    Path(m.Groups[3].Value, style, true);
                    for (int si = before; si < Shapes.Count; si++) Shapes[si].Style["fillShape"] = true;
                    return;
                }
                Path(m.Groups[3].Value, style, false);
            }

            void Path(string body, Dictionary<string, object> style, bool fill)
            {
                var toks = Tokenize(body);
                int i = 0;
                var pts = new List<double[]>();
                bool closed = false;
                bool lastWasPt = false;   // [改动 2026-12-21] 连着两个坐标（没有 -- 等操作符）= 新的一条子路径

                void Flush()
                {
                    if (pts.Count >= 2)
                    {
                        if (closed) pts.Add(pts[0]);
                        Shapes.Add(new Shape { Kind = "line", Pts = pts, Style = style });
                    }
                    pts = new List<double[]>();
                    closed = false;
                }

                while (i < toks.Count)
                {
                    var kind = toks[i].Item1; var val = toks[i].Item2;
                    if (kind == "pt")
                    {
                        // TikZ: \draw (a) -- (b) (c) -- (d); 是一条命令里画两条独立线段（等长标记、坐标网格都靠这个）。
                        // 以前把所有点塞进同一条折线 → 两段之间多出一条连线，EE 里显示成歪七扭八的折线。
                        if (lastWasPt) Flush();
                        pts.Add(Pt(val));
                        lastWasPt = true;
                        i++; continue;
                    }
                    // Tokenize 把 cycle 当成一个词（kind 就是 "cycle"），不是 op：以前写在下面的 op 分支里从没执行过，多边形少最后一条边
                    if (kind == "cycle")
                    {
                        closed = true; Flush(); lastWasPt = false;
                        i++; continue;
                    }
                    if (kind == "op" && (val == "--" || val == "bezier" || val == "rectangle"))
                    {
                        lastWasPt = false;
                        i++; continue;
                    }
                    if (kind == "arc")
                    {
                        if (pts.Count == 0) break;
                        AddArc(pts[pts.Count - 1], val, style);
                        pts = new List<double[]>();
                        closed = false; lastWasPt = false;
                        i++; continue;
                    }
                    if (kind == "circle")
                    {
                        if (pts.Count == 0) break;
                        double? r = null;
                        if (val.Contains("=")) r = Len(val.Split('=')[1], UnitBp);
                        else if (val.Trim().Length > 0) r = Len(val, UnitBp);
                        else if (i + 1 < toks.Count && toks[i + 1].Item1 == "pt") { r = Len(toks[i + 1].Item2, UnitBp); i++; }
                        if (r.HasValue && r.Value != 0)
                            Shapes.Add(new Shape { Kind = "circle", P = pts[pts.Count - 1], R = r.Value, Style = style });
                        pts = new List<double[]>();
                        closed = false; lastWasPt = false;
                        i++; continue;
                    }
                    if (kind == "rectangle") { lastWasPt = false; i++; continue; }
                    lastWasPt = false;
                    i++;
                }
                Flush();
            }


            void AddArc(double[] startPt, string opt, Dictionary<string, object> style)
            {
                double? a0 = null, a1 = null, da = null, r = null;
                foreach (var kv in SplitCommas(opt ?? ""))
                {
                    if (!kv.Contains("=")) continue;
                    var parts = kv.Split('=');
                    string k = parts[0].Trim(), v = parts[1].Trim();
                    if (k == "start angle") a0 = Num(v);
                    else if (k == "end angle") a1 = Num(v);
                    else if (k == "delta angle") da = Num(v);
                    else if (k == "radius") r = Num(v);
                }
                if (!a0.HasValue || !r.HasValue || (!a1.HasValue && !da.HasValue)) { Warn.Add("arc 参数不全，已跳过: " + opt); return; }
                double endA = a1 ?? (a0.Value + da.Value);
                Shapes.Add(new Shape { Kind = "arc", P = startPt, R = r.Value, A0 = a0.Value, A1 = endA, Style = style });
            }

            List<Tuple<string, string>> Tokenize(string s)
            {
                var toks = new List<Tuple<string, string>>();
                int i = 0;
                while (i < s.Length)
                {
                    char ch = s[i];
                    if (ch == '(')
                    {
                        int depth = 1, j = i + 1;
                        while (j < s.Length && depth > 0)
                        {
                            if (s[j] == '(') depth++;
                            else if (s[j] == ')') depth--;
                            j++;
                        }
                        toks.Add(Tuple.Create("pt", s.Substring(i + 1, j - 1 - (i + 1)).Trim()));
                        i = j; continue;
                    }
                    if (i + 1 < s.Length && s[i] == '-' && s[i + 1] == '-') { toks.Add(Tuple.Create("op", "--")); i += 2; continue; }
                    if (i + 1 < s.Length && s[i] == '.' && s[i + 1] == '.') { toks.Add(Tuple.Create("op", "bezier")); i += 2; continue; }
                    if (char.IsLetter(ch))
                    {
                        var m = Regex.Match(s.Substring(i), @"^[a-zA-Z]+");
                        string name = m.Value;
                        i += name.Length;
                        int k = i;
                        while (k < s.Length && s[k] == ' ') k++;
                        string opt = "";
                        if (k < s.Length && s[k] == '[')
                        {
                            int depth = 1, e = k + 1;
                            while (e < s.Length && depth > 0)
                            {
                                if (s[e] == '[') depth++;
                                else if (s[e] == ']') depth--;
                                e++;
                            }
                            opt = s.Substring(k + 1, e - 1 - (k + 1));
                            i = e;
                        }
                        toks.Add(Tuple.Create(name, opt));
                        continue;
                    }
                    i++;
                }
                return toks;
            }

            void Node(string st)
            {
                var m = Regex.Match(st, @"\\node\s*(\[[^\]]*\])?\s*(\([^)]*\))?\s*at\s*\(([^)]*)\)\s*\{(.*)\}\s*$", RegexOptions.Singleline);
                if (!m.Success) return;
                string opt = m.Groups[1].Success ? m.Groups[1].Value : "";
                double x, y;
                try { var p = Pt(m.Groups[3].Value); x = p[0]; y = p[1]; } catch { return; }
                string txt = LatexText(m.Groups[4].Value);   // [改动 2026-12-20] LaTeX → 纯文字（EE 文字标注不认 LaTeX）
                txt = txt.Replace("'", "\u2032");
                double fs = 10.0;
                var fm = Regex.Match(opt, @"fontsize\\?\{?([\d.]+)");
                if (fm.Success) fs = double.Parse(fm.Groups[1].Value, CultureInfo.InvariantCulture);
                Texts.Add(new TextItem { Text = txt, X = x, Y = y, Fs = fs });
            }

            // ---- [改动 2026-12-20] 节点文字里的 LaTeX → 纯文字 ----
            // EduEditor 的「文字标注」是纯文本，不认 LaTeX：之前把 $...$ 里的内容原样写进 WSD，
            // 像 文字标注「图①」导出的节点是 图$\displaystyle \text{①}$，在 EE 里显示成
            // 「图\displaystyle\text{①}」。这里把常见 LaTeX 化开，带圈数字等直接显示成字符。
            static string LatexText(string s)
            {
                if (string.IsNullOrEmpty(s)) return "";
                var sb = new StringBuilder();
                int i = 0;
                while (i < s.Length)
                {
                    char c = s[i];
                    if (c == '$') { i++; continue; }
                    if (c == '\\')
                    {
                        int j = i + 1;
                        bool word = j < s.Length && char.IsLetter(s[j]);
                        if (word) { while (j < s.Length && char.IsLetter(s[j])) j++; }
                        else if (j < s.Length) j++;
                        string cmd = s.Substring(i + 1, j - i - 1);
                        i = j;
                        if (word) { while (i < s.Length && s[i] == ' ') i++; }   // TeX 控制词后的空格只是分隔
                        if (cmd == " " || cmd == "," || cmd == ";" || cmd == ":" || cmd == "!" || cmd == "quad" || cmd == "qquad" || cmd == "enspace") { sb.Append(' '); continue; }
                        if (cmd == "displaystyle" || cmd == "textstyle" || cmd == "scriptstyle" || cmd == "scriptscriptstyle"
                            || cmd == "limits" || cmd == "nolimits" || cmd == "left" || cmd == "right"
                            || cmd == "big" || cmd == "Big" || cmd == "bigg" || cmd == "Bigg") continue;
                        if (cmd == "text" || cmd == "textrm" || cmd == "textbf" || cmd == "textit" || cmd == "textup"
                            || cmd == "mathrm" || cmd == "mathbf" || cmd == "mathit" || cmd == "mathsf" || cmd == "operatorname"
                            || cmd == "mbox" || cmd == "hbox")
                        { sb.Append(LatexText(ReadArg(s, ref i))); continue; }
                        if (cmd == "frac" || cmd == "dfrac" || cmd == "tfrac")
                        {
                            string pa = LatexText(ReadArg(s, ref i)), pb = LatexText(ReadArg(s, ref i));
                            bool simple = pa.Length > 0 && pb.Length > 0 && pa.Length <= 2 && pb.Length <= 2;
                            if (simple) sb.Append(pa).Append('/').Append(pb);
                            else sb.Append('(').Append(pa).Append(")/(").Append(pb).Append(')');
                            continue;
                        }
                        if (cmd == "sqrt") { sb.Append('√').Append(LatexText(ReadArg(s, ref i))); continue; }
                        if (cmd == "overline" || cmd == "underline" || cmd == "vec" || cmd == "widehat" || cmd == "hat" || cmd == "bar" || cmd == "tilde" || cmd == "widetilde") { sb.Append(LatexText(ReadArg(s, ref i))); continue; }
                        string sym;
                        if (LatexSymbols.TryGetValue(cmd, out sym)) { sb.Append(sym); continue; }
                        // 未知命令：后面跟 {…} 就保留内容，否则丢掉
                        if (i < s.Length && s[i] == '{') sb.Append(LatexText(ReadArg(s, ref i)));
                        continue;
                    }
                    if (c == '^' || c == '_')
                    {
                        i++;
                        string arg = LatexText(ReadArg(s, ref i)).Trim();
                        if (c == '^')
                        {
                            if (arg == "∘" || arg == "o" || arg == "°") sb.Append('°');
                            else sb.Append(ToScript(arg, true));
                        }
                        else sb.Append(ToScript(arg, false));
                        continue;
                    }
                    if (c == '{' || c == '}') { i++; continue; }
                    sb.Append(c);
                    i++;
                }
                return sb.ToString();
            }

            static string ReadArg(string s, ref int i)
            {
                while (i < s.Length && char.IsWhiteSpace(s[i])) i++;
                if (i >= s.Length) return "";
                if (s[i] == '{')
                {
                    int depth = 0, st = i;
                    for (; i < s.Length; i++)
                    {
                        if (s[i] == '\\') { i++; continue; }
                        if (s[i] == '{') depth++;
                        else if (s[i] == '}') { depth--; if (depth == 0) { i++; break; } }
                    }
                    int end = Math.Min(i - 1, s.Length);
                    return end > st ? s.Substring(st + 1, end - st - 1) : "";
                }
                if (s[i] == '\\')
                {
                    int j = i + 1;
                    if (j < s.Length && char.IsLetter(s[j])) { while (j < s.Length && char.IsLetter(s[j])) j++; }
                    else if (j < s.Length) j++;
                    string t = s.Substring(i, j - i); i = j; return t;
                }
                { string t = s.Substring(i, 1); i++; return t; }
            }

            static string ToScript(string t, bool sup)
            {
                if (t.Length == 0) return t;
                string from = "0123456789+-=()", to = sup ? "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾" : "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎";
                var sb = new StringBuilder();
                foreach (char ch in t)
                {
                    int k = from.IndexOf(ch);
                    if (k >= 0) { sb.Append(to[k]); continue; }
                    if (sup)
                    {
                        if (ch == 'n') sb.Append('ⁿ'); else if (ch == 'i') sb.Append('ⁱ'); else if (ch == 'x') sb.Append('ˣ');
                        else return t;
                    }
                    else
                    {
                        switch (ch) { case 'a': sb.Append('ₐ'); break; case 'e': sb.Append('ₑ'); break; case 'i': sb.Append('ᵢ'); break; case 'o': sb.Append('ₒ'); break; case 'x': sb.Append('ₓ'); break; default: return t; }
                    }
                }
                return sb.ToString();
            }

            static readonly Dictionary<string, string> LatexSymbols = new Dictionary<string, string>
            {
                {"circ","∘"},{"degree","°"},{"angle","∠"},{"triangle","△"},{"perp","⊥"},{"parallel","∥"},
                {"times","×"},{"cdot","·"},{"div","÷"},{"pm","±"},{"mp","∓"},{"le","≤"},{"leq","≤"},{"ge","≥"},{"geq","≥"},{"ne","≠"},{"neq","≠"},{"approx","≈"},{"equiv","≡"},{"sim","∽"},{"simeq","≃"},{"cong","≅"},{"propto","∝"},
                {"infty","∞"},{"partial","∂"},{"nabla","∇"},{"forall","∀"},{"exists","∃"},{"in","∈"},{"notin","∉"},{"subset","⊂"},{"subseteq","⊆"},{"supset","⊃"},{"supseteq","⊇"},{"cup","∪"},{"cap","∩"},{"emptyset","∅"},{"varnothing","∅"},
                {"to","→"},{"rightarrow","→"},{"leftarrow","←"},{"Rightarrow","⇒"},{"Leftarrow","⇐"},{"leftrightarrow","↔"},{"Leftrightarrow","⇔"},{"mapsto","↦"},{"uparrow","↑"},{"downarrow","↓"},
                {"cdots","…"},{"ldots","…"},{"dots","…"},{"vdots","⋮"},{"ddots","⋱"},{"prime","′"},
                {"because","∵"},{"therefore","∴"},{"sum","∑"},{"prod","∏"},{"int","∫"},
                {"alpha","α"},{"beta","β"},{"gamma","γ"},{"delta","δ"},{"epsilon","ε"},{"varepsilon","ε"},{"zeta","ζ"},{"eta","η"},{"theta","θ"},{"vartheta","ϑ"},{"iota","ι"},{"kappa","κ"},{"lambda","λ"},{"mu","μ"},{"nu","ν"},{"xi","ξ"},{"pi","π"},{"rho","ρ"},{"sigma","σ"},{"tau","τ"},{"upsilon","υ"},{"phi","φ"},{"varphi","φ"},{"chi","χ"},{"psi","ψ"},{"omega","ω"},
                {"Gamma","Γ"},{"Delta","Δ"},{"Theta","Θ"},{"Lambda","Λ"},{"Xi","Ξ"},{"Pi","Π"},{"Sigma","Σ"},{"Upsilon","Υ"},{"Phi","Φ"},{"Psi","Ψ"},{"Omega","Ω"},
            };

            public double[] BBox()
            {
                if (UseClip && ClipRect != null && ClipRect.Length == 4) return new[] { ClipRect[0], ClipRect[1], ClipRect[2], ClipRect[3] };
                var xs = new List<double>(); var ys = new List<double>();
                foreach (var sh in Shapes)
                {
                    if (sh.Kind == "line")
                    {
                        foreach (var p in sh.Pts) { xs.Add(p[0]); ys.Add(p[1]); }
                    }
                    else if (sh.Kind == "arc")
                    {
                        double a0r = sh.A0 * Math.PI / 180, a1r = sh.A1 * Math.PI / 180;
                        double cx = sh.P[0] - sh.R * Math.Cos(a0r), cy = sh.P[1] - sh.R * Math.Sin(a0r);
                        if (a1r < a0r) { var t = a0r; a0r = a1r; a1r = t; }
                        for (int t = 0; t < 33; t++)
                        {
                            double a = a0r + (a1r - a0r) * t / 32.0;
                            xs.Add(cx + sh.R * Math.Cos(a)); ys.Add(cy + sh.R * Math.Sin(a));
                        }
                        for (int k = 0; k < 4; k++)
                        {
                            double a = a0r + (a1r - a0r) * k / 3.0;
                            xs.Add(cx + sh.R * Math.Cos(a)); ys.Add(cy + sh.R * Math.Sin(a));
                        }
                    }
                    else if (sh.Kind == "circle")
                    {
                        xs.Add(sh.P[0] - sh.R); xs.Add(sh.P[0] + sh.R);
                        ys.Add(sh.P[1] - sh.R); ys.Add(sh.P[1] + sh.R);
                    }
                }
                double unitMm = UnitBp * BP_MM;
                foreach (var t in Texts)
                {
                    double w = 0.55 * t.Fs * BP_MM * t.Text.Length / unitMm;
                    double h = 0.50 * t.Fs * BP_MM / unitMm;
                    xs.Add(t.X - w / 2); xs.Add(t.X + w / 2);
                    ys.Add(t.Y - h / 2); ys.Add(t.Y + h / 2);
                }
                if (xs.Count == 0) return new[] { 0.0, 0.0, 1.0, 1.0 };
                return new[] { xs.Min(), ys.Min(), xs.Max(), ys.Max() };
            }
        }

        // ---------------- WSD 记录（对应 wsd_pure_builder.py） ----------------
        static readonly byte[] FalsePathMarker = { 0x0f, 0x33 };
        static readonly byte[] FalseTextMarker = { 0x09, 0x31 };

        static byte[] Sanitize(byte[] data)
        {
            if (data.Length <= 2) return data;
            var r = (byte[])data.Clone();
            int i = 2;
            while (i < r.Length - 1)
            {
                if ((r[i] == FalsePathMarker[0] && r[i + 1] == FalsePathMarker[1]) ||
                    (r[i] == FalseTextMarker[0] && r[i + 1] == FalseTextMarker[1]))
                {
                    r[i] = (byte)((r[i] + 1) & 0xFF);
                }
                else i++;
            }
            return r;
        }

        /// [改动] 开放折线 → EduEditor 的「线段」对象（ff00 开放路径 + 0x4701 LINE 段 + 单位矩阵）
        /// 实测：只有这种记录，EduEditor 的 图形属性→始端/末端线帽 才有效、能保存；
        /// 之前用的 cf10+0x4702(GON) 是「多边形」，线帽设置不生效（2026-12-19 用户视频反馈的 bug）。
        /// 0x0c 字节: [0]=线型(0 实线, 1... 虚线样式), [1]=线帽(高4位末端, 低4位始端: 0 无,1 扁平,2 圆角,3 尖角)
        static byte[] BuildLineRecord(List<double[]> points, int? linewidth = null, int lineType = 0)
        {
            int n = points.Count;
            if (n < 2) throw new ArgumentException("线段至少需要2个点");
            var rec = new List<byte>();
            rec.AddRange(Hex("0f33ff000704ffff"));      // 标记 + 开放路径类型 + 版本
            rec.AddRange(new byte[4]);                   // 0x08 颜色（调用方填）
            rec.Add((byte)(lineType & 0xff)); rec.Add(0x22); rec.Add(0); rec.Add(0);   // 0x0c 线型 + 线帽（0x22=两端圆角式）
            AddU32(rec, (uint)(linewidth ?? 80));        // 0x10 线宽
            rec.AddRange(Hex("0004000400010001000000"));  // 0x14..0x1e
            rec.AddRange(Hex("0147"));                   // 0x1f: 段类型 0x4701 LINE
            rec.Add(0x3f);                                // mflag: 6 个矩阵分量全有
            AddF32(rec, 1f); AddF32(rec, 0f); AddF32(rec, 0f); AddF32(rec, 1f); AddF32(rec, 0f); AddF32(rec, 0f);  // 单位矩阵 (a,b,c,d,tx,ty)
            AddU16(rec, n);
            foreach (var p in points) { AddI32(rec, Rnd(p[0])); AddI32(rec, Rnd(p[1])); }
            rec.Add(0x64);
            return rec.ToArray();
        }

        static byte[] BuildPolylineRecord(List<double[]> points, bool closed = true, int? linewidth = null, int lineType = 0)
        {
            int n = points.Count;
            if (n < 2) throw new ArgumentException("折线段至少需要2个点");
            var proto = Hex(TikzWsdData.PolylineProtoHex);
            var rec = new List<byte>(proto.Take(32));
            rec[0x02] = 0xCF; rec[0x03] = 0x10;               // 统一使用闭合形状类 0x10CF
            PutU32(rec, 0x0c, (uint)lineType);
            rec[0x14] = 0x00; rec[0x15] = 0x01; rec[0x16] = 0x00; rec[0x17] = 0x01;
            int nActual = closed ? n + 1 : n;
            var all = new List<double[]>(points);
            if (closed) all.Add(points[0]);
            if (linewidth.HasValue) PutU32(rec, 0x10, (uint)linewidth.Value);
            PutU16(rec, 0x1e, nActual);
            foreach (var p in all)
            {
                AddI32(rec, Rnd(p[0]));
                AddI32(rec, Rnd(p[1]));
            }
            rec.Add(0x64);
            return rec.ToArray();
        }

        static byte[] BuildArcRecord(double cx, double cy, double radius, double startAngle, double endAngle, int? linewidth = null, byte[] lineColorBgra = null, bool closed = false)
        {
            Func<double, double> toWsd = a =>
            {
                double wsd = Math.PI / 2 - a;
                while (wsd < 0) wsd += 2 * Math.PI;
                while (wsd >= 2 * Math.PI) wsd -= 2 * Math.PI;
                return wsd;
            };
            double angle1 = toWsd(startAngle), angle2 = toWsd(endAngle);
            double sweep = angle1 - angle2;
            if (sweep <= 0) sweep += 2 * Math.PI;
            var pts = new List<int[]>();
            for (int i = 0; i < 3; i++)
            {
                double t = i / 2.0;
                double a = angle2 + t * sweep;
                if (a >= 2 * Math.PI) a -= 2 * Math.PI;
                double x = cx + radius * Math.Sin(a);
                double y = cy - radius * Math.Cos(a);
                pts.Add(new[] { Rnd(x), Rnd(y) });
            }
            var rec = new List<byte>(new byte[85]);
            int p = 0;
            rec[0] = 0x0f; rec[1] = 0x33; p = 2;
            if (closed) rec[2] = 0xcf; else rec[2] = 0xff;
            rec[3] = 0x00; rec[4] = 0x07; rec[5] = 0x04; p = 6;
            rec[p] = 0xff; rec[p + 1] = 0xff; p += 2;
            var col = lineColorBgra ?? new byte[] { 0x01, 0xff, 0x00, 0x00 };
            rec[p] = col[0]; rec[p + 1] = col[1]; rec[p + 2] = col[2]; rec[p + 3] = col[3]; p += 4;
            rec[p] = 0; rec[p + 1] = (byte)(closed ? 0 : 0x22); rec[p + 2] = 0; rec[p + 3] = 0; p += 4;   // 0x0c 线型 + 线帽（0x22=两端圆角式；闭合弧不设）
            PutI32(rec, p, linewidth.HasValue ? linewidth.Value : 80); p += 4;
            rec[p] = 0x00; p += 1;
            PutU16(rec, p, closed ? 1 : 4); p += 2;
            if (closed)
            {
                rec[p] = 0x01; rec[p + 1] = 0x00; rec[p + 2] = 0x00; rec[p + 3] = 0x00; p += 4;
                rec[p] = 0x07; rec[p + 1] = 0x43; rec[p + 2] = 0x00; rec[p + 3] = 0x03; rec[p + 4] = 0x00; p += 5;
            }
            else
            {
                rec[p] = 0x04; rec[p + 1] = 0x00; rec[p + 2] = 0x01; rec[p + 3] = 0x00; p += 4;
                rec[p] = 0x01; rec[p + 1] = 0x00; rec[p + 2] = 0x00; rec[p + 3] = 0x00; p += 4;
                rec[p] = 0x07; rec[p + 1] = 0x43; rec[p + 2] = 0x00; rec[p + 3] = 0x03; rec[p + 4] = 0x00; p += 5;
            }
            foreach (var pt in pts)
            {
                PutI32(rec, p, pt[0]); p += 4;
                PutI32(rec, p, pt[1]); p += 4;
            }
            rec[p] = 0; rec[p + 1] = 0; rec[p + 2] = 0; rec[p + 3] = 0; p += 4;
            PutF32(rec, p, (float)radius); p += 4;
            PutF32(rec, p, (float)angle1); p += 4;
            PutF32(rec, p, (float)angle2); p += 4;
            PutI32(rec, p, Rnd(cx)); p += 4;
            PutI32(rec, p, Rnd(cy)); p += 4;
            rec[p] = 0x64; p += 1;
            if (closed) { rec[p] = 0; rec[p + 1] = 0; rec[p + 2] = 0; rec[p + 3] = 0; p += 4; }
            return rec.Take(p).ToArray();
        }

        static byte[] BuildEsPath(List<List<byte[]>> seglists, byte[] lineColorBgra, double lineWidthWsd, byte[] fillColorBgra = null, int fillAlpha = 0xff, int lineType = 0)
        {
            var p = new List<byte>();
            p.Add(0x0f); p.Add(0x33);                                   // _ES_PATH_TAG 0x330f
            p.Add(0xcf); p.Add(0x10); p.Add(0x07); p.Add(0x04);         // _ES_HDR4
            p.Add(0xff); p.Add(0xff);
            p.AddRange(lineColorBgra);
            AddU32(p, (uint)lineType);
            AddI32(p, Rnd(lineWidthWsd));
            p.Add((byte)(fillColorBgra != null ? 0x10 : 0x00));
            AddU16(p, seglists.Count);
            foreach (var shapeSegs in seglists)
            {
                AddI32(p, shapeSegs.Count);
                foreach (var seg in shapeSegs) p.AddRange(seg);
            }
            if (fillColorBgra != null)
            {
                byte[] fill;
                if (fillColorBgra.Length == 3) fill = new[] { fillColorBgra[0], fillColorBgra[1], fillColorBgra[2], (byte)(fillAlpha & 0xff) };
                else fill = fillColorBgra.Take(4).ToArray();
                p.Add(0x01); p.Add(0xff); p.AddRange(fill);
                p.Add(0x64);
            }
            else p.Add(0x64);
            return p.ToArray();
        }

        static byte[] BuildCirclePath(double cx, double cy, double radius, int? linewidth = null, byte[] lineColorBgra = null, byte[] fillColorBgra = null)
        {
            if (lineColorBgra == null) lineColorBgra = new byte[] { 0x00, 0x00, 0x00, 0xff };
            int lw = linewidth ?? 80;
            var seg = new List<byte>();
            seg.Add(0x84); seg.Add(0x42);          // 0x4284 (little-endian u16)
            seg.Add(0x00);
            seg.Add(0); seg.Add(0);                 // npts = 0
            Action<double> addF = v => { var a = BitConverter.GetBytes((float)v); seg.AddRange(a); };
            addF(radius); addF(cx); addF(cy); addF(0.0);
            return BuildEsPath(new List<List<byte[]>> { new List<byte[]> { seg.ToArray() } }, lineColorBgra, lw, fillColorBgra);
        }

        static byte[] BuildTextRecord(string text, double x, double y)
        {
            var rec = new List<byte>(Hex(TikzWsdData.TextNormalProtoHex));
            rec[0x15] = 0x0b;                                        // [改动 2026-12-25] 标签样式：用 EE「文字标注」Times New Roman 的字体槽 0x0b（原为 FS Math Type 的 0x4a）
            PutI32(rec, 0x0d, (int)x);                               // 坐标各 4 字节（和线段的一样）；只写低 16 位时，163 毫米以外的文字会绕回去
            PutI32(rec, 0x11, (int)y);
            byte[] textBytes = Encoding.Unicode.GetBytes(text);
            int nChars = textBytes.Length / 2;
            const int textStart = 0x26;
            int endOff = -1;
            for (int i = textStart; i + 1 < rec.Count; i++) if (rec[i] == 0x01 && rec[i + 1] == 0xff) { endOff = i; break; }
            if (endOff < 0) endOff = textStart + 4;
            int maxLen = endOff - textStart;
            if (textBytes.Length > maxLen)
            {
                int extra = textBytes.Length - maxLen;
                rec.InsertRange(endOff, new byte[extra]);
                endOff += extra;
                maxLen = endOff - textStart;
            }
            for (int i = 0; i < textBytes.Length; i++) rec[textStart + i] = textBytes[i];
            for (int i = textBytes.Length; i < maxLen; i++) rec[textStart + i] = 0;
            PutU16(rec, 0x18, (nChars << 8) | 0x01);
            rec[0x1c] |= 0x80;                                       // associated = true
            rec[0x1c] = (byte)((rec[0x1c] & 0xe0) | (4 & 0x0f));     // assoc_type = 4
            int assocB1d = 0x54;
            if ((assocB1d & 0x0F) != 0x04) assocB1d = ((assocB1d & 0x0F) << 4) | 0x04;
            rec[0x1d] = (byte)(assocB1d & 0xff);
            PutF32(rec, 0x1e, 0.5f);
            PutF32(rec, 0x22, 0.5f);
            return rec.ToArray();
        }

        // [改动 2026-12-23] EE 对「点」记录的位置敏感：必须放到记录流最后（实测：放在文字/原点标记之前会闪退）
        public static byte[] MoveNativePointsToEnd(byte[] sde)
        {
            if (sde == null || sde.Length < 85 + 74 + 149) return sde;
            int end = sde.Length - 74;
            byte[] sig = { 0x09, 0x31, 0x05, 0x00, 0x00, 0x04, 0xff, 0xff, 0x01, 0x60, 0x00, 0x01, 0x00 };
            var pts = new List<byte[]>();
            var rest = new List<byte>();
            int i = 85;
            while (i < end)
            {
                bool isPt = i + 149 <= end;
                if (isPt) for (int k = 0; k < sig.Length; k++) if (sde[i + k] != sig[k]) { isPt = false; break; }
                if (isPt) { var r = new byte[149]; Array.Copy(sde, i, r, 0, 149); pts.Add(r); i += 149; }
                else { rest.Add(sde[i]); i++; }
            }
            if (pts.Count == 0) return sde;
            var outb = new List<byte>(sde.Length);
            for (int k = 0; k < 85; k++) outb.Add(sde[k]);
            outb.AddRange(rest);
            if (pts.Count == 1)
            {
                outb.AddRange(pts[0]);
            }
            else
            {
                // [改动 2026-12-24] 多个 EE 原生「点」：EE 自己存多个点时是「每个点 33 字节头 + 一份共享尾巴（116 字节）」
                // （从 EE 自己存的多点 wsd / 复制的 SDE 里看到的）；两份完整 149B 记录会让 EE 粘贴闪退。
                // 共享尾巴里的 4 个坐标字段 = 所有点的包围盒中心。
                int minx = int.MaxValue, maxx = int.MinValue, miny = int.MaxValue, maxy = int.MinValue;
                foreach (var q in pts)
                {
                    int qx = BitConverter.ToInt32(q, 0x0d), qy = BitConverter.ToInt32(q, 0x11);
                    if (qx < minx) minx = qx; if (qx > maxx) maxx = qx;
                    if (qy < miny) miny = qy; if (qy > maxy) maxy = qy;
                }
                byte[] cx = BitConverter.GetBytes((minx + maxx) / 2), cy = BitConverter.GetBytes((miny + maxy) / 2);
                foreach (var q in pts) for (int k = 0; k < 33; k++) outb.Add(q[k]);
                var tail = new byte[116];
                Array.Copy(pts[0], 33, tail, 0, 116);
                cx.CopyTo(tail, 0); cy.CopyTo(tail, 4); cx.CopyTo(tail, 8); cy.CopyTo(tail, 12);
                outb.AddRange(tail);
            }
            for (int k = end; k < sde.Length; k++) outb.Add(sde[k]);
            return outb.ToArray();
        }

        // [改动 2026-12-23] EE 原生「点」对象（绘图→基本图形→点）的 WSD 记录模板（157 字节，取自 0.4.2 里手画的点存的 测试.wsd）
        // x/y 在 0x0d/0x11（位置）和 0x21/0x25、0x29/0x2d（包围盒）；颜色 0x15..0x18（BGR+alpha）
        const string NativePointProtoHex = "093105000004ffff0160000100b8560000781e00003d2e29ff00220000a0000000b8560000781e0000b8560000781e0000000c00320096000000000000ffff01000000000000010001000000b80b00000000000000900100009001000000fa000000000000140024000900000034089a0b3200320096009600c800c8002700000032003200fffeff04b70023006e00b70000000000";

        static byte[] BuildNativePointRecord(int x, int y, byte[] col)
        {
            var r = Hex(NativePointProtoHex);
            var bx = BitConverter.GetBytes(x); var by = BitConverter.GetBytes(y);
            bx.CopyTo(r, 0x0d); by.CopyTo(r, 0x11);
            bx.CopyTo(r, 0x21); by.CopyTo(r, 0x25);
            bx.CopyTo(r, 0x29); by.CopyTo(r, 0x2d);
            if (col != null && col.Length >= 4) { r[0x15] = col[0]; r[0x16] = col[1]; r[0x17] = col[2]; r[0x18] = col[3]; }
            return r;
        }

        class WsdBuilder
        {
            readonly List<byte[]> records = new List<byte[]>();
            public int Width, Height;

            public void AddPath(byte[] rec) { records.Add(Sanitize(rec)); }
            public void AddCircle(byte[] rec) { AddPath(rec); }
            public void AddText(byte[] rec) { records.Add(Sanitize(rec)); }

            public byte[] Build()
            {
                var tail = Hex(TikzWsdData.BlockTailHex);
                PutU32(tail, 0x08, (uint)Width);
                PutU32(tail, 0x0C, (uint)Height);
                var res = new List<byte>();
                res.AddRange(TikzWsdData.FileHeader);
                // 块头 <IIHHH: 0x10000000, 0, 0, recordCount, 0（14 字节）
                res.AddRange(new byte[] { 0x00, 0x00, 0x00, 0x10, 0, 0, 0, 0, 0, 0 });
                res.Add((byte)(records.Count & 0xff)); res.Add((byte)((records.Count >> 8) & 0xff));
                res.Add(0); res.Add(0);
                foreach (var r in records) res.AddRange(r);
                res.AddRange(tail);
                uint fileSize = (uint)(res.Count + 8);
                res.Add((byte)(fileSize & 0xff)); res.Add((byte)((fileSize >> 8) & 0xff));
                res.Add((byte)((fileSize >> 16) & 0xff)); res.Add((byte)((fileSize >> 24) & 0xff));
                res.Add(0xff); res.Add(0xff); res.Add(0xff); res.Add(0xff);
                return res.ToArray();
            }
        }

        // ---------------- 主入口 ----------------
        /// TikZ 文本 → WSD 文件字节；空图返回 null
        public static byte[] Convert(string tex, double padMm = 2.0, bool circlePoly = false)
        {
            if (string.IsNullOrWhiteSpace(tex)) return null;
            var tk = new TikZ(tex).Parse();
            double U = tk.UnitBp * BP_UNIT;
            var bb = tk.BBox();
            double x0 = bb[0], y0 = bb[1], x1 = bb[2], y1 = bb[3];
            double org = padMm * MM;
            int W = Rnd((x1 - x0) * U + 2 * org);
            int H = Rnd((y1 - y0) * U + 2 * org);
            if (W <= 0 || H <= 0 || W > 0xffffff || H > 0xffffff) return null;

            Func<double, double, double[]> P = (x, y) => new[] { org + (x - x0) * U, org + (y1 - y) * U };
            var b = new WsdBuilder { Width = W, Height = H };
            foreach (var sh in tk.Shapes)
            {
                if (sh.Kind == "line" && sh.Style.ContainsKey("fillShape"))
                {
                    // [改动 2026-12-21] \fill → 带填充的闭合多边形（坐标轴箭头）
                    var fpts = sh.Pts.Select(p => P(p[0], p[1])).ToList();
                    if (fpts.Count >= 3)
                    {
                        if (fpts[0][0] == fpts[fpts.Count - 1][0] && fpts[0][1] == fpts[fpts.Count - 1][1]) fpts.RemoveAt(fpts.Count - 1);
                        var seg = new List<byte>();
                        seg.Add(0x02); seg.Add(0x47); seg.Add(0x00);
                        seg.Add((byte)(fpts.Count & 0xff)); seg.Add((byte)((fpts.Count >> 8) & 0xff));
                        foreach (var fpt in fpts) { AddI32(seg, Rnd(fpt[0])); AddI32(seg, Rnd(fpt[1])); }
                        var fcol = Bgra(ColOf(tk, sh.Style));
                        if (sh.Style.ContainsKey("falpha")) fcol[3] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round(255 * System.Convert.ToDouble(sh.Style["falpha"]))));
                        var lcol = (byte[])fcol.Clone();
                        lcol[3] = 0x40;
                        var srec = BuildEsPath(new List<List<byte[]>> { new List<byte[]> { seg.ToArray() } }, lcol, 1, fcol);
                        b.AddPath(srec);
                    }
                }
                else if (sh.Kind == "line")
                {
                    var pts = sh.Pts.Select(p => P(p[0], p[1])).ToList();
                    int lw = 80;   // [改动 2026-12-20] 导出默认 0.2mm 线宽（晚上测试：0x10 = 80 → EE「宽度 0.20 毫米」）
                    int lt = (bool)sh.Style["dot"] ? 1 : (bool)sh.Style["dash"] ? 3 : 0;   // [改动 2026-12-22] EE 线型：1=点线，3=虚线（短虚线，1mm 左右，接近画板 3.6bp/2.4bp 的虚线）
                    // [改动] 开放折线 → ff00+0x4701 线段（线帽可调）；闭合多边形（cycle，首尾点相同）仍用 cf10+0x4702
                    bool closedPoly = pts.Count >= 4 && pts[0][0] == pts[pts.Count - 1][0] && pts[0][1] == pts[pts.Count - 1][1];
                    var rec = closedPoly ? BuildPolylineRecord(pts, false, lw, lt) : BuildLineRecord(pts, lw, lt);
                    var col = Bgra(ColOf(tk, sh.Style));
                    if (sh.Style.ContainsKey("alpha")) col[3] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round(255 * System.Convert.ToDouble(sh.Style["alpha"]))));
                    rec[0x08] = col[0]; rec[0x09] = col[1]; rec[0x0a] = col[2]; rec[0x0b] = col[3];
                    b.AddPath(rec);
                }
                else if (sh.Kind == "arc")
                {
                    double a0r = sh.A0 * Math.PI / 180;
                    double cx = sh.P[0] - sh.R * Math.Cos(a0r);
                    double cy = sh.P[1] - sh.R * Math.Sin(a0r);
                    var w = P(cx, cy);
                    var col = Bgra(ColOf(tk, sh.Style));
                    if (sh.Style.ContainsKey("alpha")) col[3] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round(255 * System.Convert.ToDouble(sh.Style["alpha"]))));
                    b.AddPath(BuildArcRecord(w[0], w[1], sh.R * U, a0r, sh.A1 * Math.PI / 180,
                        80, col, false));   // [改动 2026-12-20] 默认 0.2mm
                }
                else if (sh.Kind == "circle")
                {
                    var w = P(sh.P[0], sh.P[1]);
                    var col = Bgra(ColOf(tk, sh.Style));
                    int lw = 80;   // [改动 2026-12-20] 默认 0.2mm
                    if (sh.Style.ContainsKey("gsPoint"))
                    {
                        // [改动 2026-12-23] GeoSketch 的点 → EE 原生「点」对象（09 31 05 00 记录）
                        b.AddPath(BuildNativePointRecord((int)Math.Round(w[0]), (int)Math.Round(w[1]), col));
                    }
                    else if (circlePoly)
                    {
                        var pts = new List<double[]>();
                        for (int t = 0; t < 72; t++)
                        {
                            double a = t * Math.PI / 36;
                            pts.Add(P(sh.P[0] + sh.R * Math.Cos(a), sh.P[1] + sh.R * Math.Sin(a)));
                        }
                        pts.Add(pts[0]);
                        var rec = BuildPolylineRecord(pts, false, lw, 0);
                        rec[0x08] = col[0]; rec[0x09] = col[1]; rec[0x0a] = col[2]; rec[0x0b] = col[3];
                        b.AddPath(rec);
                    }
                    else b.AddCircle(BuildCirclePath(w[0], w[1], sh.R * U, lw, col, FillOf(tk, sh.Style)));
                }
            }
            foreach (var t in tk.Texts)
            {
                var w = P(t.X, t.Y);
                b.AddText(BuildTextRecord(t.Text, w[0], w[1]));
            }
            return b.Build();
        }

        static byte[] FillOf(TikZ tk, Dictionary<string, object> style)
        {
            if (!style.ContainsKey("fill")) return null;
            string name = style["fill"] as string;
            if (name != null && tk.Colors.ContainsKey(name)) return Bgra(tk.Colors[name]);
            return null;
        }

        // [改动] EduEditor 自己的剪贴板图形格式「SDE Graphics」：
        //   73 字节固定头（字体等）+ 画布宽/高(u32×2) + 记录数(u32) + 记录区(与 WSD 记录相同) + 74 字节 0
        //   实测：把它放上剪贴板，EduEditor 里 Ctrl+V 直接粘出可编辑图形（不是文件图标）
        const string SdeHeaderHex = "04370800020400000004000000010001002e019100fffeff0c4600530020004d0061007400680020005400790070006500fffeff004a004a0002009100020000000000000000000000";

        static string MathSdeHeaderHex = "043708000204000000040000000100010029011101fffeff0f540069006d006500730020004e0065007700200052006f006d0061006e00fffeff000b000b002200110102000000840300000000f5210000a91a00001c280000bd22000001000000";   // [改动 2026-12-25] EE「文字标注·数学」自己的 97 字节 SDE 头（count 在 0x5d）

        public static byte[] SdeGraphics(byte[] wsd)
        {
            if (wsd == null) return null;
            int hdrLen = TikzWsdData.FileHeader.Length;
            int recStart = hdrLen + 14;
            int recEnd = wsd.Length - 128;
            if (wsd.Length < hdrLen + 14 + 120 + 8 || recEnd <= recStart) return null;
            int count = wsd[hdrLen + 10] | (wsd[hdrLen + 11] << 8);
            uint W = (uint)(wsd[recEnd + 8] | (wsd[recEnd + 9] << 8) | (wsd[recEnd + 10] << 16) | (wsd[recEnd + 11] << 24));
            uint H = (uint)(wsd[recEnd + 12] | (wsd[recEnd + 13] << 8) | (wsd[recEnd + 14] << 16) | (wsd[recEnd + 15] << 24));
            var outb = new List<byte>();
            // [改动 2026-12-25] 改用 EE「文字标注·数学」的 97 字节头（Times New Roman），不再用 FS Math Type 的 85 字节头
            var mh = Hex(MathSdeHeaderHex);
            BitConverter.GetBytes((uint)count).CopyTo(mh, 0x5d);
            outb.AddRange(mh);
            for (int i = recStart; i < recEnd; i++) outb.Add(wsd[i]);
            for (int i = 0; i < 74; i++) outb.Add(0);
            return outb.ToArray();
        }

        /// [改动 2026-12-21] TikZ 文字 → 给 JS 算原生坐标系的「大小/位置」：返回 "x0,y0,x1,y1,U"（world 包围盒 + 每 world 单位的 WSD 数）
        public static string BoxJson(string tex)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(tex)) return "";
                var tk = new TikZ(tex).Parse();
                var bb = tk.BBox();
                double U = tk.UnitBp * BP_UNIT;
                var ci = System.Globalization.CultureInfo.InvariantCulture;
                return bb[0].ToString("R", ci) + "," + bb[1].ToString("R", ci) + "," + bb[2].ToString("R", ci) + "," + bb[3].ToString("R", ci) + "," + U.ToString("R", ci);
            }
            catch { return ""; }
        }

        /// [改动 2026-12-21] 有坐标系时：不追加原生坐标系，只在画板 world (0,0) 对应位置加一个「O」文字标注（原点），
        /// 用户照它在 EE 里手动画原生坐标系（或自行对齐）。
        public static byte[] AppendOriginMark(byte[] sde, int x, int y)
        {
            if (sde == null || sde.Length < 200) return sde;
            const int hdr = 73;
            if (hdr + 12 >= sde.Length) return sde;
            uint count = BitConverter.ToUInt32(sde, hdr + 8);
            int recEnd = sde.Length - 74;
            if (recEnd <= hdr + 12) return sde;
            var dot = BuildNativePointRecord(x, y, new byte[] { 0x00, 0x00, 0x00, 0xff });   // [改动 2026-12-24] 原点：EE 原生「点」对象
            var rec = BuildTextRecord("O", x - 1600, y + 250);   // O 标签往左下方偏一点，别压在小黑点上
            var outb = new List<byte>(sde.Length + rec.Length + dot.Length + 8);
            for (int i = 0; i < hdr + 8; i++) outb.Add(sde[i]);
            AddU32(outb, count + 2);
            for (int i = hdr + 12; i < recEnd; i++) outb.Add(sde[i]);
            outb.AddRange(dot);
            outb.AddRange(rec);
            for (int i = recEnd; i < sde.Length; i++) outb.Add(sde[i]);
            return outb.ToArray();
        }

        /// [改动 2026-12-21] 往 SDE Graphics 的记录区末尾追加一条 EE 原生「坐标轴和曲线」记录（count+1）。
        /// axesBox = "x0,y0,x1,y1"：改这条记录里的范围框（原生块偏移 0x1d/0x21/0x25/0x29 四个 i32），
        /// 让原生坐标系的大小/位置跟 GeoSketch 的坐标系一致（原点也对齐）。空 = 用块里的默认值。
        public static byte[] AppendNativeAxes(byte[] sde, string axesBox = null, string tickUnit = null)
        {
            if (sde == null || sde.Length < 200) return sde;
            const int hdr = 73;                       // SdeHeaderHex 的字节数
            if (hdr + 12 >= sde.Length) return sde;
            uint count = BitConverter.ToUInt32(sde, hdr + 8);
            int recEnd = sde.Length - 74;             // 末尾 74 个 0 之前
            if (recEnd <= hdr + 12) return sde;
            var rec = (byte[])EeAxesNative.AxesRecord.Clone();
            if (!string.IsNullOrEmpty(axesBox))
            {
                var parts = axesBox.Split(',');
                if (parts.Length == 4)
                {
                    var offs = new[] { 0x1d, 0x21, 0x25, 0x29 };
                    for (int k = 0; k < 4; k++)
                    {
                        int v;
                        if (int.TryParse(parts[k], out v)) { var vb = BitConverter.GetBytes(v); for (int j = 0; j < 4; j++) rec[offs[k] + j] = vb[j]; }
                    }
                }
            }
            if (!string.IsNullOrEmpty(tickUnit))
            {
                double tv;
                if (double.TryParse(tickUnit, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out tv))
                {
                    int val = (int)Math.Round(tv * 10000);
                    var vb = BitConverter.GetBytes(val);
                    foreach (var off in new[] { 0x35, 0x41 })
                        for (int j = 0; j < 4; j++) rec[off + j] = vb[j];   // 刻度单位（与画板「刻度间距」一致；0=自动）
                }
            }
            var outb = new List<byte>(sde.Length + rec.Length + 4);
            for (int i = 0; i < hdr + 8; i++) outb.Add(sde[i]);
            AddU32(outb, count + 1);
            for (int i = hdr + 12; i < recEnd; i++) outb.Add(sde[i]);
            outb.AddRange(rec);
            for (int i = recEnd; i < sde.Length; i++) outb.Add(sde[i]);
            return outb.ToArray();
        }

        static double[] ColOf(TikZ tk, Dictionary<string, object> style)
        {
            string name = style.ContainsKey("color") ? style["color"] as string : "black";
            if (name != null && tk.Colors.ContainsKey(name)) return tk.Colors[name];
            return new[] { 0.0, 0.0, 0.0 };
        }
    }
}
