using System;
using System.IO;
using System.IO.Compression;
using System.Text;

namespace GeoSketch
{
    /// 各种数据格式的拼装，不碰系统接口（tests/ 里可以在 Mac 上测）
    static class Formats
    {
        static int Big(byte[] b, int i) => b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3];

        /// PNG 里写的分辨率（像素 / 米），没写就按 96 dpi
        public static int PixelsPerMeter(byte[] png)
        {
            for (var i = 8; i + 12 <= png.Length;)
            {
                var n = Big(png, i);
                if (n < 0 || i + 12 + (long)n > png.Length) break;
                if (Encoding.ASCII.GetString(png, i + 4, 4) == "pHYs" && n == 9 && png[i + 16] == 1 && Big(png, i + 8) > 0) return Big(png, i + 8);
                i += 12 + n;
            }
            return 3780;
        }

        /// 32 位、从下往上的 DIB，透明的地方铺白。bgra：从上往下，不预乘
        public static byte[] Dib(byte[] bgra, int w, int h, int ppm)
        {
            var o = new byte[40 + w * h * 4];
            void put(int at, int v) => BitConverter.GetBytes(v).CopyTo(o, at);
            put(0, 40); put(4, w); put(8, h); put(12, 1 | 32 << 16); put(20, w * h * 4); put(24, ppm); put(28, ppm);
            for (var y = 0; y < h; y++)
                for (int x = 0, s = y * w * 4, d = 40 + (h - 1 - y) * w * 4; x < w; x++, s += 4, d += 4)
                {
                    var a = bgra[s + 3];
                    for (var c = 0; c < 3; c++) o[d + c] = a == 255 ? bgra[s + c] : (byte)((bgra[s + c] * a + 255 * (255 - a) + 127) / 255);
                    o[d + 3] = 255;
                }
            return o;
        }

        /// DIB 前面加上文件头就是 .bmp
        public static byte[] BmpFile(byte[] dib)
        {
            int head = BitConverter.ToInt32(dib, 0), bits = BitConverter.ToInt16(dib, 14), compression = BitConverter.ToInt32(dib, 16), colors = BitConverter.ToInt32(dib, 32);
            if (colors == 0 && bits <= 8) colors = 1 << bits;
            var offset = 14 + head + colors * 4 + (head == 40 && compression == 3 ? 12 : 0);
            var o = new byte[14 + dib.Length];
            o[0] = (byte)'B'; o[1] = (byte)'M';
            BitConverter.GetBytes(o.Length).CopyTo(o, 2);
            BitConverter.GetBytes(offset).CopyTo(o, 10);
            dib.CopyTo(o, 14);
            return o;
        }

        // MARK: GVML

        const string Head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n";
        const string Rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
        const string A = "http://schemas.openxmlformats.org/drawingml/2006/main";

        /// 一张图的 GVML 包：和 Office 自己写的同样结构，图片原样放进去，大小按 PNG 的分辨率
        public static byte[] Gvml(byte[] png, string svg = null)
        {
            int w = Big(png, 16), h = Big(png, 20), ppm = PixelsPerMeter(png);
            long emu(int px) => (long)Math.Round(px * 36_000_000.0 / ppm);
            var ext = "<a:ext cx=\"" + emu(w) + "\" cy=\"" + emu(h) + "\"/>";
            // Office 支持 SVG 时用矢量图，旧版仍能读原 PNG。要求按图片自己的设置保存，避免按文档默认值降采样。
            var vector = !string.IsNullOrEmpty(svg);
            var blip = "<a:blip xmlns:r=\"" + Rel + "\" r:embed=\"rId1\" cstate=\"none\"><a:extLst>"
                + "<a:ext uri=\"{28A0092B-C50C-407e-A947-70E740481C1C}\"><a14:useLocalDpi xmlns:a14=\"http://schemas.microsoft.com/office/drawing/2010/main\" val=\"1\"/></a:ext>"
                + (vector ? "<a:ext uri=\"{96DAC541-7B7A-43D3-8B79-37D633B846F1}\"><asvg:svgBlip xmlns:asvg=\"http://schemas.microsoft.com/office/drawing/2016/SVG/main\" r:embed=\"rId3\"/></a:ext>" : "")
                + "</a:extLst></a:blip>";
            using (var o = new MemoryStream())
            {
                using (var z = new ZipArchive(o, ZipArchiveMode.Create, true))
                {
                    void add(string name, byte[] data, CompressionLevel level)
                    {
                        using (var s = z.CreateEntry(name, level).Open()) s.Write(data, 0, data.Length);
                    }
                    void xml(string name, string text) => add(name, new UTF8Encoding(false).GetBytes(Head + text), CompressionLevel.Optimal);
                    xml("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
                        + "<Default Extension=\"png\" ContentType=\"image/png\"/>"
                        + (vector ? "<Default Extension=\"svg\" ContentType=\"image/svg+xml\"/>" : "")
                        + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
                        + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
                        + "<Override PartName=\"/clipboard/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>"
                        + "<Override PartName=\"/clipboard/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/></Types>");
                    xml("_rels/.rels", Rels("drawing", "clipboard/drawings/drawing1.xml"));
                    xml("clipboard/drawings/drawing1.xml", "<a:graphic xmlns:a=\"" + A + "\"><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/lockedCanvas\">"
                        + "<lc:lockedCanvas xmlns:lc=\"http://schemas.openxmlformats.org/drawingml/2006/lockedCanvas\">"
                        + "<a:nvGrpSpPr><a:cNvPr id=\"0\" name=\"\"/><a:cNvGrpSpPr/></a:nvGrpSpPr>"
                        + "<a:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/>" + ext + "<a:chOff x=\"0\" y=\"0\"/>" + ext.Replace("a:ext", "a:chExt") + "</a:xfrm></a:grpSpPr>"
                        + "<a:pic><a:nvPicPr><a:cNvPr id=\"2\" name=\"GeoSketch\"/><a:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></a:cNvPicPr></a:nvPicPr>"
                        + "<a:blipFill>" + blip + "<a:stretch><a:fillRect/></a:stretch></a:blipFill>"
                        + "<a:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/>" + ext + "</a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></a:spPr></a:pic>"
                        + "</lc:lockedCanvas></a:graphicData></a:graphic>");
                    add("clipboard/media/image1.png", png, CompressionLevel.NoCompression);
                    xml("clipboard/theme/theme1.xml", Theme());
                    if (vector) add("clipboard/media/image1.svg", Encoding.UTF8.GetBytes(svg), CompressionLevel.Optimal);
                    xml("clipboard/drawings/_rels/drawing1.xml.rels", vector
                        ? Rels("image", "../media/image1.png", "theme", "../theme/theme1.xml", "image", "../media/image1.svg")
                        : Rels("image", "../media/image1.png", "theme", "../theme/theme1.xml"));
                }
                return o.ToArray();
            }
        }

        static string Rels(params string[] pairs)
        {
            var s = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">";
            for (var i = 0; i < pairs.Length; i += 2) s += "<Relationship Id=\"rId" + (i / 2 + 1) + "\" Type=\"" + Rel + "/" + pairs[i] + "\" Target=\"" + pairs[i + 1] + "\"/>";
            return s + "</Relationships>";
        }

        /// 包里必须有主题；图片用不到它，给一个最小的
        static string Theme()
        {
            var colors = "";
            foreach (var c in new[] { "dk1 000000", "lt1 FFFFFF", "dk2 44546A", "lt2 E7E6E6", "accent1 4472C4", "accent2 ED7D31", "accent3 A5A5A5", "accent4 FFC000", "accent5 5B9BD5", "accent6 70AD47", "hlink 0563C1", "folHlink 954F72" })
            {
                var p = c.Split(' ');
                colors += "<a:" + p[0] + "><a:srgbClr val=\"" + p[1] + "\"/></a:" + p[0] + ">";
            }
            string font(string n) => "<a:" + n + "><a:latin typeface=\"Calibri\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:" + n + ">";
            string three(string s) => s + s + s;
            const string fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>";
            return "<a:theme xmlns:a=\"" + A + "\" name=\"Office\"><a:themeElements>"
                + "<a:clrScheme name=\"Office\">" + colors + "</a:clrScheme>"
                + "<a:fontScheme name=\"Office\">" + font("majorFont") + font("minorFont") + "</a:fontScheme>"
                + "<a:fmtScheme name=\"Office\"><a:fillStyleLst>" + three(fill) + "</a:fillStyleLst>"
                + "<a:lnStyleLst>" + three("<a:ln w=\"6350\">" + fill + "<a:prstDash val=\"solid\"/></a:ln>") + "</a:lnStyleLst>"
                + "<a:effectStyleLst>" + three("<a:effectStyle><a:effectLst/></a:effectStyle>") + "</a:effectStyleLst>"
                + "<a:bgFillStyleLst>" + three(fill) + "</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>";
        }
    }
}
