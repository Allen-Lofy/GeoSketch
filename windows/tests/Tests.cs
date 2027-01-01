using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Xml;
using GeoSketch;

static class Tests
{
    static int failed;
    static void Check(bool ok, string what) { Console.WriteLine((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; }

    /// MCP 读写文件
    static void McpFileTests()
    {
        var dir = Path.Combine(Path.GetTempPath(), "geosketch 测试 " + Guid.NewGuid().ToString("N"));
        var old = McpFiles.Backups;
        McpFiles.Backups = Path.Combine(dir, "Backups");
        string error(string op, string path, string to = null, string data = null) => McpFiles.Do(op, path, to, data).TryGetValue("error", out var e) ? (string)e : null;
        bool yes(string op, string path) => (bool)McpFiles.Do(op, path, null, null)["yes"];
        try
        {
            var a = Path.Combine(dir, "图 1.geosketch"); byte[] one = { 1, 2, 3 }, two = { 4 };
            Check(error("write", a, null, "AQID") != null, "MCP：文件夹不存在时写不进去");
            Check(error("makeDirectory", dir) == null && yes("isDirectory", dir) && yes("exists", dir), "MCP：新建文件夹");
            Check(error("write", a, null, Convert.ToBase64String(one)) == null && File.ReadAllBytes(a).SequenceEqual(one), "MCP：写新文件");
            Check(error("write", a, null, Convert.ToBase64String(two)) == null && File.ReadAllBytes(a).SequenceEqual(two), "MCP：覆盖文件");
            Check((string)McpFiles.Do("read", a, null, null)["data"] == Convert.ToBase64String(two) && !yes("isDirectory", a), "MCP：读文件");
            Check(Directory.GetFiles(dir).Length == 1, "MCP：没有留下临时文件");
            Check(error("remove", a) != null && File.Exists(a), "MCP：备份文件夹以外的文件不删");
            McpFiles.App = @"C:\GS\GeoSketch.exe";
            Check((string)McpFiles.Do("app", "", null, null)["path"] == McpFiles.App, "MCP：程序的位置");
            Check(error("makeDirectory", McpFiles.Backups) == null, "MCP：备份文件夹");
            var b = Path.Combine(McpFiles.Backups, "b.geosketch"); var c = Path.Combine(McpFiles.Backups, "a.geosketch");
            Check(error("copy", a, b) == null && error("copy", a, c) == null && error("copy", a, c) != null, "MCP：备份，不覆盖已有的");
            File.SetLastWriteTimeUtc(c, DateTime.UtcNow.AddHours(1));
            Check(((string[])McpFiles.Do("list", McpFiles.Backups, "geosketch", null)["list"]).SequenceEqual(new[] { b, c }), "MCP：旧的在前");
            Check(error("remove", b) == null && !File.Exists(b), "MCP：清理旧备份");
            Check(McpFiles.Absolute("图.png") == null && McpFiles.Absolute("C:图.png") == null && McpFiles.Absolute("") == null, "MCP：相对路径不收");
            Check(McpFiles.Absolute("~/x.png") == Path.GetFullPath(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "x.png")), "MCP：~ 是用户文件夹");
        }
        finally { McpFiles.Backups = old; if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    /// 设置、模板的共用文件：画板窗口和 MCP 各看各的，互相能看到对方改的
    static void SharedStoreTests()
    {
        var dir = Path.Combine(Path.GetTempPath(), "geosketch 设置 " + Guid.NewGuid().ToString("N"));
        var old = SharedStore.Folder; SharedStore.Folder = dir; SharedStore.Forget();
        var heard = new List<string>();
        Action<string, string, object> hear = (k, v, by) => heard.Add(k + "=" + (v ?? "删") + (by == null ? "" : " 自己"));
        SharedStore.Changed += hear;
        try
        {
            SharedStore.Refresh();
            Check(!SharedStore.Ready && SharedStore.All().Count == 0, "设置：没有文件夹也不出错");
            SharedStore.Set("模板/a:b", "MCP 先存的", dir); heard.Clear();
            SharedStore.Fill(new Dictionary<string, object> { ["模板/a:b"] = "旧的", ["settings"] = "一", ["空"] = null });
            Check(SharedStore.Ready && (string)SharedStore.All()["模板/a:b"] == "MCP 先存的" && (string)SharedStore.All()["settings"] == "一" && SharedStore.All().Count == 2, "设置：搬旧的，已经有的不覆盖");
            heard.Clear(); SharedStore.Set("settings", "二", dir); SharedStore.Set("settings", "二", dir); SharedStore.Refresh();
            Check(heard.SequenceEqual(new[] { "settings=二 自己" }), "设置：自己改的只说一次");
            heard.Clear(); var f = Path.Combine(dir, "settings.json"); File.WriteAllText(f, "别的程序改的"); File.WriteAllText(Path.Combine(dir, "new.json"), "新"); File.Delete(Path.Combine(dir, Uri.EscapeDataString("模板/a:b") + ".json"));
            SharedStore.Refresh(); heard.Sort(StringComparer.Ordinal);
            Check(heard.SequenceEqual(new[] { "new=新", "settings=别的程序改的", "模板/a:b=删" }), "设置：别的程序改的、加的、删的都看得到");
            heard.Clear(); File.WriteAllText(f, "三三"); SharedStore.Set("settings", "别的程序改的", dir);
            Check(File.ReadAllText(f) == "别的程序改的", "设置：别人刚改过也以后写的为准");
            SharedStore.Set("settings", null, dir); SharedStore.Set("没有的", null, dir);
            Check(!File.Exists(f) && Directory.GetFiles(dir).Length == 2, "设置：删掉，没有留下临时文件");
            SharedStore.Forget(); Check((string)SharedStore.All()["new"] == "新", "设置：重新启动还在");
        }
        finally { SharedStore.Changed -= hear; SharedStore.Folder = old; SharedStore.Forget(); if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    /// 新画板起名：“图纸 1”“图纸 2”…，跳过已占用的，保留已有文件名和自定义名字
    static void BoardNameTests()
    {
        Check(BoardNames.Free(Array.Empty<string>()) == "图纸 1", "新画板起名：空列表取 1 号");
        Check(BoardNames.Free(new[] { "图纸 1", "图纸 3" }) == "图纸 2", "新画板起名：中间有空号补最小空号");
        Check(BoardNames.Free(new[] { "图纸 2", "图纸 3" }) == "图纸 1", "新画板起名：缺 1 号补 1 号");
        Check(BoardNames.Free(new[] { "图纸 1", "圆的切线", "未命名" }) == "图纸 2", "新画板起名：忽略改过名和未命名");
        Check(BoardNames.Free(new[] { "图纸 1", "图纸 1", "图纸 2" }) == "图纸 3", "新画板起名：重复名字不乱跳");
        Check(BoardNames.Pick(null, null, new[] { "图纸 1" }) == "图纸 2", "新建空白画板：分配下一个空号");
        Check(BoardNames.Pick("", "未命名", new[] { "图纸 1", "图纸 3" }) == "图纸 2", "新建未命名三维/放过来的画板：分配空号");
        Check(BoardNames.Pick("", "第 1 题", new[] { "图纸 1" }) == "第 1 题", "无路径但已有名字：保留原名");
        Check(BoardNames.Pick("", "正方体.ggb", new[] { "图纸 1" }) == "正方体", "打开 .ggb：保留原名并去掉后缀");
        Check(BoardNames.Pick(@"C:\a\图纸 2.geosketch", "图纸 2.geosketch", new[] { "图纸 1" }) == "图纸 2", "打开已存文件：保留文件名");
        Check(BoardNames.Pick(@"C:\a\未命名.geosketch", "未命名.geosketch", new[] { "图纸 1" }) == "未命名", "已存文件恰好叫“未命名”：不改名");
        Check(BoardNames.NeedsName("", "") && BoardNames.NeedsName("", "未命名") && !BoardNames.NeedsName("", "正方体.ggb") && !BoardNames.NeedsName(@"C:\a\未命名.geosketch", "未命名.geosketch"), "NeedsName 边界");
    }

    /// 标签栏：标签放不下时滚动，当前这张和 ＋ 总能看到、点到
    static void CaptionTests()
    {
        foreach (var scale in new[] { 1.0, 1.25, 1.5, 2.0, 2.25 })
        {
            int w = Caption.Px(1000, scale), edge = Caption.Px(Caption.Edge, scale), b = 3 * Caption.Px(Caption.Button, scale);
            Check(Caption.EdgeAt(0, 0, w, scale, false) == Caption.TopLeft && Caption.EdgeAt(w / 2, edge - 1, w, scale, false) == Caption.Top && Caption.EdgeAt(w - 1, 0, w, scale, false) == Caption.TopRight
                  && Caption.EdgeAt(w / 2, edge, w, scale, false) == 0 && Caption.EdgeAt(w / 2, -1, w, scale, false) == 0 && Caption.EdgeAt(w - 1, 0, w, scale, true) == 0, "上边能拉、最大化时不能：缩放 " + scale);
            var codes = Enumerable.Range(0, b).Select(x => Caption.ButtonAt(x, b)).ToArray();
            Check(codes.Count(c => c == Caption.Min) == b / 3 && codes.Count(c => c == Caption.Max) == b / 3 && codes[0] == Caption.Min && codes[b - 1] == Caption.Close && codes.All(Caption.IsButton), "三个窗口按钮一样宽：缩放 " + scale);
        }
        // 网页给按钮留的地方、顶栏的高要和这边一致
        var css = File.ReadAllText(Path.Combine(Root(), "web/site/style.css"));
        var m = System.Text.RegularExpressions.Regex.Match(css, @"\.desk header\{height:(\d+)px;margin-bottom:34px;padding:0 (\d+)px");
        Check(m.Success && double.Parse(m.Groups[1].Value) == Caption.Header && double.Parse(m.Groups[2].Value) >= 3 * Caption.Button, "网页顶栏和窗口按钮对得上：" + m.Value);
    }
    /// 画图指令：内核写几个数，Windows 的 MCP（Painter.cs）就要读几个数。对不上时后面全部读错，图画不出来
    static void OpsTests()
    {
        string read(string f) => File.ReadAllText(Path.Combine(Root(), f));
        var kernel = read("web/Shims/AppKit/Graphics.swift"); var painter = read("windows/Painter.cs");
        foreach (var (name, op) in new[] { ("math", 21), ("text", 22), ("image", 23) })
        {
            var m = System.Text.RegularExpressions.Regex.Match(kernel, @"ops \+= \[Op\." + name + @",((?:[^\[\]])*)\]");
            // 括号里的逗号不算
            var list = m.Groups[1].Value; while (System.Text.RegularExpressions.Regex.IsMatch(list, @"\([^()]*\)")) list = System.Text.RegularExpressions.Regex.Replace(list, @"\([^()]*\)", "");
            var p = System.Text.RegularExpressions.Regex.Match(painter, @"((?:case \d+: )+)return (\d+);".Replace("(?:case \\d+: )+", @"(?:case \d+: )*case " + op + @": (?:case \d+: )*"));
            Check(m.Success && p.Success && list.Split(',').Length == int.Parse(p.Groups[2].Value), "画图指令 " + name + " 的长短两边一致：" + list.Split(',').Length + " / " + p.Groups[2].Value);
        }
    }
    /// 工程根目录：从程序所在的地方往上找
    static string Root()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d != null && !File.Exists(Path.Combine(d.FullName, "web/site/style.css"))) d = d.Parent;
        return d?.FullName ?? ".";
    }

    static int Main(string[] args)
    {
        BoardNameTests();
        CaptionTests();
        OpsTests();
        SvgTests(args.Length > 2 ? args[2] : null);
        WsdDashTests();
        WsdAxesTests();
        GeoStyleTests();
        WsdScaleTests();
        McpFileTests();
        SharedStoreTests();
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
        // EduEditor 2.0.8 里复制的、没有文字的图：头里没有字体，只有 33 字节，第一个图形也要读到
        int Count(string hex, string key) => System.Text.RegularExpressions.Regex.Matches(
            SdeImport.ToObjects(System.Convert.FromHexString(hex.PadRight(514, '0')), unit: 4000) ?? "", "\"" + key + "\"").Count;
        Check(Count("04370800020000000000000000660900006d070000a62800004d36000003000000093105000004ffff01603000c0a0440040434401006004000040330000d96621ff00220000a0000000093105000004ffff01603000c0a044004043440100a0230000a0230000d96621ff00220000a0000000093105000004ffff01603000c0a0440040434401000014000060040000d96621ff00220000a0000000", "freePoint") == 3, "从 EduEditor 复制 3 个没有标签的点");
        Check(Count("04370800020000000000000000260800002d06000006370000cd150000010000000f33ff000704ffff000000ff0022000050000000000400040001000100000001473000c0a04400404344020020030000c01200000032000020030000640000", "lineThrough") == 1, "从 EduEditor 复制 1 条线段");
        // 剪贴板格式的头差一个字节，EduEditor 粘贴时就会闪退：头 117 字节、宽、高、记录数，然后紧跟第一条记录
        foreach (var pt in new[] { "", ", ee label=14" })
        {
            var sde = TikzWsd.SdeGraphics(TikzWsd.Convert("\\begin{tikzpicture}[x=28.3465bp, y=28.3465bp" + pt + "]\n\\draw (0,0) -- (1,1);\n"
                + "\\filldraw[fill=black, draw=black, ee point=4] (0,0) circle[radius=2bp];\n\\filldraw[fill=black, draw=black, ee point=4] (1,1) circle[radius=2bp];\n\\node at (2,1) {$A_{1}$};\n\\end{tikzpicture}"));
            Check(BitConverter.ToInt32(sde, 117 + 8) == 4 && sde[117 + 12] == 0x0f && sde[117 + 13] == 0x33, "SDE 的头和记录数" + pt);
            Check(System.Text.Encoding.Unicode.GetString(sde, 25, 30) == "Times New Roman" && BitConverter.ToInt32(sde, 71) == (pt == "" ? 900 : 1400), "SDE 的标签字体和字号" + pt);
            // 样式的个数、最大的编号、每个样式的字号都要对上，不然粘出来是空的
            Check(BitConverter.ToInt16(sde, 13) == 3 && sde[59] == 0x4c && sde[93] == 0x4c && BitConverter.ToInt32(sde, 103) == (pt == "" ? 1050 : 1400), "SDE 里坐标轴名字的字号" + pt);
        }
    }

    /// 标签跟着这台电脑上 EduEditor 的“几何”样式走：用户在 EE 里改过字号、字体，粘过去仍然认成“几何”
    static void GeoStyleTests()
    {
        byte[] Style(string font, int size, uint effects)
        {
            // 前面放一个别的样式，和真文件一样
            var b = new System.Collections.Generic.List<byte> { 6, 0, 0, 0, 0, 1 };
            foreach (var (name, f, z, e) in new[] { ("文字", "宋体", 900, 0x80u), ("几何", font, size, effects) })
            {
                foreach (var t in new[] { name, f }) { b.AddRange(new byte[] { 0xff, 0xfe, 0xff, (byte)t.Length }); b.AddRange(System.Text.Encoding.Unicode.GetBytes(t)); }
                b.AddRange(BitConverter.GetBytes(z)); b.AddRange(BitConverter.GetBytes(e)); b.AddRange(new byte[40]);
            }
            return b.ToArray();
        }
        var root = Path.Combine(Path.GetTempPath(), "gs-ee-" + Guid.NewGuid().ToString("N"));
        var file = Path.Combine(root, "editer", "Data", "Sting1.dat");
        Directory.CreateDirectory(Path.GetDirectoryName(file));
        var old = TikzWsd.GeoStyle.Roots;
        TikzWsd.GeoStyle.Roots = new[] { root };
        string Tex(string pt) => "\\begin{tikzpicture}[x=28.3465bp, y=28.3465bp, ee label=" + pt + "]\n\\node at (2,1) {$A$};\n\\end{tikzpicture}";
        (string font, int size, uint effects) Label(string pt)
        {
            var b = TikzWsd.SdeGraphics(TikzWsd.Convert(Tex(pt)));
            int n = b[24] * 2;
            return (System.Text.Encoding.Unicode.GetString(b, 25, n), BitConverter.ToInt32(b, 25 + n + 16), BitConverter.ToUInt32(b, 25 + n + 12));
        }
        var standard = ("Times New Roman", 900, 2u);
        Check(Label("9") == standard, "没有 EE 的样式文件：默认的几何样式");
        File.WriteAllBytes(file, Style("Times New Roman", 1050, 0x82));
        Check(Label("9") == ("Times New Roman", 1050, 2u), "几何样式改成五号");
        Check(Label("14") == ("Times New Roman", 1400, 2u), "自己设的字号不受影响");
        File.WriteAllBytes(file, Style("Cambria", 1200, 0x81));
        Check(Label("9") == ("Cambria", 1200, 1u), "几何样式换了字体");
        foreach (var bad in new[] { new byte[0], new byte[] { 1, 2, 3 }, Style("Times New Roman", 1, 2), Style("Times New Roman", 1050, 2).Take(60).ToArray() })
        {
            File.WriteAllBytes(file, bad);
            Check(Label("9") == standard, "读不懂的样式文件：用默认的，" + bad.Length + " 字节");
        }
        Directory.Delete(root, true);
        TikzWsd.GeoStyle.Roots = old;
        TikzWsd.GeoStyle.Current = new TikzWsd.GeoStyle();
    }

    /// 线型写进 EduEditor 图形再读回来：实线、虚线、点线各是各的
    /// EE 自带的坐标轴：200% 拷过去，读回来还是原来的坐标
    static void WsdAxesTests()
    {
        var tex = "\\begin{tikzpicture}[x=56.6929bp, y=56.6929bp]\n\\coordinate (A) at (1,1);\n"
            + "\\eeaxes[black, ticks=1, numbers=1, xstep=1, ystep=1, arrows=1] (0,0) (-2.6,-2) (2.59,1.99) {O}|{x}|{y};\n"
            + "\\filldraw[fill=black, draw=black, ee point=4] (A) circle[radius=2bp];\n\\node at (1.1,1.1) {$A$};\n\\end{tikzpicture}";
        var wsd = TikzWsd.Convert(tex);
        foreach (var json in new[] { SdeImport.ToObjectsFromWsd(wsd, 4000), SdeImport.ToObjects(TikzWsd.SdeGraphics(wsd), unit: 4000) })
            Check(json != null && json.StartsWith("{\"fixed\":true,") && json.Contains("\"tickStep\":1,") && json.Contains("\"xLabel\":\"x\"") && json.Contains("\"xMin\":-2.6,")
                && json.Contains("\"name\":\"A\",\"definition\":{\"freePoint\":{\"x\":1,\"y\":1}}"), "EE 自带的坐标轴");
        // EE 2.0.8 自己拷出来的，路径换了省字节的写法
        var grid = SdeImport.ToObjects(System.IO.File.ReadAllBytes("Tests/wsd/EE 拷出的网格.sde"), unit: 4000) ?? "";
        Check(grid.Contains("\"left\":0,\"right\":6,\"down\":2,\"up\":2,\"showGrid\":true,\"major\":3") && grid.Contains("\"left\":1,\"right\":1,"), "EE 写出的网格");
        var shapes = SdeImport.ToObjects(System.IO.File.ReadAllBytes("Tests/wsd/EE 拷出的图形.sde"), unit: 4000) ?? "";
        int Count(string key) => System.Text.RegularExpressions.Regex.Matches(shapes, System.Text.RegularExpressions.Regex.Escape(key)).Count;
        Check(Count("\"lineThrough\"") == 46 && Count("\"vector\"") == 3 && Count("\"ellipse\"") == 2 && Count("\"arc\"") == 4 && Count("\"ink\"") == 2 && Count("\"circleRadius\"") == 3, "EE 写出的各种图形");
        shapes = SdeImport.ToObjects(System.IO.File.ReadAllBytes("Tests/wsd/EE 数轴和弹簧.sde"), unit: 4000) ?? "";
        Check(Count("\"lineThrough\"") == 85 && Count("\"vector\"") == 7 && Count("\"circleRadius\"") == 7 && Count("\"arc\"") == 1 && Count("\"ink\"") == 2 && Count("\"parametric\"") == 4 && Count("\\\\text{−") == 5, "EE 的数轴、刻度文字、弹簧");
        shapes = SdeImport.ToObjects(System.IO.File.ReadAllBytes("Tests/wsd/EE 标注和导管.sde"), unit: 4000) ?? "";
        Check(Count("\"definition\":{\"text\"") == 31 && Count("\"arc\"") == 9 && Count("\"circleRadius\"") == 7 && Count("\\\\text{8.88888}") == 1, "EE 的标注、导管、墙、火柴人");
    }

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
