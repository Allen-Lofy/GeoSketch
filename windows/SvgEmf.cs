using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Xml.Linq;

namespace GeoSketch
{
    /// 把 GeoSketch 导出的 SVG（结构很窄：g/line/circle/ellipse/rect/polygon/polyline/path/text/image）
    /// 用 GDI+ 画进一张 EMF 图元文件，好放进剪贴板给 Word / WPS 当矢量图。
    static class SvgEmf
    {
        const float PtToMm = 25.4f / 72f;

        public static Metafile Render(string svg, out float widthPt, out float heightPt, float extra = 0f)
        {
            var doc = XDocument.Parse(svg);
            var root = doc.Root;
            widthPt = Len(root.Attribute("width")?.Value, 320f);
            heightPt = Len(root.Attribute("height")?.Value, 240f);
            var vb = Nums(root.Attribute("viewBox")?.Value);
            float vx = vb.Count == 4 ? vb[0] : 0, vy = vb.Count == 4 ? vb[1] : 0;
            float vw = vb.Count == 4 ? vb[2] : widthPt, vh = vb.Count == 4 ? vb[3] : heightPt;
            if (vw <= 0) vw = widthPt;
            if (vh <= 0) vh = heightPt;

            // 画布 = viewBox（裁剪框已经包含 GDI+ 的实际墨迹，不需要再加兜底），EMF 与 SVG 尺寸完全一致
            float PadPt = extra;
            float wmm = (widthPt + PadPt * 2) * PtToMm, hmm = (heightPt + PadPt * 2) * PtToMm;
            var hdc = EmfNative.GetDC(IntPtr.Zero);
            try
            {
                var frame = new RectangleF(0, 0, wmm, hmm);
                var mf = new Metafile(Stream.Null, hdc, frame, MetafileFrameUnit.Millimeter);
                using (var g = Graphics.FromImage(mf))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias;
                    g.PageUnit = GraphicsUnit.Millimeter;
                    // 缩放按「内容尺寸」算，不能把外圈留白算进去
                    var sx = widthPt * PtToMm / vw; var sy = heightPt * PtToMm / vh;
                    var pad = PadPt * PtToMm;
                    // 显式写矩阵：(x,y) → sx*(x-vx)+pad, sy*(y-vy)+pad
                    var baseM = new Matrix(sx, 0, 0, sy, -vx * sx + pad, -vy * sy + pad);
                    g.Transform = baseM;
                    foreach (var el in root.Elements()) Draw(g, el, vw, vh, sx, 1f);
                }
                return mf;
            }
            finally { EmfNative.ReleaseDC(IntPtr.Zero, hdc); }
        }

        static void Draw(Graphics g, XElement el, float vw, float vh, float unit, float alpha)
        {
            var name = el.Name.LocalName;
            if (name == "metadata" || name == "defs" || name == "title" || name == "desc") return;

            var state = g.Save();
            try
            {
                ApplyTransform(g, el.Attribute("transform")?.Value);
                var op = el.Attribute("opacity");
                var a = alpha;
                if (op != null) a *= F(op.Value, 1f);

                switch (name)
                {
                    case "svg":
                    case "g":
                        foreach (var c in el.Elements()) Draw(g, c, vw, vh, unit, a);
                        break;
                    case "line": DrawLine(g, el, a); break;
                    case "circle": DrawCircle(g, el, a); break;
                    case "ellipse": DrawEllipse(g, el, a); break;
                    case "rect": DrawRect(g, el, a); break;
                    case "polygon":
                    case "polyline": DrawPoly(g, el, a, name == "polygon"); break;
                    case "path": DrawPath(g, el, a); break;
                    case "text": DrawText(g, el, a); break;
                    case "image": DrawImage(g, el, unit, a); break;
                }
            }
            finally { g.Restore(state); }
        }

        // ---------- 形状 ----------

        static void DrawLine(Graphics g, XElement el, float a)
        {
            var x1 = F(el.Attribute("x1")?.Value, 0); var y1 = F(el.Attribute("y1")?.Value, 0);
            var x2 = F(el.Attribute("x2")?.Value, 0); var y2 = F(el.Attribute("y2")?.Value, 0);
            var pen = Pen(el, a, 1f);
            if (pen == null) return;
            using (pen) g.DrawLine(pen, x1, y1, x2, y2);
        }

        static void DrawCircle(Graphics g, XElement el, float a)
        {
            var cx = F(el.Attribute("cx")?.Value, 0); var cy = F(el.Attribute("cy")?.Value, 0);
            var r = F(el.Attribute("r")?.Value, 0);
            if (r <= 0) return;
            var brush = Brush(el, a);
            if (brush != null) using (brush) g.FillEllipse(brush, cx - r, cy - r, r * 2, r * 2);
            var pen = Pen(el, a, 1f);
            if (pen != null) using (pen) g.DrawEllipse(pen, cx - r, cy - r, r * 2, r * 2);
        }

        static void DrawEllipse(Graphics g, XElement el, float a)
        {
            var cx = F(el.Attribute("cx")?.Value, 0); var cy = F(el.Attribute("cy")?.Value, 0);
            var rx = F(el.Attribute("rx")?.Value, 0); var ry = F(el.Attribute("ry")?.Value, 0);
            if (rx <= 0 || ry <= 0) return;
            var brush = Brush(el, a);
            if (brush != null) using (brush) g.FillEllipse(brush, cx - rx, cy - ry, rx * 2, ry * 2);
            var pen = Pen(el, a, 1f);
            if (pen != null) using (pen) g.DrawEllipse(pen, cx - rx, cy - ry, rx * 2, ry * 2);
        }

        static void DrawRect(Graphics g, XElement el, float a)
        {
            var x = F(el.Attribute("x")?.Value, 0); var y = F(el.Attribute("y")?.Value, 0);
            var w = F(el.Attribute("width")?.Value, 0); var h = F(el.Attribute("height")?.Value, 0);
            if (w <= 0 || h <= 0) return;
            var rx = F(el.Attribute("rx")?.Value, 0);
            if (rx <= 0)
            {
                var brush = Brush(el, a);
                if (brush != null) using (brush) g.FillRectangle(brush, x, y, w, h);
                var pen = Pen(el, a, 1f);
                if (pen != null) using (pen) g.DrawRectangle(pen, x, y, w, h);
                return;
            }
            using (var p = RoundedRect(x, y, w, h, rx))
            {
                var brush = Brush(el, a);
                if (brush != null) using (brush) g.FillPath(brush, p);
                var pen = Pen(el, a, 1f);
                if (pen != null) using (pen) g.DrawPath(pen, p);
            }
        }

        static void DrawPoly(Graphics g, XElement el, float a, bool close)
        {
            var pts = Nums(el.Attribute("points")?.Value);
            if (pts.Count < 4) return;
            var p = new GraphicsPath();
            p.AddLines(Enumerable.Range(0, pts.Count / 2).Select(i => new PointF(pts[i * 2], pts[i * 2 + 1])).ToArray());
            if (close) p.CloseFigure();
            var brush = close ? Brush(el, a) : null;
            if (brush != null) using (brush) g.FillPath(brush, p);
            var pen = Pen(el, a, 1f);
            if (pen != null) using (pen) g.DrawPath(pen, p);
            p.Dispose();
        }

        static void DrawPath(Graphics g, XElement el, float a)
        {
            var d = el.Attribute("d")?.Value;
            if (string.IsNullOrEmpty(d)) return;
            using (var p = PathFrom(d))
            {
                if (p.PointCount == 0) return;
                var evenodd = (el.Attribute("fill-rule")?.Value ?? "") == "evenodd";
                p.FillMode = evenodd ? FillMode.Alternate : FillMode.Winding;
                var brush = Brush(el, a);
                if (brush != null) using (brush) g.FillPath(brush, p);
                var pen = Pen(el, a, 1f);
                if (pen != null) using (pen) g.DrawPath(pen, p);
            }
        }

        static void DrawText(Graphics g, XElement el, float a)
        {
            var x = F(el.Attribute("x")?.Value, 0); var y = F(el.Attribute("y")?.Value, 0);
            var size = F(el.Attribute("font-size")?.Value, 16);
            var family = el.Attribute("font-family")?.Value ?? "Microsoft YaHei";
            family = family.Split(',')[0].Trim().Trim('"', '\'');
            var style = FontStyle.Regular;
            if ((el.Attribute("font-style")?.Value ?? "") == "italic") style |= FontStyle.Italic;
            var weight = el.Attribute("font-weight")?.Value;
            if (weight != null && (weight == "bold" || int.TryParse(weight, out var wv) && wv >= 600)) style |= FontStyle.Bold;
            var color = ColorOf(el.Attribute("fill")?.Value, 1f, a);

            var runs = el.Elements().Where(c => c.Name.LocalName == "tspan").ToList();
            var text = runs.Count > 0 ? string.Concat(runs.Select(r => r.Value)) : el.Value;
            if (runs.Count > 0 && runs.Any(r => (r.Attribute("font-style")?.Value ?? "") == "italic")) style |= FontStyle.Italic;
            if (string.IsNullOrEmpty(text)) return;

            using (var f = new Font(family, size, style, GraphicsUnit.World))
            using (var b = new SolidBrush(color))
            {
                var ascent = f.FontFamily.GetCellAscent(f.Style) * size / f.FontFamily.GetEmHeight(f.Style);
                var fmt = (StringFormat)StringFormat.GenericTypographic.Clone();
                fmt.FormatFlags |= StringFormatFlags.NoClip | StringFormatFlags.MeasureTrailingSpaces;
                g.DrawString(text, f, b, x, y - ascent, fmt);
            }
        }

        static void DrawImage(Graphics g, XElement el, float unit, float a)
        {
            var href = el.Attribute("href")?.Value ?? el.Attribute(XName.Get("href", "http://www.w3.org/1999/xlink"))?.Value;
            if (string.IsNullOrEmpty(href) || !href.StartsWith("data:")) return;
            var comma = href.IndexOf(',');
            if (comma < 0) return;
            try
            {
                var bytes = Convert.FromBase64String(href.Substring(comma + 1));
                using (var ms = new MemoryStream(bytes))
                using (var img = Image.FromStream(ms))
                {
                    var x = F(el.Attribute("x")?.Value, 0); var y = F(el.Attribute("y")?.Value, 0);
                    var w = F(el.Attribute("width")?.Value, img.Width); var h = F(el.Attribute("height")?.Value, img.Height);
                    g.DrawImage(img, x, y, w, h);
                }
            }
            catch { }
        }

        // ---------- 画笔 / 画刷 ----------

        static Pen Pen(XElement el, float alpha, float defaultWidth)
        {
            var stroke = el.Attribute("stroke")?.Value;
            if (string.IsNullOrEmpty(stroke) || stroke == "none") return null;
            var w = F(el.Attribute("stroke-width")?.Value, defaultWidth);
            var a = alpha * AlphaOf(el.Attribute("stroke-opacity")?.Value);
            var pen = new Pen(ColorOf(stroke, a, 1f), Math.Max(w, 0.05f));
            var cap = el.Attribute("stroke-linecap")?.Value;
            pen.StartCap = pen.EndCap = cap == "round" ? LineCap.Round : cap == "square" ? LineCap.Square : LineCap.Flat;
            var join = el.Attribute("stroke-linejoin")?.Value;
            pen.LineJoin = join == "round" ? LineJoin.Round : join == "bevel" ? LineJoin.Bevel : LineJoin.Miter;
            var dash = Nums(el.Attribute("stroke-dasharray")?.Value);
            if (dash.Count >= 2 && dash.Any(v => v > 0))
                pen.DashPattern = dash.Select(v => Math.Max(v, 0.01f)).ToArray();
            return pen;
        }

        static Brush Brush(XElement el, float alpha)
        {
            var fill = el.Attribute("fill")?.Value;
            if (string.IsNullOrEmpty(fill) || fill == "none") return null;
            var a = alpha * AlphaOf(el.Attribute("fill-opacity")?.Value);
            return new SolidBrush(ColorOf(fill, a, 1f));
        }

        static float AlphaOf(string v) => v == null ? 1f : F(v, 1f);

        static Color ColorOf(string v, float alpha, float extra)
        {
            var a = Math.Max(0f, Math.Min(1f, alpha * extra));
            if (string.IsNullOrEmpty(v)) return Color.FromArgb((int)(a * 255), 0, 0, 0);
            if (v.StartsWith("#"))
            {
                var h = v.Substring(1);
                if (h.Length == 3) h = string.Concat(h.Select(c => "" + c + c));
                if (h.Length >= 6)
                {
                    var r = Convert.ToInt32(h.Substring(0, 2), 16);
                    var gg = Convert.ToInt32(h.Substring(2, 2), 16);
                    var b = Convert.ToInt32(h.Substring(4, 2), 16);
                    return Color.FromArgb((int)(a * 255), r, gg, b);
                }
                return Color.FromArgb((int)(a * 255), 0, 0, 0);
            }
            if (v.StartsWith("rgb"))
            {
                var n = Nums(v);
                if (n.Count >= 3) return Color.FromArgb((int)(a * 255), (int)n[0], (int)n[1], (int)n[2]);
            }
            var named = Color.FromName(v);
            if (named.IsKnownColor || named.A != 0) return Color.FromArgb((int)(a * 255), named.R, named.G, named.B);
            return Color.FromArgb((int)(a * 255), 0, 0, 0);
        }

        static GraphicsPath RoundedRect(float x, float y, float w, float h, float r)
        {
            var p = new GraphicsPath();
            var d = Math.Min(r * 2, Math.Min(w, h));
            p.AddArc(x, y, d, d, 180, 90);
            p.AddArc(x + w - d, y, d, d, 270, 90);
            p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
            p.AddArc(x, y + h - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        // ---------- 变换 ----------

        static void ApplyTransform(Graphics g, string s)
        {
            if (string.IsNullOrWhiteSpace(s)) return;
            var m = new Matrix();
            foreach (Match mt in Regex.Matches(s, @"(\w+)\s*\(([^)]*)\)"))
            {
                var args = Nums(mt.Groups[2].Value);
                var op = new Matrix();
                switch (mt.Groups[1].Value)
                {
                    case "translate": op.Translate(args[0], args.Count > 1 ? args[1] : 0f); break;
                    case "scale": op.Scale(args[0], args.Count > 1 ? args[1] : args[0]); break;
                    case "rotate":
                        if (args.Count >= 3)
                        {
                            op.Translate(args[1], args[2]);
                            op.Rotate(args[0], MatrixOrder.Append);
                            op.Translate(-args[1], -args[2], MatrixOrder.Append);
                        }
                        else op.Rotate(args[0]);
                        break;
                    case "matrix":
                        if (args.Count >= 6) op = new Matrix(args[0], args[1], args[2], args[3], args[4], args[5]);
                        break;
                    default: op.Dispose(); continue;
                }
                m.Multiply(op, MatrixOrder.Append);   // 和 SVG 一样：从左到右依次作用
                op.Dispose();
            }
            g.MultiplyTransform(m, MatrixOrder.Prepend);  // 元素自己的变换先作用，再套外层/base
            m.Dispose();
        }

        // ---------- 路径 d 解析 ----------

        internal static GraphicsPath PathFrom(string d)
        {
            var p = new GraphicsPath();
            var tokens = Regex.Matches(d, @"[MmLlHhVvCcSsQqTtAaZz]|-?\d*\.?\d+(?:[eE][-+]?\d+)?");
            int i = 0;
            var cur = new PointF(0, 0);
            var start = new PointF(0, 0);
            var lastCtrl = new PointF(0, 0);
            char cmd = 'M';
            double Next() => double.Parse(tokens[i++].Value, CultureInfo.InvariantCulture);
            PointF Rel(float x, float y) => cmd >= 'a' && cmd <= 'z' ? new PointF(cur.X + x, cur.Y + y) : new PointF(x, y);

            while (i < tokens.Count)
            {
                if (tokens[i].Value.Length == 1 && char.IsLetter(tokens[i].Value[0])) { cmd = tokens[i].Value[0]; i++; }
                try
                {
                    switch (char.ToUpperInvariant(cmd))
                    {
                        case 'M':
                            cur = Rel((float)Next(), (float)Next()); start = cur; p.StartFigure(); break;
                        case 'L':
                            { var q = Rel((float)Next(), (float)Next()); p.AddLine(cur, q); cur = q; break; }
                        case 'H':
                            { var x = cmd == 'h' ? cur.X + (float)Next() : (float)Next(); var q = new PointF(x, cur.Y); p.AddLine(cur, q); cur = q; break; }
                        case 'V':
                            { var y = cmd == 'v' ? cur.Y + (float)Next() : (float)Next(); var q = new PointF(cur.X, y); p.AddLine(cur, q); cur = q; break; }
                        case 'C':
                            {
                                var c1 = Rel((float)Next(), (float)Next()); var c2 = Rel((float)Next(), (float)Next()); var q = Rel((float)Next(), (float)Next());
                                p.AddBezier(cur, c1, c2, q); lastCtrl = c2; cur = q; break;
                            }
                        case 'S':
                            {
                                var c1 = new PointF(2 * cur.X - lastCtrl.X, 2 * cur.Y - lastCtrl.Y);
                                var c2 = Rel((float)Next(), (float)Next()); var q = Rel((float)Next(), (float)Next());
                                p.AddBezier(cur, c1, c2, q); lastCtrl = c2; cur = q; break;
                            }
                        case 'Q':
                            {
                                var c = Rel((float)Next(), (float)Next()); var q = Rel((float)Next(), (float)Next());
                                p.AddBezier(cur, Lerp(cur, c, 2f / 3f), Lerp(q, c, 2f / 3f), q); lastCtrl = c; cur = q; break;
                            }
                        case 'T':
                            {
                                var c = new PointF(2 * cur.X - lastCtrl.X, 2 * cur.Y - lastCtrl.Y);
                                var q = Rel((float)Next(), (float)Next());
                                p.AddBezier(cur, Lerp(cur, c, 2f / 3f), Lerp(q, c, 2f / 3f), q); lastCtrl = c; cur = q; break;
                            }
                        case 'A':
                            {
                                var rx = (float)Next(); var ry = (float)Next(); var rot = (float)Next();
                                var large = Next() != 0; var sweep = Next() != 0; var end = Rel((float)Next(), (float)Next());
                                AddArc(p, cur, rx, ry, rot, large, sweep, end); cur = end; break;
                            }
                        case 'Z':
                            p.CloseFigure(); cur = start; break;
                        default:
                            i++; break;
                    }
                }
                catch { break; }
            }
            return p;
        }

        static PointF Lerp(PointF a, PointF b, float t) => new PointF(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t);

        /// SVG 的 A 命令 → 若干三次贝塞尔
        static void AddArc(GraphicsPath p, PointF from, float rx, float ry, float rotDeg, bool large, bool sweep, PointF to)
        {
            if (rx <= 0 || ry <= 0) { p.AddLine(from, to); return; }
            var phi = rotDeg * Math.PI / 180.0;
            var cosP = Math.Cos(phi); var sinP = Math.Sin(phi);
            var dx2 = (from.X - to.X) / 2.0; var dy2 = (from.Y - to.Y) / 2.0;
            var x1 = cosP * dx2 + sinP * dy2; var y1 = -sinP * dx2 + cosP * dy2;
            var lam = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
            if (lam > 1) { var s = Math.Sqrt(lam); rx = (float)(rx * s); ry = (float)(ry * s); }
            var sign = large == sweep ? -1 : 1;
            var num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
            var den = rx * rx * y1 * y1 + ry * ry * x1 * x1;
            var co = sign * Math.Sqrt(Math.Max(0, num / den));
            var cx1 = co * rx * y1 / ry; var cy1 = -co * ry * x1 / rx;
            var cx = cosP * cx1 - sinP * cy1 + (from.X + to.X) / 2.0;
            var cy = sinP * cx1 + cosP * cy1 + (from.Y + to.Y) / 2.0;
            double Angle(double ux, double uy, double vx, double vy)
            {
                var dot = ux * vx + uy * vy;
                var len = Math.Sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
                var ang = Math.Acos(Math.Max(-1, Math.Min(1, dot / len)));
                return (ux * vy - uy * vx) < 0 ? -ang : ang;
            }
            var t1 = Angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry);
            var dt = Angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry);
            if (!sweep && dt > 0) dt -= 2 * Math.PI;
            if (sweep && dt < 0) dt += 2 * Math.PI;
            var segs = Math.Max(1, (int)Math.Ceiling(Math.Abs(dt) / (Math.PI / 2)));
            var step = dt / segs;
            for (var k = 0; k < segs; k++)
            {
                var a0 = t1 + k * step; var a1 = a0 + step;
                var k1 = 4.0 / 3.0 * Math.Tan((a1 - a0) / 4);
                PointF P(double ang) => new PointF(
                    (float)(cx + rx * Math.Cos(ang) * cosP - ry * Math.Sin(ang) * sinP),
                    (float)(cy + rx * Math.Cos(ang) * sinP + ry * Math.Sin(ang) * cosP));
                var p0 = P(a0); var p3 = P(a1);
                var c1 = new PointF((float)(p0.X - k1 * (rx * Math.Sin(a0) * cosP + ry * Math.Cos(a0) * sinP)),
                                    (float)(p0.Y - k1 * (rx * Math.Sin(a0) * sinP - ry * Math.Cos(a0) * cosP)));
                var c2 = new PointF((float)(p3.X + k1 * (rx * Math.Sin(a1) * cosP + ry * Math.Cos(a1) * sinP)),
                                    (float)(p3.Y + k1 * (rx * Math.Sin(a1) * sinP - ry * Math.Cos(a1) * cosP)));
                p.AddBezier(p0, c1, c2, p3);
            }
        }

        // ---------- 解析小工具 ----------

        static float F(string v, float d)
        {
            if (string.IsNullOrWhiteSpace(v)) return d;
            var s = v.Trim();
            if (s.EndsWith("pt")) s = s.Substring(0, s.Length - 2);
            return float.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var r) ? r : d;
        }

        static float Len(string v, float d) =>
            string.IsNullOrWhiteSpace(v) ? d : F(Regex.Match(v, @"-?\d*\.?\d+").Value, d);

        static List<float> Nums(string v) =>
            string.IsNullOrWhiteSpace(v)
                ? new List<float>()
                : Regex.Matches(v, @"-?\d*\.?\d+(?:[eE][-+]?\d+)?").Cast<Match>().Select(m => F(m.Value, 0)).ToList();
    }
}
