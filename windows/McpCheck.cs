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

    /// GeoSketch.exe --mcp-check（测试包里的“检查 MCP.bat”）：像 AI 客户端那样连一次自己，画一张图，把经过写成一个文件
    static class McpCheck
    {
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        public static void Run(bool quiet)
        {
            Application.EnableVisualStyles();
            var report = new StringBuilder();
            void say(string s) => report.Append(s).Append("\r\n");
            say("GeoSketch " + Application.ProductVersion + " 的 MCP 检查，" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
            say("系统 " + Environment.OSVersion.Version + (Environment.Is64BitOperatingSystem ? "，64 位" : "，32 位") + "；管理员运行：" + (new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator) ? "是" : "否"));
            try { say("WebView2 " + Microsoft.Web.WebView2.Core.CoreWebView2Environment.GetAvailableBrowserVersionString()); } catch (Exception e) { say("WebView2 没有找到：" + e.Message); }
            say("");
            var from = 0L;
            try { from = new FileInfo(Mcp.LogFile).Length; } catch { }
            var ok = false;
            try { ok = Talk(say); } catch (Exception e) { say("出错：" + e); }
            say("");
            say(ok ? "结果：正常" : "结果：没有通过");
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
            if (!quiet) MessageBox.Show((ok ? "MCP 正常：能连上，也能画图。" : "MCP 没有通过检查。") + "\n\n经过写在这个文件里，请发给开发者：\n" + file, "GeoSketch", MessageBoxButtons.OK, ok ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
        }

        static bool Talk(Action<string> say)
        {
            var clock = Stopwatch.StartNew();
            var answers = new Dictionary<int, Args>();
            var start = new ProcessStartInfo(Application.ExecutablePath, "--mcp") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, StandardOutputEncoding = new UTF8Encoding(false) };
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
                    var folder = Path.Combine(Path.GetTempPath(), "GeoSketch MCP 检查");
                    Directory.CreateDirectory(folder);
                    var pic = Path.Combine(folder, "三角形.png");
                    if (File.Exists(pic)) File.Delete(pic);
                    var drawn = ask(3, "tools/call", new Args { ["name"] = "export_figure", ["arguments"] = new Args { ["script"] = "A = point(0, 0)\nB = point(4, 0)\nC = point(0, 3)\nt = polygon(A, B, C)", ["format"] = "png", ["output"] = pic } }, 90);
                    if (drawn == null) return false;
                    var made = File.Exists(pic) && new FileInfo(pic).Length > 1000;
                    say(made ? "画图：好" : "画图：没有画出来");
                    return made;
                }
                finally
                {
                    try { p.StandardInput.Close(); if (!p.WaitForExit(5000)) p.Kill(); } catch { }
                }
            }
        }
    }
}
