using System;
using System.IO;
using System.Text;
using System.Xml.Linq;

namespace GeoSketch
{
    /// <summary>
    /// 统一的“画出来是什么样”测量：把 SVG 用同一个渲染器画成 EMF，
    /// 再把 EMF 真正回放到内存位图上，量出墨迹外接框（SVG 用户坐标）。
    /// 裁剪时以这个框为准，SVG / EMF / PNG 就完全一致，也不会切到 GDI+ 画得更宽的文字。
    /// </summary>
    public static class SvgInk
    {
        const int Scale = 3;   // 每 pt 采 3 像素

        public static string BoxJson(string svg)
        {
            float x, y, w, h;
            if (!Box(svg, out x, out y, out w, out h)) return null;
            return string.Format(System.Globalization.CultureInfo.InvariantCulture,
                "{{\"x\":{0:0.###},\"y\":{1:0.###},\"w\":{2:0.###},\"h\":{3:0.###}}}", x, y, w, h);
        }

        public static bool Box(string svg, out float x, out float y, out float w, out float h)
        {
            x = y = 0; w = h = -1;
            float wpt, hpt, vx = 0, vy = 0, vw, vh;
            XDocument doc;
            try { doc = XDocument.Parse(svg); } catch { return false; }
            var root = doc.Root;
            if (root == null) return false;
            var vb = Nums(root.Attribute("viewBox")?.Value);
            if (vb.Count == 4) { vx = vb[0]; vy = vb[1]; vw = vb[2]; vh = vb[3]; }
            else { vw = 0; vh = 0; }
            if (vw <= 0 || vh <= 0) return false;

            System.Drawing.Imaging.Metafile mf;
            const float Extra = 24f;   // 先画大一圈，否则量不到画布外的文字
            try { mf = SvgEmf.Render(svg, out wpt, out hpt, Extra); } catch { return false; }

            int W = Math.Max(8, (int)Math.Ceiling((vw + Extra * 2) * Scale));
            int H = Math.Max(8, (int)Math.Ceiling((vh + Extra * 2) * Scale));
            IntPtr hdc = EmfNative.CreateCompatibleDC(IntPtr.Zero);
            IntPtr hbmp = IntPtr.Zero, hold = IntPtr.Zero, hmf = IntPtr.Zero;
            try
            {
                var bmi = new EmfNative.BITMAPINFO();
                bmi.bmiHeader.biSize = 40;
                bmi.bmiHeader.biWidth = W;
                bmi.bmiHeader.biHeight = -H;      // 自上而下
                bmi.bmiHeader.biPlanes = 1;
                bmi.bmiHeader.biBitCount = 32;
                bmi.bmiHeader.biCompression = 0;
                IntPtr bits;
                hbmp = EmfNative.CreateDIBSection(hdc, ref bmi, 0, out bits, IntPtr.Zero, 0);
                if (hbmp == IntPtr.Zero || bits == IntPtr.Zero) return false;
                hold = EmfNative.SelectObject(hdc, hbmp);
                EmfNative.PatBlt(hdc, 0, 0, W, H, EmfNative.WHITENESS);
                hmf = mf.GetHenhmetafile();
                var r = new EmfNative.RECT { Left = 0, Top = 0, Right = W, Bottom = H };
                if (!EmfNative.PlayEnhMetaFile(hdc, hmf, ref r)) return false;

                var buf = new byte[W * H * 4];
                System.Runtime.InteropServices.Marshal.Copy(bits, buf, 0, buf.Length);
                int x0 = W, y0 = H, x1 = -1, y1 = -1;
                for (int yy = 0; yy < H; yy++)
                {
                    int row = yy * W * 4;
                    for (int xx = 0; xx < W; xx++)
                    {
                        int o = row + xx * 4;
                        byte b = buf[o], g = buf[o + 1], rr = buf[o + 2];
                        if (rr < 245 || g < 245 || b < 245)
                        {
                            if (xx < x0) x0 = xx;
                            if (xx > x1) x1 = xx;
                            if (yy < y0) y0 = yy;
                            if (yy > y1) y1 = yy;
                        }
                    }
                }
                if (x1 < 0) return false;
                x = vx - Extra + x0 / (float)Scale;
                y = vy - Extra + y0 / (float)Scale;
                w = (x1 - x0 + 1) / (float)Scale;
                h = (y1 - y0 + 1) / (float)Scale;
                return true;
            }
            finally
            {
                if (hmf != IntPtr.Zero) EmfNative.DeleteEnhMetaFile(hmf);
                if (hold != IntPtr.Zero) EmfNative.SelectObject(hdc, hold);
                if (hbmp != IntPtr.Zero) EmfNative.DeleteObject(hbmp);
                if (hdc != IntPtr.Zero) EmfNative.DeleteDC(hdc);
                mf.Dispose();
            }
        }

        static System.Collections.Generic.List<float> Nums(string s)
        {
            var list = new System.Collections.Generic.List<float>();
            if (string.IsNullOrWhiteSpace(s)) return list;
            foreach (var t in s.Trim().Split(new[] { ' ', ',', '\t', '\n', '\r' }, StringSplitOptions.RemoveEmptyEntries))
            {
                float v;
                if (float.TryParse(t, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out v)) list.Add(v);
            }
            return list;
        }
    }
}
