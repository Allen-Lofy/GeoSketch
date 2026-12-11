using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;

namespace GeoSketch
{
    /// 把 GeoSketch 导出的 SVG 画成 EMF（增强型图元文件）：Word、WPS 认它是矢量图，粘进去放大也不糊。
    /// 用 EMF+ 双格式（EmfPlusDual）：新版 Office 用 EMF+（抗锯齿、半透明），老软件退回普通 EMF
    static class EmfRenderer
    {
        /// 返回 HENHMETAFILE（交给剪贴板后由剪贴板负责释放）；画不出来时返回 IntPtr.Zero
        public static IntPtr Create(string svg)
        {
            var scene = SvgScene.Parse(svg);
            if (scene.Width <= 0 || scene.Height <= 0) return IntPtr.Zero;
            Metafile mf;
            using (var screen = Graphics.FromHwnd(IntPtr.Zero))
            {
                var hdc = screen.GetHdc();
                try { mf = new Metafile(hdc, new RectangleF(0, 0, (float)scene.Width, (float)scene.Height), MetafileFrameUnit.Point, EmfType.EmfPlusDual, "GeoSketch"); }
                finally { screen.ReleaseHdc(hdc); }
            }
            using (mf)
            {
                using (var g = Graphics.FromImage(mf))
                {
                    g.PageUnit = GraphicsUnit.Point;
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.TextRenderingHint = TextRenderingHint.AntiAlias;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    var frame = new RectangleF(0, 0, (float)scene.Width, (float)scene.Height);
                    foreach (var item in scene.Items)
                    {
                        try { Draw(g, item, frame); } catch { /* 某一项画不了就跳过，别的照画 */ }
                    }
                }
                return mf.GetHenhmetafile();
            }
        }

        static void Draw(Graphics g, SvgScene.Item it, RectangleF frame)
        {
            g.ResetTransform();
            g.SetClip(frame);   // 和 SVG 一样，伸出画面的部分裁掉
            foreach (var c in it.Clip) using (var p = ToPath(c)) g.SetClip(p, CombineMode.Intersect);

            if (it.Image != null)
            {
                using (var ms = new MemoryStream(it.Image))
                using (var img = Image.FromStream(ms))
                {
                    var m = it.Matrix;
                    // 单位正方形的三个角：左上、右上、左下
                    var dest = new[] { P(m, 0, 0), P(m, 1, 0), P(m, 0, 1) };
                    if (it.ImageOpacity < 0.999)
                    {
                        var cm = new ColorMatrix { Matrix33 = (float)it.ImageOpacity };
                        using (var ia = new ImageAttributes())
                        {
                            ia.SetColorMatrix(cm);
                            g.DrawImage(img, dest, new RectangleF(0, 0, img.Width, img.Height), GraphicsUnit.Pixel, ia);
                        }
                    }
                    else g.DrawImage(img, dest);
                }
                return;
            }

            if (it.Text != null)
            {
                var m = it.Matrix;
                g.Transform = new Matrix((float)m[0], (float)m[1], (float)m[2], (float)m[3], (float)m[4], (float)m[5]);
                using (var brush = new SolidBrush(ToColor(it.Fill.Value)))
                {
                    float x = 0, dy = 0;
                    var fmt = StringFormat.GenericTypographic;
                    fmt.FormatFlags |= StringFormatFlags.MeasureTrailingSpaces;
                    foreach (var r in it.Text)
                    {
                        if (string.IsNullOrEmpty(r.Text)) continue;
                        dy += (float)r.Dy;
                        using (var font = MakeFont(it.Font, (float)r.Size, r.Italic))
                        {
                            var ff = font.FontFamily;
                            var ascent = font.Size * ff.GetCellAscent(font.Style) / ff.GetEmHeight(font.Style);
                            g.DrawString(r.Text, font, brush, new PointF(x, dy - ascent), fmt);   // 基线在 y = dy
                            x += g.MeasureString(r.Text, font, PointF.Empty, fmt).Width;
                        }
                    }
                }
                g.ResetTransform();
                return;
            }

            using (var path = ToPath(it.Shape))
            {
                if (it.Fill is SvgScene.Paint f)
                    using (var b = new SolidBrush(ToColor(f))) g.FillPath(b, path);
                if (it.Stroke is SvgScene.Paint s && it.StrokeWidth > 0)
                    using (var pen = new Pen(ToColor(s), (float)it.StrokeWidth))
                    {
                        switch (it.Cap)
                        {
                            case "round": pen.StartCap = pen.EndCap = LineCap.Round; pen.DashCap = DashCap.Round; break;
                            case "square": pen.StartCap = pen.EndCap = LineCap.Square; break;
                            default: pen.StartCap = pen.EndCap = LineCap.Flat; break;
                        }
                        switch (it.Join)
                        {
                            case "round": pen.LineJoin = LineJoin.Round; break;
                            case "bevel": pen.LineJoin = LineJoin.Bevel; break;
                            default: pen.LineJoin = LineJoin.Miter; break;
                        }
                        if (it.Dash != null)
                        {
                            // GDI+ 的虚线长度以线宽为单位
                            var w = Math.Max(it.StrokeWidth, 1e-3);
                            var d = new float[it.Dash.Length % 2 == 0 ? it.Dash.Length : it.Dash.Length * 2];
                            for (var i = 0; i < d.Length; i++) d[i] = (float)Math.Max(it.Dash[i % it.Dash.Length] / w, 0.01);
                            pen.DashPattern = d;
                        }
                        g.DrawPath(pen, path);
                    }
            }
        }

        static GraphicsPath ToPath(SvgScene.Shape s)
        {
            var path = new GraphicsPath(s.EvenOdd ? FillMode.Alternate : FillMode.Winding);
            int k = 0;
            PointF cur = PointF.Empty;
            foreach (var seg in s.Kinds)
            {
                switch (seg)
                {
                    case SvgScene.Seg.Move: path.StartFigure(); cur = F(s.Points[k++]); break;
                    case SvgScene.Seg.Line: { var p = F(s.Points[k++]); path.AddLine(cur, p); cur = p; break; }
                    case SvgScene.Seg.Cubic:
                    {
                        PointF c1 = F(s.Points[k]), c2 = F(s.Points[k + 1]), p = F(s.Points[k + 2]);
                        k += 3;
                        path.AddBezier(cur, c1, c2, p);
                        cur = p;
                        break;
                    }
                    case SvgScene.Seg.Close: path.CloseFigure(); break;
                }
            }
            return path;
        }

        static Font MakeFont(string family, float size, bool italic)
        {
            var style = italic ? FontStyle.Italic : FontStyle.Regular;
            foreach (var name in new[] { family, "Microsoft YaHei", "Arial" })
            {
                if (string.IsNullOrEmpty(name)) continue;
                try
                {
                    var ff = new FontFamily(name);
                    if (ff.IsStyleAvailable(style)) return new Font(ff, size, style, GraphicsUnit.Point);
                    ff.Dispose();
                }
                catch (ArgumentException) { }
            }
            return new Font(FontFamily.GenericSansSerif, size, style, GraphicsUnit.Point);
        }

        static PointF F(SvgScene.Pt p) => new PointF((float)p.X, (float)p.Y);
        static PointF P(double[] m, double x, double y) => F(SvgScene.Apply(m, new SvgScene.Pt(x, y)));
        static Color ToColor(SvgScene.Paint p) => Color.FromArgb((int)Math.Round(Math.Max(0, Math.Min(1, p.A)) * 255), p.R, p.G, p.B);
    }
}
