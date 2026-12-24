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
        SvgTests(args.Length > 2 ? args[2] : null);
        WsdDashTests();
        WsdScaleTests();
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
                Check(t.Contains("useLocalDpi") && t.Contains("cstate=\"none\""), "按原图设置保存");
                Check(!t.Contains("svgBlip") && z.GetEntry("clipboard/media/image1.svg") == null, "纯位图没有悬空的 SVG 引用");
            }
        }
        File.WriteAllBytes(Path.Combine(args[1], "ours-gvml.zip"), gvml);
        const string vector = "<svg xmlns='http://www.w3.org/2000/svg'><path d='M0 0L10 10'/></svg>";
        using (var z = new ZipArchive(new MemoryStream(Formats.Gvml(png, vector))))
        {
            string read(string name) { using (var r = new StreamReader(z.GetEntry(name).Open())) return r.ReadToEnd(); }
            var drawing = new XmlDocument();
            drawing.LoadXml(read("clipboard/drawings/drawing1.xml"));
            const string rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
            var embed = drawing.GetElementsByTagName("svgBlip", "http://schemas.microsoft.com/office/drawing/2016/SVG/main")[0].Attributes["embed", rel].Value;
            var links = new XmlDocument();
            links.LoadXml(read("clipboard/drawings/_rels/drawing1.xml.rels"));
            var target = links.DocumentElement.ChildNodes.Cast<XmlElement>().Single(e => e.GetAttribute("Id") == embed);
            Check(target.GetAttribute("Type") == rel + "/image" && target.GetAttribute("Target") == "../media/image1.svg", "矢量图的关系指向 SVG 文件");
            Check(read("[Content_Types].xml").Contains("image/svg+xml") && read("clipboard/media/image1.svg") == vector, "矢量原图和类型");
            using (var s = z.GetEntry("clipboard/media/image1.png").Open()) using (var m = new MemoryStream())
            {
                s.CopyTo(m);
                Check(m.ToArray().SequenceEqual(png), "矢量图同时保留原 PNG 和图形数据");
            }
        }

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

    static void WsdScaleTests()
    {
        foreach (var (bp, unit) in new[] { ("28.3465", 4000.0), ("56.6929", 8000.0), ("283.4646", 40000.0), ("30", SdeImport.LegacyUnit) })
        {
            var tex = "\\begin{tikzpicture}[x=" + bp + "bp, y=" + bp + "bp]\n\\draw (0,0) -- (1,1);\n"
                + "\\filldraw[fill=black] (0,0) circle[radius=0.08];\n\\node at (-0.2,-0.25) {$O$};\n\\end{tikzpicture}";
            var wsd = TikzWsd.Convert(tex);
            void CheckUnit(string json, string format)
            {
                using var doc = System.Text.Json.JsonDocument.Parse(json);
                var objects = doc.RootElement.GetProperty("objects").EnumerateArray().ToArray();
                Check(objects.Length == 3 && objects[0].GetProperty("name").GetString() == "O", format + " 原点和标注（" + bp + " bp）");
                var points = objects.Select(o => o.GetProperty("definition"))
                    .Where(d => d.TryGetProperty("freePoint", out _)).Select(d => d.GetProperty("freePoint")).ToArray();
                double Delta(string key) => points[1].GetProperty(key).GetDouble() - points[0].GetProperty(key).GetDouble();
                Check(points.Length == 2 && Math.Abs(Delta("x") - 1) < 0.001 && Math.Abs(Delta("y") - 1) < 0.001,
                      format + " 的坐标往返（" + bp + " bp）");
            }
            CheckUnit(SdeImport.ToObjectsFromWsd(wsd, unit), "WSD");
            CheckUnit(SdeImport.ToObjects(TikzWsd.SdeGraphics(wsd), unit: unit), "SDE");
        }
    }

    /// 线型写进 EduEditor 图形再读回来：实线、虚线、点线各是各的
    static void WsdDashTests()
    {
        Check(TikzWsdData.FileHeader.Length == 59984 && System.Text.Encoding.ASCII.GetString(TikzWsdData.FileHeader, 1, 7) == "WSTUDIO", "EduEditor 文件头");
        foreach (var (option, dash) in new[] { ("", "solid"), ("dash pattern=on 6bp off 4bp, ", "dashed"), ("dash pattern=on 0.01bp off 3.5bp, ", "dotted"), ("dashed, ", "dashed"), ("dotted, ", "dotted") })
        {
            var tex = "\\begin{tikzpicture}[x=1cm,y=1cm]\n\\draw[" + option + "line width=0.8bp] (0,0) -- (3,2);\n\\end{tikzpicture}";
            var json = SdeImport.ToObjectsFromWsd(TikzWsd.Convert(tex)) ?? "";
            var got = System.Text.RegularExpressions.Regex.Matches(json, "\"lineThrough\".*?\"dash\":\"(\\w+)\"").Select(m => m.Groups[1].Value).ToList();
            Check(got.Count == 1 && got[0] == dash, "EduEditor 线型往返：" + (option == "" ? "实线" : option.Trim(' ', ',')) + " → " + string.Join(",", got));
        }
    }

    /// SVG → 要画的形状（EMF 用）
    static void SvgTests(string realSvg)
    {
        var svg = @"<?xml version=""1.0""?><svg xmlns=""http://www.w3.org/2000/svg"" xmlns:xlink=""http://www.w3.org/1999/xlink"" width=""200pt"" height=""100pt"" viewBox=""0 0 200 100"">
<metadata><geosketch>abc</geosketch></metadata>
<defs><clipPath id=""clip1""><rect x=""0"" y=""0"" width=""50"" height=""50""/></clipPath></defs>
<g id=""A""><circle cx=""10"" cy=""20"" r=""5"" fill=""#ff0000"" stroke=""#000000"" stroke-width=""2""/></g>
<g id=""s""><line x1=""0"" y1=""0"" x2=""100"" y2=""50"" stroke=""#123456"" stroke-width=""1.5"" stroke-dasharray=""4 2"" stroke-linecap=""round""/></g>
<path d=""M10 10 h20 v10 Q 40 30 50 20 t10 0 c1 2 3 4 5 6 s 1 1 2 2 A5 5 0 0 1 80 30 z"" fill=""none"" stroke=""#00ff00"" transform=""matrix(2 0 0 2 1 1)"" clip-path=""url(#clip1)""/>
<text x=""5"" y=""90"" font-family=""Times New Roman"" font-size=""16"" fill=""#000000""><tspan font-style=""italic"">A</tspan><tspan dy=""3.5"" font-size=""11.2"">1</tspan></text>
</svg>";
        var scene = SvgScene.Parse(svg);
        Check(scene.Width == 200 && scene.Height == 100, "SVG 的大小（pt）");
        Check(scene.Items.Count == 4, "四个要画的东西（元数据、定义不算）：" + scene.Items.Count);
        var circle = scene.Items[0];
        Check(circle.Fill.HasValue && circle.Fill.Value.R == 255 && circle.Stroke.HasValue && Math.Abs(circle.StrokeWidth - 2) < 1e-9, "圆：红色填充、黑色描边");
        Check(circle.Shape.Kinds.Count(k => k == SvgScene.Seg.Cubic) == 4 && Math.Abs(circle.Shape.Points[0].X - 15) < 1e-9, "圆是四段三次曲线，从 (15, 20) 开始");
        var line = scene.Items[1];
        Check(!line.Fill.HasValue && line.Dash != null && line.Dash.SequenceEqual(new[] { 4.0, 2.0 }) && line.Cap == "round", "线：不填充，虚线 4 2，圆头");
        var path = scene.Items[2];
        Check(Math.Abs(path.Shape.Points[0].X - 21) < 1e-9 && Math.Abs(path.Shape.Points[0].Y - 21) < 1e-9, "路径的变换：(10,10) → (21,21)");
        Check(Math.Abs(path.Shape.Points[1].X - 61) < 1e-9, "相对命令 h20：(30,10) → (61,21)");
        Check(Math.Abs(path.StrokeWidth - 2) < 1e-9, "线宽跟着变换放大");
        Check(path.Clip.Count == 1 && path.Shape.Kinds.Last() == SvgScene.Seg.Close, "裁剪和闭合");
        Check(path.Shape.Kinds.Contains(SvgScene.Seg.Cubic), "Q、T、C、S、A 都转成三次曲线");
        var text = scene.Items[3];
        Check(text.Text != null && text.Text.Count == 2 && text.Text[0].Italic && Math.Abs(text.Text[1].Dy - 3.5) < 1e-9 && text.Matrix[4] == 5 && text.Matrix[5] == 90, "文字：斜体的 A，下标 1，基线在 (5, 90)");

        if (realSvg != null)
        {
            var real = SvgScene.Parse(File.ReadAllText(realSvg));
            // 曲线可以伸出画面一点（SVG 会裁掉），不应该差得离谱
            double mx = real.Width * 0.1, my = real.Height * 0.1;
            var pts = real.Items.Where(i => i.Shape != null).SelectMany(i => i.Shape.Points).ToList();
            var near = pts.Count(p => p.X > -mx && p.Y > -my && p.X < real.Width + mx && p.Y < real.Height + my);
            Check(real.Items.Count > 5 && near >= pts.Count * 0.8, "GeoSketch 导出的 SVG：" + real.Items.Count + " 项，" + near + " / " + pts.Count + " 个点在画面附近");
        }
    }
}
