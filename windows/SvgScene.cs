using System;
using System.Collections.Generic;
using System.Globalization;
using System.Xml;

namespace GeoSketch
{
    /// 把 GeoSketch 导出的 SVG 拆成一个个要画的东西（路径、图片、文字），坐标都已经变换到画面上（单位 pt，y 向下）。
    /// 只认 GeoSketch 自己写出的那部分 SVG（见 SVGSurface.swift）。不碰系统接口（tests/ 里可以在 Mac 上测）；
    /// 画成 EMF 的部分在 EmfRenderer.cs
    sealed class SvgScene
    {
        public double Width, Height;
        public readonly List<Item> Items = new List<Item>();

        public struct Pt { public double X, Y; public Pt(double x, double y) { X = x; Y = y; } }
        public enum Seg { Move, Line, Cubic, Close }

        /// 一条路径：Move、Line 各一个点，Cubic 三个点（两个控制点和终点），Close 没有点
        public sealed class Shape
        {
            public readonly List<Seg> Kinds = new List<Seg>();
            public readonly List<Pt> Points = new List<Pt>();
            public bool EvenOdd;
        }

        public struct Paint { public byte R, G, B; public double A; }

        public sealed class Run { public string Text; public double Size, Dy; public bool Italic; }

        public sealed class Item
        {
            public Shape Shape;
            public Paint? Fill, Stroke;
            public double StrokeWidth = 1;
            public double[] Dash;
            public string Cap, Join;
            /// 裁剪：每条路径都要满足（取交集）
            public readonly List<Shape> Clip = new List<Shape>();
            /// 图片：PNG 和把单位正方形变到画面上的矩阵
            public byte[] Image;
            public double ImageOpacity = 1;
            /// 文字：基线左端在矩阵的原点
            public List<Run> Text;
            public string Font;
            public double[] Matrix;
        }

        // MARK: 读入

        public static SvgScene Parse(string svg)
        {
            var doc = new XmlDocument { XmlResolver = null };
            doc.LoadXml(svg);
            var root = doc.DocumentElement;
            var scene = new SvgScene { Width = Length(root.GetAttribute("width")), Height = Length(root.GetAttribute("height")) };
            var clips = new Dictionary<string, XmlElement>();
            foreach (XmlNode n in root.GetElementsByTagName("clipPath"))
                if (n is XmlElement e && e.HasAttribute("id")) clips[e.GetAttribute("id")] = e;
            scene.Walk(root, Identity, clips);
            return scene;
        }

        static readonly double[] Identity = { 1, 0, 0, 1, 0, 0 };

        void Walk(XmlElement parent, double[] m, Dictionary<string, XmlElement> clips)
        {
            foreach (XmlNode node in parent.ChildNodes)
            {
                if (!(node is XmlElement e)) continue;
                switch (e.LocalName)
                {
                    case "defs": case "metadata": case "clipPath": case "title": case "desc": continue;
                    case "g": case "svg": case "a": Walk(e, Multiply(Transform(e), m), clips); continue;
                }
                var item = Read(e, m);
                if (item == null) continue;
                AddClip(item, e.GetAttribute("clip-path"), clips, 0);
                Items.Add(item);
            }
        }

        /// clip-path="url(#clip3)"：裁剪路径，以及它自己的上一层裁剪
        static void AddClip(Item item, string attr, Dictionary<string, XmlElement> clips, int depth)
        {
            if (depth > 20 || string.IsNullOrEmpty(attr)) return;
            var id = attr.Trim();
            if (!id.StartsWith("url(#") || !id.EndsWith(")")) return;
            id = id.Substring(5, id.Length - 6);
            if (!clips.TryGetValue(id, out var clip)) return;
            foreach (XmlNode n in clip.ChildNodes)
                if (n is XmlElement c && Geometry(c, Multiply(Transform(c), Identity)) is Shape s) item.Clip.Add(s);
            AddClip(item, clip.GetAttribute("clip-path"), clips, depth + 1);
        }

        static Item Read(XmlElement e, double[] parent)
        {
            var m = Multiply(Transform(e), parent);
            double opacity = Number(e.GetAttribute("opacity"), 1);
            if (e.LocalName == "image")
            {
                var href = e.GetAttribute("href", "http://www.w3.org/1999/xlink");
                if (string.IsNullOrEmpty(href)) href = e.GetAttribute("href");
                var i = href.IndexOf("base64,", StringComparison.Ordinal);
                if (i < 0) return null;
                double x = Number(e.GetAttribute("x"), 0), y = Number(e.GetAttribute("y"), 0);
                double w = Number(e.GetAttribute("width"), 1), h = Number(e.GetAttribute("height"), 1);
                return new Item { Image = Convert.FromBase64String(href.Substring(i + 7)), ImageOpacity = opacity, Matrix = Multiply(new[] { w, 0, 0, h, x, y }, m) };
            }
            if (e.LocalName == "text")
            {
                var runs = new List<Run>();
                double size = Number(e.GetAttribute("font-size"), 16);
                bool italic = e.GetAttribute("font-style") == "italic";
                foreach (XmlNode n in e.ChildNodes)
                {
                    if (n is XmlText || n is XmlWhitespace || n is XmlSignificantWhitespace) runs.Add(new Run { Text = n.Value, Size = size, Italic = italic });
                    else if (n is XmlElement t && t.LocalName == "tspan")
                        runs.Add(new Run { Text = t.InnerText, Size = Number(t.GetAttribute("font-size"), size), Dy = Number(t.GetAttribute("dy"), 0), Italic = t.GetAttribute("font-style") == "italic" || italic });
                }
                var at = e.HasAttribute("transform") ? m : Multiply(new double[] { 1, 0, 0, 1, Number(e.GetAttribute("x"), 0), Number(e.GetAttribute("y"), 0) }, parent);
                return new Item { Text = runs, Font = e.GetAttribute("font-family"), Fill = Color(e, "fill", opacity) ?? new Paint { A = opacity }, Matrix = at };
            }
            var shape = Geometry(e, m);
            if (shape == null) return null;
            // SVG 的默认值：填充黑色，不描边；线（line、polyline）不填充
            var fill = e.LocalName == "line" || e.LocalName == "polyline" && !e.HasAttribute("fill") ? null : Color(e, "fill", opacity, defaultBlack: true);
            var stroke = Color(e, "stroke", opacity);
            if (fill == null && stroke == null) return null;
            var k = Math.Sqrt(Math.Abs(m[0] * m[3] - m[1] * m[2]));
            var item = new Item
            {
                Shape = shape, Fill = fill, Stroke = stroke,
                StrokeWidth = Number(e.GetAttribute("stroke-width"), 1) * k,
                Cap = e.GetAttribute("stroke-linecap"), Join = e.GetAttribute("stroke-linejoin"),
            };
            var dash = e.GetAttribute("stroke-dasharray");
            if (!string.IsNullOrEmpty(dash) && dash != "none")
            {
                var d = Numbers(dash);
                if (d.Count > 0 && d.Exists(v => v > 0)) item.Dash = d.ConvertAll(v => v * k).ToArray();
            }
            return item;
        }

        /// 形状元素的几何（已经乘上矩阵）
        static Shape Geometry(XmlElement e, double[] m)
        {
            var s = new Shape { EvenOdd = e.GetAttribute("fill-rule") == "evenodd" || e.GetAttribute("clip-rule") == "evenodd" };
            double A(string name) => Number(e.GetAttribute(name), 0);
            switch (e.LocalName)
            {
                case "path": PathData(e.GetAttribute("d"), s); break;
                case "rect":
                    double x = A("x"), y = A("y"), w = A("width"), h = A("height");
                    s.Move(x, y); s.Line(x + w, y); s.Line(x + w, y + h); s.Line(x, y + h); s.Close();
                    break;
                case "circle": Ellipse(s, A("cx"), A("cy"), A("r"), A("r")); break;
                case "ellipse": Ellipse(s, A("cx"), A("cy"), A("rx"), A("ry")); break;
                case "line": s.Move(A("x1"), A("y1")); s.Line(A("x2"), A("y2")); break;
                case "polyline":
                case "polygon":
                    var p = Numbers(e.GetAttribute("points"));
                    for (var i = 0; i + 1 < p.Count; i += 2) { if (i == 0) s.Move(p[0], p[1]); else s.Line(p[i], p[i + 1]); }
                    if (e.LocalName == "polygon") s.Close();
                    break;
                default: return null;
            }
            if (s.Kinds.Count == 0) return null;
            for (var i = 0; i < s.Points.Count; i++) s.Points[i] = Apply(m, s.Points[i]);
            return s;
        }

        static void Ellipse(Shape s, double cx, double cy, double rx, double ry)
        {
            const double k = 0.5522847498307936;   // 四段三次曲线逼近圆
            s.Move(cx + rx, cy);
            s.Cubic(cx + rx, cy + k * ry, cx + k * rx, cy + ry, cx, cy + ry);
            s.Cubic(cx - k * rx, cy + ry, cx - rx, cy + k * ry, cx - rx, cy);
            s.Cubic(cx - rx, cy - k * ry, cx - k * rx, cy - ry, cx, cy - ry);
            s.Cubic(cx + k * rx, cy - ry, cx + rx, cy - k * ry, cx + rx, cy);
            s.Close();
        }

        // MARK: 路径数据（M L H V C S Q T A Z，大小写都认）

        public static void PathData(string d, Shape s)
        {
            var t = new Tokens(d ?? "");
            double cx = 0, cy = 0, sx = 0, sy = 0;     // 当前点、子路径起点
            double lcx = 0, lcy = 0; char last = ' ';  // 上一个控制点（S、T 用）
            char cmd = ' ';
            while (true)
            {
                var c = t.Command();
                if (c != '\0') cmd = c; else if (!t.HasNumber) break;
                if (cmd == ' ') break;
                bool rel = char.IsLower(cmd);
                double ox = rel ? cx : 0, oy = rel ? cy : 0;
                switch (char.ToUpperInvariant(cmd))
                {
                    case 'M':
                        cx = ox + t.Num(); cy = oy + t.Num(); s.Move(cx, cy); sx = cx; sy = cy;
                        cmd = rel ? 'l' : 'L';   // M 后面接着的坐标对当作 L
                        break;
                    case 'L': cx = ox + t.Num(); cy = oy + t.Num(); s.Line(cx, cy); break;
                    case 'H': cx = ox + t.Num(); s.Line(cx, cy); break;
                    case 'V': cy = oy + t.Num(); s.Line(cx, cy); break;
                    case 'C':
                    {
                        double x1 = ox + t.Num(), y1 = oy + t.Num(), x2 = ox + t.Num(), y2 = oy + t.Num();
                        cx = ox + t.Num(); cy = oy + t.Num();
                        s.Cubic(x1, y1, x2, y2, cx, cy); lcx = x2; lcy = y2;
                        break;
                    }
                    case 'S':
                    {
                        double x1 = "CS".IndexOf(char.ToUpperInvariant(last)) >= 0 ? 2 * cx - lcx : cx;
                        double y1 = "CS".IndexOf(char.ToUpperInvariant(last)) >= 0 ? 2 * cy - lcy : cy;
                        double x2 = ox + t.Num(), y2 = oy + t.Num();
                        cx = ox + t.Num(); cy = oy + t.Num();
                        s.Cubic(x1, y1, x2, y2, cx, cy); lcx = x2; lcy = y2;
                        break;
                    }
                    case 'Q':
                    {
                        double qx = ox + t.Num(), qy = oy + t.Num(), x = ox + t.Num(), y = oy + t.Num();
                        Quad(s, cx, cy, qx, qy, x, y); cx = x; cy = y; lcx = qx; lcy = qy;
                        break;
                    }
                    case 'T':
                    {
                        double qx = "QT".IndexOf(char.ToUpperInvariant(last)) >= 0 ? 2 * cx - lcx : cx;
                        double qy = "QT".IndexOf(char.ToUpperInvariant(last)) >= 0 ? 2 * cy - lcy : cy;
                        double x = ox + t.Num(), y = oy + t.Num();
                        Quad(s, cx, cy, qx, qy, x, y); cx = x; cy = y; lcx = qx; lcy = qy;
                        break;
                    }
                    case 'A':
                    {
                        double rx = t.Num(), ry = t.Num(), rot = t.Num(); bool large = t.Num() != 0, sweep = t.Num() != 0;
                        double x = ox + t.Num(), y = oy + t.Num();
                        Arc(s, cx, cy, rx, ry, rot, large, sweep, x, y); cx = x; cy = y;
                        break;
                    }
                    case 'Z': s.Close(); cx = sx; cy = sy; cmd = ' '; break;
                    default: return;
                }
                last = cmd == ' ' ? 'Z' : cmd;
                if (t.Failed) return;
            }
        }

        static void Quad(Shape s, double x0, double y0, double qx, double qy, double x, double y) =>
            s.Cubic(x0 + 2.0 / 3 * (qx - x0), y0 + 2.0 / 3 * (qy - y0), x + 2.0 / 3 * (qx - x), y + 2.0 / 3 * (qy - y), x, y);

        /// SVG 的椭圆弧 → 若干段三次曲线（按 SVG 规范附录里的端点到圆心的换算）
        static void Arc(Shape s, double x1, double y1, double rx, double ry, double rotDeg, bool large, bool sweep, double x2, double y2)
        {
            if (rx == 0 || ry == 0) { s.Line(x2, y2); return; }
            rx = Math.Abs(rx); ry = Math.Abs(ry);
            double phi = rotDeg * Math.PI / 180, cos = Math.Cos(phi), sin = Math.Sin(phi);
            double dx = (x1 - x2) / 2, dy = (y1 - y2) / 2;
            double x1p = cos * dx + sin * dy, y1p = -sin * dx + cos * dy;
            double lam = x1p * x1p / (rx * rx) + y1p * y1p / (ry * ry);
            if (lam > 1) { var r = Math.Sqrt(lam); rx *= r; ry *= r; }
            double num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p, den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
            double co = (large == sweep ? -1 : 1) * Math.Sqrt(Math.Max(0, num / den));
            double cxp = co * rx * y1p / ry, cyp = -co * ry * x1p / rx;
            double cx = cos * cxp - sin * cyp + (x1 + x2) / 2, cy = sin * cxp + cos * cyp + (y1 + y2) / 2;
            double Ang(double ux, double uy, double vx, double vy) => Math.Atan2(ux * vy - uy * vx, ux * vx + uy * vy);
            double t1 = Ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
            double dt = Ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
            if (!sweep && dt > 0) dt -= 2 * Math.PI; else if (sweep && dt < 0) dt += 2 * Math.PI;
            int n = (int)Math.Ceiling(Math.Abs(dt) / (Math.PI / 2) - 1e-9);
            double step = dt / Math.Max(1, n), k = 4.0 / 3 * Math.Tan(step / 4);
            Pt P(double a) => new Pt(cx + rx * Math.Cos(a) * cos - ry * Math.Sin(a) * sin, cy + rx * Math.Cos(a) * sin + ry * Math.Sin(a) * cos);
            Pt D(double a) => new Pt(-rx * Math.Sin(a) * cos - ry * Math.Cos(a) * sin, -rx * Math.Sin(a) * sin + ry * Math.Cos(a) * cos);
            for (var i = 0; i < Math.Max(1, n); i++)
            {
                double a = t1 + i * step, b = a + step;
                Pt pa = P(a), pb = P(b), da = D(a), db = D(b);
                s.Cubic(pa.X + k * da.X, pa.Y + k * da.Y, pb.X - k * db.X, pb.Y - k * db.Y, pb.X, pb.Y);
            }
        }

        /// 路径数据的读取：命令字母和数字（1e-5、.5、-.5 这类写法都认）
        sealed class Tokens
        {
            readonly string s; int i;
            public bool Failed;
            public Tokens(string s) { this.s = s; }
            void Skip() { while (i < s.Length && (char.IsWhiteSpace(s[i]) || s[i] == ',')) i++; }
            public char Command()
            {
                Skip();
                if (i < s.Length && char.IsLetter(s[i]) && s[i] != 'e' && s[i] != 'E') return s[i++];
                return '\0';
            }
            public bool HasNumber { get { Skip(); return i < s.Length && (char.IsDigit(s[i]) || s[i] == '-' || s[i] == '+' || s[i] == '.'); } }
            public double Num()
            {
                Skip();
                int start = i;
                if (i < s.Length && (s[i] == '-' || s[i] == '+')) i++;
                bool dot = false;
                while (i < s.Length && (char.IsDigit(s[i]) || (s[i] == '.' && !dot))) { if (s[i] == '.') dot = true; i++; }
                if (i < s.Length && (s[i] == 'e' || s[i] == 'E') && i + 1 < s.Length && (char.IsDigit(s[i + 1]) || s[i + 1] == '-' || s[i + 1] == '+'))
                {
                    i += 2;
                    while (i < s.Length && char.IsDigit(s[i])) i++;
                }
                if (double.TryParse(s.Substring(start, i - start), NumberStyles.Float, CultureInfo.InvariantCulture, out var v)) return v;
                Failed = true; i = s.Length;
                return 0;
            }
        }

        // MARK: 属性

        static Paint? Color(XmlElement e, string kind, double opacity, bool defaultBlack = false)
        {
            var v = e.GetAttribute(kind).Trim();
            if (v == "none") return null;
            if (v == "") { if (!defaultBlack) return null; v = "#000000"; }
            if (!v.StartsWith("#")) return defaultBlack || v != "" ? new Paint { A = opacity * Number(e.GetAttribute(kind + "-opacity"), 1) } : (Paint?)null;
            var h = v.Substring(1);
            if (h.Length == 3) h = new string(new[] { h[0], h[0], h[1], h[1], h[2], h[2] });
            if (h.Length != 6 || !int.TryParse(h, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var rgb)) return null;
            return new Paint { R = (byte)(rgb >> 16), G = (byte)(rgb >> 8), B = (byte)rgb, A = opacity * Number(e.GetAttribute(kind + "-opacity"), 1) };
        }

        /// transform="matrix(a b c d e f)"，也认 translate、scale、rotate
        static double[] Transform(XmlElement e)
        {
            var t = e.GetAttribute("transform");
            var m = Identity;
            var i = 0;
            while (i < t.Length)
            {
                var open = t.IndexOf('(', i);
                if (open < 0) break;
                var close = t.IndexOf(')', open);
                if (close < 0) break;
                var name = t.Substring(i, open - i).Trim().TrimStart(',').Trim();
                var a = Numbers(t.Substring(open + 1, close - open - 1));
                double[] step = null;
                switch (name)
                {
                    case "matrix": if (a.Count == 6) step = a.ToArray(); break;
                    case "translate": step = new[] { 1, 0, 0, 1, a.Count > 0 ? a[0] : 0, a.Count > 1 ? a[1] : 0 }; break;
                    case "scale": step = new[] { a.Count > 0 ? a[0] : 1, 0, 0, a.Count > 1 ? a[1] : (a.Count > 0 ? a[0] : 1), 0, 0 }; break;
                    case "rotate":
                        if (a.Count > 0) { double r = a[0] * Math.PI / 180; step = new[] { Math.Cos(r), Math.Sin(r), -Math.Sin(r), Math.Cos(r), 0, 0 }; }
                        break;
                }
                if (step != null) m = Multiply(step, m);   // 左边的变换最后作用：先做右边的
                i = close + 1;
            }
            return m;
        }

        /// 先做 a，再做 b（矩阵都是 [a b c d e f]，x' = a·x + c·y + e）
        public static double[] Multiply(double[] a, double[] b) => new[]
        {
            a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3],
            a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3],
            a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5],
        };

        public static Pt Apply(double[] m, Pt p) => new Pt(m[0] * p.X + m[2] * p.Y + m[4], m[1] * p.X + m[3] * p.Y + m[5]);

        static double Length(string s)
        {
            s = (s ?? "").Trim();
            foreach (var unit in new[] { "pt", "px" }) if (s.EndsWith(unit)) s = s.Substring(0, s.Length - unit.Length);
            return Number(s, 0);
        }

        static double Number(string s, double fallback) =>
            double.TryParse((s ?? "").Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : fallback;

        static List<double> Numbers(string s)
        {
            var t = new Tokens(s ?? "");
            var o = new List<double>();
            while (t.HasNumber && !t.Failed) o.Add(t.Num());
            return o;
        }
    }

    static class SvgShapeExtensions
    {
        public static void Move(this SvgScene.Shape s, double x, double y) { s.Kinds.Add(SvgScene.Seg.Move); s.Points.Add(new SvgScene.Pt(x, y)); }
        public static void Line(this SvgScene.Shape s, double x, double y) { s.Kinds.Add(SvgScene.Seg.Line); s.Points.Add(new SvgScene.Pt(x, y)); }
        public static void Cubic(this SvgScene.Shape s, double x1, double y1, double x2, double y2, double x, double y)
        {
            s.Kinds.Add(SvgScene.Seg.Cubic);
            s.Points.Add(new SvgScene.Pt(x1, y1)); s.Points.Add(new SvgScene.Pt(x2, y2)); s.Points.Add(new SvgScene.Pt(x, y));
        }
        public static void Close(this SvgScene.Shape s) => s.Kinds.Add(SvgScene.Seg.Close);
    }
}
