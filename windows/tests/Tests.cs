using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Xml;
using GeoSketch;

static class Tests
{
    static int failed;
    static void Check(bool ok, string what) { Console.WriteLine((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; }

    static int Main(string[] args)
    {
        var png = File.ReadAllBytes(args[0]);
        Check(Formats.PixelsPerMeter(png) == 8504, "PNG 的分辨率");
        Check(Formats.PixelsPerMeter(png.Take(40).ToArray()) == 3780, "没写完的 PNG 按 96 dpi");

        var gvml = Formats.Gvml(png);
        using (var z = new ZipArchive(new MemoryStream(gvml)))
        {
            var image = z.GetEntry("clipboard/media/image1.png");
            using (var s = image.Open()) using (var m = new MemoryStream()) { s.CopyTo(m); Check(m.ToArray().SequenceEqual(png), "GVML 里的图逐字节相同"); }
            foreach (var e in z.Entries.Where(e => !e.FullName.EndsWith(".png"))) using (var s = e.Open()) { var d = new XmlDocument(); d.Load(s); Check(d.DocumentElement != null, e.FullName + " 是正确的 XML"); }
            using (var r = new StreamReader(z.GetEntry("clipboard/drawings/drawing1.xml").Open()))
            {
                var t = r.ReadToEnd();
                // 同一张图，Word 自己写的是 4584700 × 4572000
                var m = System.Text.RegularExpressions.Regex.Match(t, "<a:ext cx=\"(\\d+)\" cy=\"(\\d+)\"");
                Check(Math.Abs(long.Parse(m.Groups[1].Value) - 4584700) < 2000 && Math.Abs(long.Parse(m.Groups[2].Value) - 4572000) < 2000, "大小和 Word 写的一致 " + m.Value);
                Check(t.Contains("<a:chExt "), "有 chExt");
            }
        }
        File.WriteAllBytes(Path.Combine(args[1], "ours-gvml.zip"), gvml);

        // 2 × 2：红（不透明）、透明、半透明黑、蓝
        var dib = Formats.Dib(new byte[] { 0, 0, 255, 255, 9, 9, 9, 0, 0, 0, 0, 128, 255, 0, 0, 255 }, 2, 2, 5669);
        Check(dib.Length == 40 + 16 && BitConverter.ToInt32(dib, 24) == 5669 && BitConverter.ToInt16(dib, 14) == 32, "DIB 头");
        Check(dib.Skip(40).Take(4).SequenceEqual(new byte[] { 127, 127, 127, 255 }), "从下往上，半透明铺白");
        Check(dib.Skip(48).Take(8).SequenceEqual(new byte[] { 0, 0, 255, 255, 255, 255, 255, 255 }), "不透明的原样，透明的是白");
        var bmp = Formats.BmpFile(dib);
        Check(bmp[0] == 'B' && BitConverter.ToInt32(bmp, 10) == 54, "BMP 头");
        // 原始像素（args[2]，宽、高）做成位图再存成 .bmp，网页那边检查藏在像素里的数据还在不在
        if (args.Length > 4)
        {
            int w = int.Parse(args[3]), h = int.Parse(args[4]);
            File.WriteAllBytes(Path.Combine(args[1], "ours.bmp"), Formats.BmpFile(Formats.Dib(File.ReadAllBytes(args[2]), w, h, 5669)));
        }
        foreach (var f in Directory.GetFiles(args[1], "*.dib")) File.WriteAllBytes(f + ".bmp", Formats.BmpFile(File.ReadAllBytes(f)));
        Console.WriteLine(failed == 0 ? "全部通过" : failed + " 项没有通过");
        return failed;
    }
}
