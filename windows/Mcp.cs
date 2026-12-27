using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace GeoSketch
{
    using Args = Dictionary<string, object>;

    /// 给 Claude、Cursor 这些 AI 客户端用的 MCP 服务：标准输入每行一条 JSON-RPC 消息，交给内核，结果写到标准输出。
    /// geosketch-mcp.exe 直接运行它；GeoSketch.exe --mcp 是以前的配置，也还能用。
    /// 不用 WebView2：内核和公式引擎是原生代码（Kernel.cs），画图用 GDI+，所以在 AI 软件的沙箱里也能跑
    static class Mcp
    {
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 1000 };
        static readonly Stream output = Console.OpenStandardOutput();
        static Kernel kernel;
        /// 内核载入不了：每个请求都回一句原因，免得客户端一直等
        static string broken;
        /// 这一条消息里有设置、模板没有存下来
        static string unsaved;

        /// 有没有窗口的程序在找“正在运行的 GeoSketch”时，用它认出这是 MCP 服务，不去管
        public static string Mark(int process) => "Local\\GeoSketch-mcp-" + process;

        public static void Run()
        {
            using (var me = Process.GetCurrentProcess())
            using (var mark = new Mutex(true, Mark(me.Id)))
            {
                AppDomain.CurrentDomain.UnhandledException += (o, e) => Log("出错退出：" + e.ExceptionObject);
                McpFiles.App = Path.Combine(Program.Home, "GeoSketch.exe");
                McpFiles.Open = OpenBoard.Open;
                // 测试（tests/mcp.cjs）：数据放在别处，不真的打开窗口
                if (Environment.GetEnvironmentVariable("GEOSKETCH_HOME") is string test && test != "")
                {
                    folder = test; SharedStore.Folder = Path.Combine(test, "Settings"); McpFiles.Backups = Path.Combine(test, "Backups");
                    McpFiles.Open = _ => null;
                }
                Log("启动 " + Version + "，" + Process.GetCurrentProcess().MainModule.FileName + "，" + Access.Environs());
                // 内核要的栈比平常的大：图形、式子可以套很多层
                var work = new Thread(Work, 32 << 20);
                work.Start(); work.Join();
                Log("退出");
                GC.KeepAlive(mark);
            }
        }
        public static string Version => FileVersionInfo.GetVersionInfo(typeof(Mcp).Assembly.Location).ProductVersion;

        static void Work()
        {
            Load();
            try
            {
                using (var r = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false)))
                    for (string line; (line = r.ReadLine()) != null;)
                    {
                        var text = line.Trim('\uFEFF', ' ', '\t');
                        if (text != "") Send(Answer(text));
                    }
            }
            catch (IOException) { }     // 客户端走了
        }

        static void Load()
        {
            var clock = Stopwatch.StartNew();
            try
            {
                if (kernel == null)
                {
                    // 第一次用这个版本、旧版也没有留下设置：不用等画板窗口来搬
                    if (!SharedStore.Ready && !HasOld) try { SharedStore.Fill(new Args()); } catch (Exception e) { Log("设置的文件夹写不了：" + e.Message); }
                    kernel = new Kernel { Log = Log, Store = Store };
                    SharedStore.Changed += (k, v, by) => { if (by == null && kernel != null && broken == null && loaded) kernel.Call("stored", new Args { ["k"] = k, ["v"] = v }); };
                }
                loaded = false;
                kernel.Load(SharedStore.All());
                loaded = true; broken = null;
                Log("内核载入好了，用时 " + clock.ElapsedMilliseconds + " 毫秒");
            }
            catch (Exception e)
            {
                broken = e is DllNotFoundException || e is BadImageFormatException
                    ? "GeoSketch 的内核文件 geosketch-kernel.dll 载入不了：多半是压缩包没有整个解压，或者被安全软件拦下了。请在安全软件里允许它，或者重新安装（" + e.Message + "）"
                    : "GeoSketch 的内核启动不了：" + e.Message;
                Log(e.ToString());
            }
        }
        static bool loaded;

        /// 旧版（0.5.3 和以前）的设置存在画板的 WebView2 里，要打开一次画板窗口才会搬过来
        static bool HasOld => Directory.Exists(Path.Combine(folder, "WebView2"));

        static readonly object Source = new object();
        static void Store(string key, string value)
        {
            if (key == "aiConfig") return;      // 有密钥
            // 还没搬：现在存下来，会挡住旧的
            if (!SharedStore.Ready && HasOld) { unsaved = "旧版的设置和模板还没有搬过来。请让用户先打开一次 GeoSketch，再重试"; return; }
            try { SharedStore.Set(key, value, Source); }
            catch (Exception e) { Log("没有存下来：" + e); unsaved = "写不了 GeoSketch 的设置文件夹（" + e.Message.Trim() + "）。多半是这个 AI 软件限制了权限"; }
        }

        static string Answer(string line)
        {
            var id = IdOf(line, out var method);
            if (method != null) Log("收到 " + method);
            if (broken != null) return Refuse(id, broken);
            try
            {
                unsaved = null;
                SharedStore.Refresh();      // 窗口里刚改的设置、模板，先告诉内核
                var reply = kernel.Call("mcp", new Args { ["v"] = line }) as string;
                if (unsaved == null || id == null) return reply;
                // 内核里已经改了，文件没有改：说清楚，并回到和文件一样
                var why = "没有存下来：" + unsaved;
                Load();
                return Json.Serialize(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["result"] = new Args { ["content"] = new[] { new Args { ["type"] = "text", ["text"] = why } }, ["isError"] = true } });
            }
            catch (Exception e)
            {
                Log("出错：" + e);
                Load();     // 从头来，下一条不受影响
                return Refuse(id, "内核出错：" + e.Message + "。这一步没有完成");
            }
        }

        static object IdOf(string line, out string method)
        {
            method = null;
            try
            {
                var m = Json.Deserialize<Args>(line);
                method = m.TryGetValue("method", out var n) ? n as string : null;
                return m.TryGetValue("id", out var id) ? id : null;
            }
            catch { return null; }
        }
        static string Refuse(object id, string why) => id == null ? null : Json.Serialize(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["error"] = new Args { ["code"] = -32000, ["message"] = why } });

        static void Send(string line)
        {
            if (string.IsNullOrEmpty(line)) return;
            var b = Encoding.UTF8.GetBytes(line + "\n");
            output.Write(b, 0, b.Length); output.Flush();
        }

        static string folder = Program.Data;
        public static string LogFile => Path.Combine(folder, "mcp.log");
        /// 写到标准错误和 %LOCALAPPDATA%\GeoSketch\mcp.log（连不上时看它）
        static void Log(string s)
        {
            try
            {
                Directory.CreateDirectory(folder);
                if (File.Exists(LogFile) && new FileInfo(LogFile).Length > 200_000) File.Delete(LogFile);
                File.AppendAllText(LogFile, DateTime.Now.ToString("MM-dd HH:mm:ss.fff ") + "[" + Process.GetCurrentProcess().Id + "] " + s + "\r\n", new UTF8Encoding(false));
            }
            catch { }       // 几个 MCP 同时在写，或者沙箱里写不了：少一行没关系
            var b = Encoding.UTF8.GetBytes("[geosketch-mcp] " + s + "\n");
            try { using (var e = Console.OpenStandardError()) e.Write(b, 0, b.Length); } catch (IOException) { }
        }
    }
}
