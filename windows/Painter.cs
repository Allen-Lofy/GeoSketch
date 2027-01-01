using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace GeoSketch
{
    /// 把内核的画图指令画成 PNG、量文字，用系统自带的 GDI+。指令和网页版 web/site/host.js 的 paint 一一对应
    sealed class Painter : IDisposable
    {
        readonly Formulas formulas;
        readonly List<Image> images = new List<Image>();
        readonly Bitmap small = new Bitmap(1, 1);
        readonly Graphics ruler;
        readonly FontFamily[] families;
        readonly StringFormat format;

        public Painter(Formulas formulas)
        {
            this.formulas = formulas;
            ruler = Graphics.FromImage(small);
            families = new[] { Family("Microsoft YaHei", "Noto Sans CJK SC", "Noto Sans SC", "SimHei"), Family("Segoe UI", "Microsoft YaHei", "Noto Sans SC") };
            format = new StringFormat(StringFormat.GenericTypographic);
            format.FormatFlags |= StringFormatFlags.MeasureTrailingSpaces | StringFormatFlags.NoWrap | StringFormatFlags.NoClip;
        }
        public void Dispose() { ruler.Dispose(); small.Dispose(); foreach (var i in images) i?.Dispose(); foreach (var f in families) f.Dispose(); format.Dispose(); }

        static FontFamily Family(params string[] names)
        {
            foreach (var n in names) try { return new FontFamily(n); } catch (ArgumentException) { }
            return FontFamily.GenericSansSerif;
        }
        static FontStyle StyleOf(FontFamily f) => f.IsStyleAvailable(FontStyle.Regular) ? FontStyle.Regular : FontStyle.Bold;
        static double Ascent(FontFamily f) => (double)f.GetCellAscent(StyleOf(f)) / f.GetEmHeight(StyleOf(f));

        /// 宽、基线以上、基线以下。style：0 标注的文字 1 界面字体 2 界面字体加粗一点
        public double[] Measure(string s, double size, int style)
        {
            var f = families[style == 0 ? 0 : 1];
            var k = size / 100;
            double width = 0;
            if (s != "") using (var font = new Font(f, 100, StyleOf(f), GraphicsUnit.Pixel)) width = ruler.MeasureString(s, font, PointF.Empty, format).Width * k;
            return new[] { width, Ascent(f) * size * 0.92, (double)f.GetCellDescent(StyleOf(f)) / f.GetEmHeight(StyleOf(f)) * size * 0.92 };
        }

        public int AddImage(byte[] b)
        {
            Image i = null;
            try { i = Image.FromStream(new MemoryStream(b)); } catch (ArgumentException) { }       // 不是图片：画的时候跳过
            images.Add(i);
            return images.Count - 1;
        }

        /// 内核里算出来的位图（RGBA，从上到下）
        public int AddBitmap(byte[] rgba, int w, int h) { images.Add(Picture(rgba, w, h)); return images.Count - 1; }
        public static Bitmap Picture(byte[] rgba, int w, int h)
        {
            var b = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            Swap(rgba);
            var d = b.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            for (var y = 0; y < h; y++) Marshal.Copy(rgba, y * w * 4, new IntPtr(d.Scan0.ToInt64() + (long)y * d.Stride), w * 4);
            b.UnlockBits(d);
            return b;
        }
        public void Forget(int id) { if (id >= 0 && id < images.Count) { images[id]?.Dispose(); images[id] = null; } }

        /// 红、蓝对换：GDI+ 的顺序是 BGRA
        static void Swap(byte[] p) { for (var i = 0; i + 3 < p.Length; i += 4) { var v = p[i]; p[i] = p[i + 2]; p[i + 2] = v; } }

        /// 位图的内容，RGBA，从上到下
        public static byte[] Rgba(Bitmap b)
        {
            var to = new byte[b.Width * b.Height * 4];
            var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            for (var y = 0; y < b.Height; y++) Marshal.Copy(new IntPtr(d.Scan0.ToInt64() + (long)y * d.Stride), to, y * b.Width * 4, b.Width * 4);
            b.UnlockBits(d);
            Swap(to);
            return to;
        }

        /// 文字的轮廓，格式见 web/Sources/GeoWeb/PDF.swift
        public double[] Outline(string s, int style)
        {
            var f = families[style == 0 ? 0 : 1];
            var to = new List<double>();
            using (var p = new GraphicsPath(FillMode.Winding))
            {
                p.AddString(s, f, (int)StyleOf(f), 1000, new PointF(0, (float)(-Ascent(f) * 1000)), format);
                if (p.PointCount == 0) return new double[0];
                var at = p.PathPoints; var kinds = p.PathTypes;
                void add(int i) { to.Add(Math.Round(at[i].X, 2)); to.Add(Math.Round(-at[i].Y, 2)); }
                for (var i = 0; i < at.Length; i++)
                {
                    switch (kinds[i] & 7)
                    {
                        case 0: to.Add(0); add(i); break;
                        case 1: to.Add(1); add(i); break;
                        default: if (i + 2 >= at.Length) return to.ToArray(); to.Add(2); add(i); add(i + 1); add(i + 2); i += 2; break;
                    }
                    if ((kinds[i] & 0x80) != 0) to.Add(3);
                }
            }
            return to.ToArray();
        }

        // MARK: 画成位图

        /// 画成 W×H 像素，坐标先乘 sx、sy
        Bitmap Draw(double[] ops, string[] strings, int W, int H, double sx, double sy)
        {
            // GDI+ 的裁剪边没有抗锯齿：用曲线、斜线裁过的图先画大再缩小
            var k = !SlantedClip(ops) ? 1 : (long)W * H * 9 <= 50_000_000 ? 3 : (long)W * H * 4 <= 100_000_000 ? 2 : 1;
            var big = new Bitmap(W * k, H * k, PixelFormat.Format32bppPArgb);
            using (var c = new Canvas(this, big, new[] { sx * k, 0, 0, -sy * k, 0, (double)H * k })) c.Play(ops, strings);
            if (k == 1) return big;
            using (big) return Shrink(big, k);
        }

        public byte[] Pixels(double[] ops, string[] strings, int W, int H, double sx, double sy) { using (var b = Draw(ops, strings, W, H, sx, sy)) return Rgba(b); }

        /// 写视频的一帧
        public Bitmap Frame(double[] ops, string[] strings, int W, int H, double sx, double sy) => Draw(ops, strings, W, H, sx, sy);

        public byte[] Png(double[] ops, string[] strings, int w, int h, double scale)
        {
            int W = Math.Max(1, (int)Math.Floor(w * scale + 0.5)), H = Math.Max(1, (int)Math.Floor(h * scale + 0.5));
            using (var done = Draw(ops, strings, W, H, scale, scale))
            using (var ms = new MemoryStream())
            {
                done.Save(ms, ImageFormat.Png);
                return WithResolution(ms.ToArray(), (uint)Math.Round(72 * scale / 0.0254));
            }
        }

        /// 有没有不是横平竖直的裁剪
        static bool SlantedClip(double[] ops)
        {
            var plain = true;
            for (var i = 0; i < ops.Length;)
            {
                var op = (int)ops[i++];
                if (op == 11 && !plain) return true;
                if (op == 8 || op == 10 || op == 11 || op == 9 && ops[i] != 2) plain = true;
                else if (op >= 2 && op <= 7 && op != 6 || op == 26 || op == 27 || op == 29) plain = false;
                var n = Length(ops, op, i);
                if (n < 0) return false;
                i += n;
            }
            return false;
        }
        /// 每条指令后面跟几个数；不认识的是 -1
        static int Length(double[] ops, int op, int i)
        {
            switch (op)
            {
                case 0: case 1: case 4: case 8: case 10: case 24: case 25: return 0;
                case 9: case 11: case 14: case 16: case 17: case 18: return 1;
                case 2: case 3: case 19: case 20: return 2;
                case 6: case 7: case 12: case 13: case 29: return 4;
                case 23: case 27: return 5;
                case 5: case 28: return 6;
                case 21: return 9;
                case 22: return 10;
                case 26: return 12;
                case 15: return 2 + (int)ops[i + 1];
                default: return -1;
            }
        }

        static Bitmap Shrink(Bitmap big, int k)
        {
            int W = big.Width / k, H = big.Height / k;
            var to = new Bitmap(W, H, PixelFormat.Format32bppPArgb);
            var a = big.LockBits(new Rectangle(0, 0, big.Width, big.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
            var b = to.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            var row = new byte[W * k * 4]; var line = new byte[W * 4]; var sum = new int[W * 4];
            for (var y = 0; y < H; y++)
            {
                Array.Clear(sum, 0, sum.Length);
                for (var j = 0; j < k; j++)
                {
                    Marshal.Copy(new IntPtr(a.Scan0.ToInt64() + (long)(y * k + j) * a.Stride), row, 0, row.Length);
                    for (int x = 0, p = 0; x < W; x++)
                        for (var i = 0; i < k; i++, p += 4) { sum[4 * x] += row[p]; sum[4 * x + 1] += row[p + 1]; sum[4 * x + 2] += row[p + 2]; sum[4 * x + 3] += row[p + 3]; }
                }
                for (var i = 0; i < line.Length; i++) line[i] = (byte)((sum[i] + k * k / 2) / (k * k));
                Marshal.Copy(line, 0, new IntPtr(b.Scan0.ToInt64() + (long)y * b.Stride), line.Length);
            }
            big.UnlockBits(a); to.UnlockBits(b);
            return to;
        }

        /// 写入分辨率（粘到 Word 里和画布一样大），放在 IHDR 后面；系统自己写的那块换掉
        static byte[] WithResolution(byte[] png, uint perMeter)
        {
            uint big(int i) => (uint)(png[i] << 24 | png[i + 1] << 16 | png[i + 2] << 8 | png[i + 3]);
            var chunk = new byte[21];
            void put(int i, uint v) { chunk[i] = (byte)(v >> 24); chunk[i + 1] = (byte)(v >> 16); chunk[i + 2] = (byte)(v >> 8); chunk[i + 3] = (byte)v; }
            put(0, 9); put(4, 0x70485973); put(8, perMeter); put(12, perMeter); chunk[16] = 1;
            var crc = ~0u;
            for (var i = 4; i < 17; i++) { crc ^= chunk[i]; for (var j = 0; j < 8; j++) crc = (crc & 1) != 0 ? 0xEDB88320 ^ crc >> 1 : crc >> 1; }
            put(17, ~crc);
            var to = new MemoryStream();
            to.Write(png, 0, 33); to.Write(chunk, 0, 21);
            for (var i = 33; i + 12 <= png.Length;)
            {
                var n = 12 + (int)big(i);
                if (big(i + 4) != 0x70485973) to.Write(png, i, n);
                i += n;
            }
            return to.ToArray();
        }

        // MARK: 画布

        /// 路径：加进来时就按当时的变换换算到像素，和浏览器的画布一样
        sealed class Trace
        {
            readonly List<PointF> points = new List<PointF>(); readonly List<byte> kinds = new List<byte>();
            double x, y, sx, sy; bool has, moved;
            public void Clear() { points.Clear(); kinds.Clear(); has = moved = false; }
            static float F(double v) => (float)Math.Max(-1e7, Math.Min(1e7, v));
            void Add(double[] m, double px, double py, byte kind) { points.Add(new PointF(F(m[0] * px + m[2] * py + m[4]), F(m[1] * px + m[3] * py + m[5]))); kinds.Add(kind); }
            static bool Bad(params double[] v) => v.Any(a => double.IsNaN(a) || double.IsInfinity(a));
            double[] at;
            public void Move(double[] m, double px, double py) { if (Bad(px, py)) return; at = m; x = sx = px; y = sy = py; has = moved = true; }
            void Begin() { if (moved) { Add(at, sx, sy, 0); moved = false; } }
            public void Line(double[] m, double px, double py) { if (Bad(px, py)) return; if (!has) { Move(m, px, py); return; } Begin(); Add(m, px, py, 1); x = px; y = py; }
            public void Cubic(double[] m, double x1, double y1, double x2, double y2, double px, double py)
            {
                if (Bad(x1, y1, x2, y2, px, py)) return;
                if (!has) Move(m, x1, y1);
                Begin(); Add(m, x1, y1, 3); Add(m, x2, y2, 3); Add(m, px, py, 3); x = px; y = py;
            }
            public void Quad(double[] m, double qx, double qy, double px, double py)
            {
                if (!has) Move(m, qx, qy);
                Cubic(m, x + (qx - x) * 2 / 3, y + (qy - y) * 2 / 3, px + (qx - px) * 2 / 3, py + (qy - py) * 2 / 3, px, py);
            }
            public void Close() { if (!has) return; if (!moved) kinds[kinds.Count - 1] |= 0x80; x = sx; y = sy; moved = true; }
            public void Rect(double[] m, double a, double b, double w, double h) { Move(m, a, b); Line(m, a + w, b); Line(m, a + w, b + h); Line(m, a, b + h); Close(); }
            /// 和 canvas 的 arc 一样：先连一条线到起点；转过的角够一圈就是整圆
            public void Arc(double[] m, double cx, double cy, double rx, double ry, double from, double to, bool back)
            {
                if (Bad(cx, cy, rx, ry, from, to)) return;
                const double full = 2 * Math.PI;
                var turn = to - from;
                if (back) turn = turn <= -full ? -full : turn > 0 || turn < 0 ? -(((-turn) % full + full) % full) : 0;
                else turn = turn >= full ? full : (turn % full + full) % full;
                double px(double t) => cx + rx * Math.Cos(t); double py(double t) => cy + ry * Math.Sin(t);
                if (has) Line(m, px(from), py(from)); else Move(m, px(from), py(from));
                var n = (int)Math.Ceiling(Math.Abs(turn) / (Math.PI / 4) - 1e-9);
                if (n == 0) return;
                double step = turn / n, k = 4.0 / 3 * Math.Tan(step / 4);
                for (var i = 0; i < n; i++)
                {
                    double a = from + i * step, b = a + step;
                    Cubic(m, px(a) - k * rx * Math.Sin(a), py(a) + k * ry * Math.Cos(a), px(b) + k * rx * Math.Sin(b), py(b) - k * ry * Math.Cos(b), px(b), py(b));
                }
            }
            public void Round(double[] m, double a, double b, double w, double h, double r)
            {
                if (w < 0) { a += w; w = -w; } if (h < 0) { b += h; h = -h; }
                r = Math.Max(0, Math.Min(r, Math.Min(w, h) / 2));
                Move(m, a + r, b); Line(m, a + w - r, b); Arc(m, a + w - r, b + r, r, r, -Math.PI / 2, 0, false);
                Line(m, a + w, b + h - r); Arc(m, a + w - r, b + h - r, r, r, 0, Math.PI / 2, false);
                Line(m, a + r, b + h); Arc(m, a + r, b + h - r, r, r, Math.PI / 2, Math.PI, false);
                Line(m, a, b + r); Arc(m, a + r, b + r, r, r, Math.PI, Math.PI * 1.5, false); Close();
            }
            public GraphicsPath Make(FillMode mode) => points.Count == 0 ? null : new GraphicsPath(points.ToArray(), kinds.ToArray(), mode);
        }

        sealed class Look
        {
            public double[] M; public Color Fill = Color.Black, Stroke = Color.Black; public double Width = 1, Offset, Alpha = 1; public double[] Dash = new double[0]; public int Cap, Join;
            public GraphicsState Clip;
            public Look Copy() => (Look)MemberwiseClone();
        }

        sealed class Canvas : IDisposable
        {
            readonly Painter owner; readonly Trace path = new Trace();
            Bitmap page; Graphics g; Look now;
            Stack<Look> saved = new Stack<Look>();
            readonly Stack<(Bitmap, Graphics, Look, Stack<Look>)> layers = new Stack<(Bitmap, Graphics, Look, Stack<Look>)>();

            public Canvas(Painter owner, Bitmap page, double[] m) { this.owner = owner; this.page = page; now = new Look { M = m }; g = Open(page); }
            static Graphics Open(Bitmap b)
            {
                var g = Graphics.FromImage(b);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.Half;      // 坐标的整数在像素的边上，和浏览器一样
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                return g;
            }
            public void Dispose() { while (layers.Count > 0) EndLayer(); g.Dispose(); }

            void Save() { var s = now.Copy(); s.Clip = g.Save(); saved.Push(s); }
            void Restore() { if (saved.Count == 0) return; now = saved.Pop(); g.Restore(now.Clip); }
            void Apply(params double[] n) => now.M = Formulas.Mul(now.M, n);
            static Color Rgba(double[] o, int i) { int b(double v) => (int)Math.Round(Math.Max(0, Math.Min(1, v)) * 255); return Color.FromArgb(b(o[i + 3]), b(o[i]), b(o[i + 1]), b(o[i + 2])); }
            Color Dim(Color c, double by = 1) => Color.FromArgb((int)Math.Round(c.A * now.Alpha * by), c);

            /// 曲线拆成折线：默认的误差在放大看时能看出棱角
            const float Smooth = 0.04f;
            void FillPath(GraphicsPath p, Color c) { if (p != null) using (p) using (var b = new SolidBrush(Dim(c))) { p.Flatten(null, Smooth); g.FillPath(b, p); } }

            void StrokePath(GraphicsPath p, Color c)
            {
                if (p == null) return;
                using (p)
                {
                    var m = now.M;
                    double xx = m[0] * m[0] + m[1] * m[1], yy = m[2] * m[2] + m[3] * m[3], xy = m[0] * m[2] + m[1] * m[3], det = Math.Abs(m[0] * m[3] - m[1] * m[2]);
                    if (det < 1e-18) return;
                    p.Flatten(null, Smooth);
                    var even = Math.Abs(xx - yy) < 1e-6 * (xx + yy) && Math.Abs(xy) < 1e-6 * (xx + yy);
                    var width = even ? now.Width * Math.Sqrt(det) : now.Width;
                    var faint = 1.0;
                    if (even && width < 1) { faint = Math.Max(0, width); width = 1; }      // GDI+ 画不了比一个像素细的线：画淡一些
                    if (!even)
                        // 横竖比例不一样：线也要跟着变形，换回变形前的坐标再画
                        using (var back = Matrix(m)) { back.Invert(); p.Transform(back); g.Transform = Matrix(m); }
                    using (var pen = new Pen(Dim(c, faint), (float)width))
                    {
                        pen.StartCap = pen.EndCap = now.Cap == 1 ? LineCap.Round : now.Cap == 2 ? LineCap.Square : LineCap.Flat;
                        pen.LineJoin = now.Join == 1 ? LineJoin.Round : now.Join == 2 ? LineJoin.Bevel : LineJoin.MiterClipped;
                        pen.MiterLimit = 10;
                        var unit = even ? Math.Sqrt(det) : 1;
                        if (now.Dash.Length > 0 && now.Dash.All(v => v >= 0) && now.Dash.Sum() * unit > 0.05)
                            using (var cut = Cut(p, now.Dash.Select(v => v * unit).ToArray(), now.Offset * unit)) { if (cut != null) g.DrawPath(pen, cut); }
                        else g.DrawPath(pen, p);
                    }
                    if (!even) g.ResetTransform();
                }
            }
            /// 按虚线切开。不用 GDI+ 自己的虚线：它的长短以线宽为单位，长度是 0 的（圆头的点）画不出来
            static GraphicsPath Cut(GraphicsPath p, double[] dash, double offset)
            {
                var from = p.PathPoints; var kinds = p.PathTypes;
                var points = new List<PointF>(); var types = new List<byte>();
                double sum = dash.Sum() * (dash.Length % 2 == 0 ? 1 : 2), start = (offset % sum + sum) % sum;
                int first = 0; while (start >= dash[first % dash.Length] && first < 2 * dash.Length) start -= dash[first++ % dash.Length];
                for (var i = 0; i < from.Length;)
                {
                    var end = i + 1; while (end < from.Length && (kinds[end] & 7) != 0) end++;
                    var line = from.Skip(i).Take(end - i).ToList();
                    if ((kinds[end - 1] & 0x80) != 0) line.Add(line[0]);
                    i = end;
                    var k = first; var left = dash[k % dash.Length] - start; var on = k % 2 == 0;
                    if (on) { points.Add(line[0]); types.Add(0); }
                    for (var j = 1; j < line.Count; j++)
                    {
                        double x = line[j - 1].X, y = line[j - 1].Y, dx = line[j].X - x, dy = line[j].Y - y, length = Math.Sqrt(dx * dx + dy * dy), at = 0;
                        if (length == 0) continue;
                        if (length / sum > 100_000) return null;        // 长得离谱：不画，免得卡住
                        PointF spot(double t) => new PointF((float)(x + dx * t / length), (float)(y + dy * t / length));
                        while (length - at > left)
                        {
                            at += left;
                            if (on)
                            {
                                // 长度是 0 的一段留一点点，两头的圆帽才画得出来
                                var q = spot(at); if (types[types.Count - 1] == 0 && q == points[points.Count - 1]) q = spot(at + 0.02);
                                points.Add(q); types.Add(1);
                            }
                            k++; left = dash[k % dash.Length]; on = !on;
                            if (on) { points.Add(spot(at)); types.Add(0); }
                        }
                        left -= length - at;
                        if (on) { points.Add(line[j]); types.Add(1); }
                    }
                    if (types.Count > 0 && types[types.Count - 1] == 0) { points.RemoveAt(points.Count - 1); types.RemoveAt(types.Count - 1); }
                }
                return points.Count == 0 ? null : new GraphicsPath(points.ToArray(), types.ToArray());
            }

            static Matrix Matrix(double[] m) => new Matrix((float)m[0], (float)m[1], (float)m[2], (float)m[3], (float)m[4], (float)m[5]);

            void ClipTo(GraphicsPath p)
            {
                if (p == null) { g.SetClip(Rectangle.Empty, CombineMode.Intersect); return; }
                using (p) g.SetClip(p, CombineMode.Intersect);
            }

            /// 基线左端在当前原点，y 向下
            /// bold：笔画描粗多少（描边的宽，和 size 同一单位）
            void DrawText(string s, FontFamily f, double size, Color c, double bold)
            {
                if (s == "" || !(size > 0)) return;
                using (var p = new GraphicsPath(FillMode.Winding))
                {
                    p.AddString(s, f, (int)StyleOf(f), 100, new PointF(0, (float)(-Ascent(f) * 100)), owner.format);
                    var k = size / 100;
                    using (var m = Matrix(Formulas.Mul(now.M, new[] { k, 0, 0, k, 0, 0 }))) p.Flatten(m, Smooth);
                    using (var b = new SolidBrush(Dim(c))) g.FillPath(b, p);
                    var wide = bold * Math.Sqrt(Math.Abs(now.M[0] * now.M[3] - now.M[1] * now.M[2]));
                    // GDI+ 画不了比一个像素细的线：画淡一些
                    if (wide > 0) using (var pen = new Pen(Dim(c, Math.Min(1, wide)), (float)Math.Max(1, wide)) { LineJoin = LineJoin.Round }) g.DrawPath(pen, p);
                }
            }

            /// bold：字粗，千分之一字号
            void DrawFormula(List<Formulas.Part> parts, Color color, double bold)
            {
                foreach (var p in parts)
                {
                    Save();
                    if (p.ClipM != null) { var r = new Trace(); r.Rect(Formulas.Mul(now.M, p.ClipM), p.ClipBox[0], p.ClipBox[1], p.ClipBox[2], p.ClipBox[3]); ClipTo(r.Make(FillMode.Winding)); }
                    Apply(p.M);
                    var c = color;
                    if (p.Color != null) try { c = ColorTranslator.FromHtml(p.Color); } catch { }
                    if (p.Text != null) DrawText(p.Text, owner.families[0], p.Size, c, bold);
                    else
                    {
                        var shape = new SvgScene.Shape(); SvgScene.PathData(p.D, shape);
                        var t = new Trace(); var i = 0;
                        foreach (var k in shape.Kinds)
                            switch (k)
                            {
                                case SvgScene.Seg.Move: t.Move(now.M, shape.Points[i].X, shape.Points[i].Y); i++; break;
                                case SvgScene.Seg.Line: t.Line(now.M, shape.Points[i].X, shape.Points[i].Y); i++; break;
                                case SvgScene.Seg.Close: t.Close(); break;
                                default: t.Cubic(now.M, shape.Points[i].X, shape.Points[i].Y, shape.Points[i + 1].X, shape.Points[i + 1].Y, shape.Points[i + 2].X, shape.Points[i + 2].Y); i += 3; break;
                            }
                        now.Join = 1;
                        if (p.Stroke > 0) { now.Width = p.Stroke + bold; StrokePath(t.Make(FillMode.Winding), c); }
                        else
                        {
                            FillPath(t.Make(FillMode.Winding), c);
                            if (bold > 0) { now.Width = bold; StrokePath(t.Make(FillMode.Winding), c); }
                        }
                    }
                    Restore();
                }
            }

            void DrawImage(Image i, double w, double h, Graphics to, double alpha)
            {
                PointF at(double x, double y) => new PointF((float)(now.M[0] * x + now.M[2] * y + now.M[4]), (float)(now.M[1] * x + now.M[3] * y + now.M[5]));
                using (var a = new ImageAttributes())
                {
                    a.SetWrapMode(WrapMode.TileFlipXY);     // 边上不要掺进透明
                    if (alpha < 0.999) a.SetColorMatrix(new ColorMatrix { Matrix33 = (float)alpha });
                    to.DrawImage(i, new[] { at(0, 0), at(w, 0), at(0, h) }, new RectangleF(0, 0, i.Width, i.Height), GraphicsUnit.Pixel, a);
                }
            }

            void BeginLayer()
            {
                layers.Push((page, g, now, saved));
                page = new Bitmap(page.Width, page.Height, PixelFormat.Format32bppPArgb); g = Open(page);
                now = now.Copy(); now.Alpha = 1; saved = new Stack<Look>();
            }
            void EndLayer()
            {
                if (layers.Count == 0) return;
                var (b, over, look, stack) = layers.Pop();
                using (page) using (g)
                using (var a = new ImageAttributes())
                {
                    if (look.Alpha < 0.999) a.SetColorMatrix(new ColorMatrix { Matrix33 = (float)look.Alpha });
                    over.DrawImage(page, new Rectangle(0, 0, b.Width, b.Height), 0, 0, b.Width, b.Height, GraphicsUnit.Pixel, a);
                }
                page = b; g = over; now = look; saved = stack;
            }

            public void Play(double[] o, string[] strings)
            {
                for (var i = 0; i < o.Length;)
                {
                    var op = (int)o[i++];
                    var n = Length(o, op, i);
                    if (n < 0 || i + n > o.Length) return;
                    try { Do(op, o, i, strings); }
                    catch (Exception e) when (e is ArgumentException || e is OverflowException || e is ExternalException || e is OutOfMemoryException) { path.Clear(); }     // 某一笔画不了就跳过，别的照画
                    i += n;
                }
            }

            void Do(int op, double[] o, int i, string[] strings)
            {
                switch (op)
                {
                    case 0: Save(); break;
                    case 1: Restore(); break;
                    case 2: path.Move(now.M, o[i], o[i + 1]); break;
                    case 3: path.Line(now.M, o[i], o[i + 1]); break;
                    case 4: path.Close(); break;
                    case 5: { var r = Math.Max(0, o[i + 2]); path.Arc(now.M, o[i], o[i + 1], r, r, o[i + 3], o[i + 4], o[i + 5] == 1); break; }
                    case 6: path.Rect(now.M, o[i], o[i + 1], o[i + 2], o[i + 3]); break;
                    case 7:
                    {
                        double a = Math.Abs(o[i + 2]) / 2, b = Math.Abs(o[i + 3]) / 2, x = o[i] + a, y = o[i + 1] + b;
                        path.Move(now.M, x + a, y); path.Arc(now.M, x, y, a, b, 0, 2 * Math.PI, false); path.Close(); break;
                    }
                    case 8: path.Clear(); break;
                    case 9: FillPath(path.Make(o[i] == 1 ? FillMode.Alternate : FillMode.Winding), now.Fill); if (o[i] != 2) path.Clear(); break;
                    case 10: StrokePath(path.Make(FillMode.Winding), now.Stroke); path.Clear(); break;
                    case 11: ClipTo(path.Make(o[i] == 1 ? FillMode.Alternate : FillMode.Winding)); path.Clear(); break;
                    case 12: now.Fill = Rgba(o, i); break;
                    case 13: now.Stroke = Rgba(o, i); break;
                    case 14: now.Width = o[i]; break;
                    case 15: now.Offset = o[i]; now.Dash = o.Skip(i + 2).Take((int)o[i + 1]).ToArray(); break;
                    case 16: now.Cap = (int)o[i]; break;
                    case 17: now.Join = (int)o[i]; break;
                    case 18: now.Alpha = Math.Max(0, Math.Min(1, o[i])); break;
                    case 19: Apply(1, 0, 0, 1, o[i], o[i + 1]); break;
                    case 20: Apply(o[i], 0, 0, o[i + 1], 0, 0); break;
                    case 21:
                    {
                        var k = o[i + 3] / 1000;
                        Save(); Apply(1, 0, 0, 1, o[i + 1], o[i + 2]); Apply(k, 0, 0, -k, 0, 0); now.Dash = new double[0];
                        try { DrawFormula(owner.formulas[(int)o[i]], Rgba(o, i + 4), o[i + 8]); } finally { Restore(); }
                        break;
                    }
                    case 22:
                        Save(); Apply(1, 0, 0, 1, o[i + 1], o[i + 2]); Apply(1, 0, 0, -1, 0, 0);
                        try { DrawText(strings[(int)o[i]], owner.families[o[i + 4] == 0 ? 0 : 1], o[i + 3], Rgba(o, i + 5), o[i + 9] * o[i + 3] / 1000); } finally { Restore(); }
                        break;
                    case 23:
                    {
                        var im = o[i] >= 0 && o[i] < owner.images.Count ? owner.images[(int)o[i]] : null;
                        if (im == null) break;
                        Save(); Apply(1, 0, 0, 1, o[i + 1], o[i + 2] + o[i + 4]); Apply(1, 0, 0, -1, 0, 0);
                        try { DrawImage(im, o[i + 3], o[i + 4], g, now.Alpha); } finally { Restore(); }
                        break;
                    }
                    case 24: BeginLayer(); break;
                    case 25: EndLayer(); break;
                    case 26:
                        path.Arc(Formulas.Mul(now.M, o.Skip(i).Take(6).ToArray()), o[i + 6], o[i + 7], Math.Max(0, o[i + 8]), Math.Max(0, o[i + 8]), o[i + 9], o[i + 10], o[i + 11] == 1); break;
                    case 27: path.Round(now.M, o[i], o[i + 1], o[i + 2], o[i + 3], o[i + 4]); break;
                    case 28: Apply(o[i], o[i + 1], o[i + 2], o[i + 3], o[i + 4], o[i + 5]); break;
                    case 29: path.Quad(now.M, o[i], o[i + 1], o[i + 2], o[i + 3]); break;
                }
            }
        }
    }
}
