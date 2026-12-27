using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace GeoSketch
{
    using Args = Dictionary<string, object>;

    /// GeoSketch.exe --mcp-check（包里的“检查 MCP.bat”）：像 AI 客户端那样连一次 geosketch-mcp.exe，画图、导出 PDF、录动画、识图各试一次，把经过写成一个文件
    static class McpCheck
    {
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        public static void Run(bool quiet)
        {
            Application.EnableVisualStyles();
            var report = new StringBuilder();
            void say(string s) => report.Append(s).Append("\r\n");
            say("GeoSketch " + Application.ProductVersion + " 的 MCP 检查，" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
            say(StartProblem.Environs());
            say("");
            var from = 0L;
            try { from = new FileInfo(Mcp.LogFile).Length; } catch { }
            var ok = false;
            var bad = new List<string>();       // 能画图，但这几样没有通过
            try { if (Directory.Exists(Folder)) Directory.Delete(Folder, true); } catch { }
            Directory.CreateDirectory(Folder);
            try { ok = Talk(say, bad); } catch (Exception e) { say("出错：" + e); }
            say("");
            say(!ok ? "结果：没有通过" : bad.Count > 0 ? "结果：能连上、能画图；没有通过的是 " + string.Join("、", bad) : "结果：正常");
            say("");
            say("—— 日志 ——");
            try
            {
                using (var f = new FileStream(Mcp.LogFile, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (from < f.Length) f.Seek(from, SeekOrigin.Begin);
                    using (var r = new StreamReader(f, Encoding.UTF8)) say(r.ReadToEnd());
                }
            }
            catch (Exception e) { say("没有日志：" + e.Message); }
            // 发给别人看的，不带上用户文件夹的名字
            var text = report.ToString().Replace(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "%USERPROFILE%");
            var file = Path.Combine(Program.Home, "MCP检查结果.txt");
            try { File.WriteAllText(file, text, new UTF8Encoding(true)); }
            catch { file = Path.Combine(Path.GetTempPath(), "MCP检查结果.txt"); File.WriteAllText(file, text, new UTF8Encoding(true)); }
            try { File.Copy(file, Path.Combine(Folder, "MCP检查结果.txt"), true); } catch { }
            if (quiet) return;
            MessageBox.Show((!ok ? "MCP 没有通过检查。" : bad.Count > 0 ? "MCP 能连上，也能画图。没有通过的是：" + string.Join("、", bad) : "MCP 正常：画图、PDF、动画、识图都能用。")
                + "\n\n点“确定”后会打开一个文件夹，里面是检查结果和试画的图、动画。打开 动画.mp4 看看画面正不正，再把整个文件夹发给开发者。", "GeoSketch", MessageBoxButtons.OK, ok && bad.Count == 0 ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
            try { Process.Start("explorer.exe", "\"" + Folder + "\"")?.Dispose(); } catch { }
        }

        /// 试画的东西放在这里
        static readonly string Folder = Path.Combine(Path.GetTempPath(), "GeoSketch 检查");

        /// 一张没有图形数据的图：看认不认得出字
        static string Sample()
        {
            var file = Path.Combine(Folder, "识图用的图.png");
            using (var b = new System.Drawing.Bitmap(900, 560)) using (var g = System.Drawing.Graphics.FromImage(b)) using (var pen = new System.Drawing.Pen(System.Drawing.Color.Black, 3))
            using (var letter = new System.Drawing.Font("Times New Roman", 30, System.Drawing.FontStyle.Italic)) using (var word = new System.Drawing.Font("Microsoft YaHei", 24))
            {
                g.Clear(System.Drawing.Color.White); g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.DrawPolygon(pen, new[] { new System.Drawing.Point(150, 480), new System.Drawing.Point(750, 480), new System.Drawing.Point(330, 140) });
                g.DrawString("A", letter, System.Drawing.Brushes.Black, 90, 460); g.DrawString("B", letter, System.Drawing.Brushes.Black, 760, 460); g.DrawString("C", letter, System.Drawing.Brushes.Black, 310, 70);
                g.DrawString("如图，求三角形的面积", word, System.Drawing.Brushes.Black, 400, 20);
                b.Save(file, System.Drawing.Imaging.ImageFormat.Png);
            }
            return file;
        }

        static bool Talk(Action<string> say, List<string> bad)
        {
            var clock = Stopwatch.StartNew();
            var answers = new Dictionary<int, Args>();
            var start = new ProcessStartInfo(Path.Combine(Program.Home, "geosketch-mcp.exe")) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, StandardOutputEncoding = new UTF8Encoding(false) };
            using (var p = Process.Start(start))
            {
                var over = false;
                var reader = new Thread(() =>
                {
                    for (string line; (line = p.StandardOutput.ReadLine()) != null;)
                    {
                        try { var m = Json.Deserialize<Args>(line); lock (answers) { answers[Convert.ToInt32(m["id"])] = m; Monitor.PulseAll(answers); } }
                        catch { say("收到的不是 JSON：" + line.Substring(0, Math.Min(200, line.Length))); }
                    }
                    lock (answers) { over = true; Monitor.PulseAll(answers); }
                }) { IsBackground = true };
                reader.Start();
                void send(object m) { var b = Encoding.UTF8.GetBytes(Json.Serialize(m) + "\n"); p.StandardInput.BaseStream.Write(b, 0, b.Length); p.StandardInput.BaseStream.Flush(); }
                Args ask(int id, string method, Args args, int seconds)
                {
                    send(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["method"] = method, ["params"] = args });
                    var until = clock.ElapsedMilliseconds + seconds * 1000;
                    lock (answers)
                    {
                        while (!answers.ContainsKey(id) && !over && clock.ElapsedMilliseconds < until) Monitor.Wait(answers, 200);
                        if (!answers.TryGetValue(id, out var m)) { say(method + "：" + (over ? "程序中途退出了" : seconds + " 秒没有回答")); return null; }
                        if (m.TryGetValue("error", out var e)) { say(method + "：" + ((e as Args)?["message"] ?? "出错")); return null; }
                        say(method + "：好，" + (clock.ElapsedMilliseconds / 1000.0).ToString("0.0") + " 秒");
                        return m["result"] as Args;
                    }
                }
                try
                {
                    if (ask(1, "initialize", new Args { ["protocolVersion"] = "2025-06-18", ["capabilities"] = new Args(), ["clientInfo"] = new Args { ["name"] = "GeoSketch 检查", ["version"] = "1" } }, 60) == null) return false;
                    send(new Args { ["jsonrpc"] = "2.0", ["method"] = "notifications/initialized" });
                    var tools = ask(2, "tools/list", new Args(), 30);
                    if (tools == null) return false;
                    say("工具 " + ((System.Collections.IList)tools["tools"]).Count + " 个");
                    var pic = Path.Combine(Folder, "三角形.png");
                    var drawn = ask(3, "tools/call", new Args { ["name"] = "export_figure", ["arguments"] = new Args { ["script"] = "A = point(0, 0)\nB = point(4, 0)\nC = point(0, 3)\nt = polygon(A, B, C)", ["format"] = "png", ["output"] = pic } }, 90);
                    if (drawn == null) return false;
                    var made = File.Exists(pic) && new FileInfo(pic).Length > 1000;
                    say(made ? "画图：好" : "画图：没有画出来");
                    if (!made) return false;

                    // 其余的一样一样试：哪一样不行都不影响别的
                    var id = 3;
                    string call(string tool, Args args, out bool good)
                    {
                        var r = ask(++id, "tools/call", new Args { ["name"] = tool, ["arguments"] = args }, 120);
                        good = r != null && !(r.TryGetValue("isError", out var e) && e is true);
                        var text = r == null ? "" : string.Join(" ", ((System.Collections.IEnumerable)r["content"]).Cast<Args>().Where(c => c.ContainsKey("text")).Select(c => (string)c["text"]));
                        return text.Length > 500 ? text.Substring(0, 500) + "…" : text;
                    }
                    void test(string name, bool good, string said) { say(name + (good ? "：好" : "：没有通过。") + (said == "" ? "" : "\r\n    " + said.Trim().Replace("\n", "\r\n    "))); if (!good) bad.Add(name); }
                    bool big(string file) => File.Exists(file) && new FileInfo(file).Length > 1000;
                    string to(string name) => Path.Combine(Folder, name);

                    var made2 = call("export_figure", new Args { ["script"] = "ax = axes()\nf = function(\"x^2/4-1\")\nT = text(1, 3) [label=\"抛物线 y=\\frac{x^2}{4}-1\"]", ["format"] = "pdf", ["output"] = to("抛物线.pdf") }, out var fine);
                    test("导出 PDF", fine && big(to("抛物线.pdf")), fine ? "" : made2);
                    const string moving = "O = point(0, 0)\nA = point(2, 0)\nc = circle(O, A)\nP = pointOnCircle(c, 0.1)\ns = segment(O, P)\nT = text(-1, 2.6) [label=\"\\text{上面}\"]";
                    foreach (var kind in new[] { "gif", "mp4" })
                    {
                        var text = call("export_animation", new Args { ["script"] = moving, ["output"] = to("动画." + kind), ["seconds"] = 2 }, out fine);
                        test("录动画 " + kind.ToUpperInvariant(), fine && big(to("动画." + kind)), fine ? "" : text);
                    }
                    var seen = call("read_images", new Args { ["images"] = new[] { new Args { ["path"] = Sample() } } }, out fine);
                    test("识图", fine, fine ? "" : seen);
                    if (fine)
                    {
                        // 系统的文字识别对单个字母不灵，认得出整句就算能用
                        test("认字", seen.Contains("认出的文字") || seen.Contains("上的文字"), seen);
                        if (!seen.Contains("认出的文字") && seen.Contains("上的文字")) say("    汉字认得出，图里单个的字母没认出来。不影响画图，AI 会自己看图判断");
                    }
                    seen = call("read_images", new Args { ["images"] = new[] { new Args { ["path"] = to("抛物线.pdf") } } }, out fine);
                    test("读 PDF", fine, fine ? "" : seen);
                    return true;
                }
                finally
                {
                    try { p.StandardInput.Close(); if (!p.WaitForExit(5000)) p.Kill(); } catch { }
                }
            }
        }
    }
}
