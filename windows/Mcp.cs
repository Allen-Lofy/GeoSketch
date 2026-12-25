using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

namespace GeoSketch
{
    using Args = Dictionary<string, object>;

    /// GeoSketch.exe --mcp：给 Claude、Cursor 这些 AI 客户端用的 MCP 服务。没有窗口，
    /// 标准输入每行一条 JSON-RPC 消息，交给后台页面 mcp.html 里的内核，结果写到标准输出。
    /// 和开着的窗口用同一个 WebView2 数据文件夹，所以设置、模板是同一份
    sealed class Mcp : ApplicationContext
    {
        const string Root = "https://geosketch.example/";       // 和画板同一个来源，本地存储才是同一份
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        static readonly IntPtr MessageOnly = new IntPtr(-3);    // HWND_MESSAGE：不显示的窗口

        readonly Control ui = new Control();
        readonly Stream output = Console.OpenStandardOutput();
        readonly Queue<string> waiting = new Queue<string>();
        /// 交给内核、还没回答的
        readonly Queue<string> sent = new Queue<string>();
        CoreWebView2Controller controller;
        readonly Dictionary<object, string> asked = new Dictionary<object, string>();
        readonly McpHello hello = new McpHello(HelloFile, Application.ProductVersion);
        public static string HelloFile => Path.Combine(Program.Data, "mcp-hello.json");
        bool ready, ended;
        int pending;
        string broken;

        /// 有没有窗口的程序在找“正在运行的 GeoSketch”时，用它认出这是 MCP 服务，不去管
        public static string Mark(int process) => "Local\\GeoSketch-mcp-" + process;

        public static void Run()
        {
            using (var me = Process.GetCurrentProcess())
            using (var mark = new Mutex(true, Mark(me.Id)))
            {
                AppDomain.CurrentDomain.UnhandledException += (o, e) => Log("出错退出：" + e.ExceptionObject);
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
                Application.ThreadException += (o, e) => Log("出错：" + e.Exception);
                McpFiles.App = Application.ExecutablePath;
                Log("启动 " + Application.ProductVersion + "，" + Application.ExecutablePath + "，" + Environment.OSVersion);
                Application.Run(new Mcp());
                Log("退出");
                GC.KeepAlive(mark);
            }
        }

        Mcp()
        {
            ui.CreateControl();
            _ = ui.Handle;
            ui.BeginInvoke((Action)Start);
            new Thread(Listen) { IsBackground = true }.Start();
        }

        void Listen()
        {
            try
            {
                using (var r = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false)))
                    for (string line; (line = r.ReadLine()) != null;)
                    {
                        var text = line.Trim('\uFEFF', ' ', '\t');
                        if (text != "") ui.BeginInvoke((Action)(() => Take(text)));
                    }
            }
            catch (IOException) { }
            // 客户端走了：手上的做完就退出
            ui.BeginInvoke((Action)(() => { ended = true; Finish(); }));
        }

        /// 内核载入要几秒，有的客户端等不及就当成连不上：开头那几条用上次存下的回答先回
        void Take(string line)
        {
            Args m = null;
            try { m = Json.Deserialize<Args>(line); } catch { }
            var method = m != null && m.TryGetValue("method", out var n) ? n as string : null;
            if (method != null) Log("收到 " + method);
            if (method != null && m.TryGetValue("id", out var id) && id != null)
            {
                if (!ready && hello.Reply(m) is string known) { Send(known); Finish(); return; }
                if (McpHello.Methods.Contains(method)) asked[id] = method;
            }
            waiting.Enqueue(line);
            Pump();
        }

        void Pump()
        {
            while (waiting.Count > 0 && (ready || broken != null))
            {
                var line = waiting.Dequeue();
                if (broken != null) { Refuse(line, broken); continue; }
                pending++;
                sent.Enqueue(line);
                controller.CoreWebView2.PostWebMessageAsString(line);
            }
            Finish();
        }

        void Finish() { if (ended && pending == 0 && waiting.Count == 0) { controller?.Close(); ExitThread(); } }

        /// 第几次启动网页内核。渲染进程有时一起来就退出（安全软件、沙箱、别的 WebView2 版本占着数据文件夹……），换一种方式再试：
        /// 1 不显示的消息窗口；2 普通的隐藏窗口；3 隐藏窗口 + 单独的数据文件夹（设置、模板和画板窗口不共用，但能画图）
        int attempt;
        Form hidden;

        async void Start()
        {
            var turn = ++attempt;
            ready = false;
            try
            {
                if (!File.Exists(Path.Combine(Program.Home, "site", "mcp.html"))) throw new IOException("缺少文件，请把整个压缩包解压出来再用");
                Directory.CreateDirectory(Program.Data);
                var folder = Path.Combine(Program.Data, turn < 3 ? "WebView2" : "WebView2-mcp");
                Log("第 " + turn + " 次载入内核，WebView2 " + CoreWebView2Environment.GetAvailableBrowserVersionString() + "，" + folder);
                var parent = MessageOnly;
                if (turn > 1)
                {
                    hidden = hidden ?? new Form { ShowInTaskbar = false, FormBorderStyle = FormBorderStyle.None, StartPosition = FormStartPosition.Manual, Location = new System.Drawing.Point(-32000, -32000), Size = new System.Drawing.Size(400, 300) };
                    parent = hidden.Handle;     // 只建窗口，不显示
                }
                var env = await CoreWebView2Environment.CreateAsync(null, folder);
                var c = await env.CreateCoreWebView2ControllerAsync(parent);
                if (turn != attempt) { c.Close(); return; }
                controller = c;
                c.IsVisible = false;
                var core = c.CoreWebView2;
                core.Settings.AreDevToolsEnabled = false;
                core.Settings.AreDefaultScriptDialogsEnabled = false;
                core.SetVirtualHostNameToFolderMapping("geosketch.example", Path.Combine(Program.Home, "site"), CoreWebView2HostResourceAccessKind.DenyCors);
                core.NavigationStarting += (o, e) => { if (!e.Uri.StartsWith(Root, StringComparison.Ordinal)) e.Cancel = true; };
                core.NavigationCompleted += (o, e) => { if (!e.IsSuccess) Log("页面没有载入：" + e.WebErrorStatus); };
                core.NewWindowRequested += (o, e) => e.Handled = true;
                core.WebMessageReceived += Received;
                core.ProcessFailed += (o, e) => Failed(turn, e);
                core.AddHostObjectToScript("files", new McpFileObject());
                core.Navigate(Root + "mcp.html");
            }
            catch (WebView2RuntimeNotFoundException) { Break("这台电脑缺少微软的 WebView2 组件：先双击打开一次 GeoSketch，按提示装好"); }
            catch (Exception e)
            {
                Log(e.ToString());
                if (turn != attempt) return;
                if (turn < 3) Start(); else Break(e.Message);
            }
        }

        void Failed(int turn, CoreWebView2ProcessFailedEventArgs e)
        {
            Log("第 " + turn + " 次的进程退出：" + e.ProcessFailedKind + "，原因 " + e.Reason + "，退出码 0x" + e.ExitCode.ToString("X8") + "，" + e.ProcessDescription);
            // 显卡、工具这些辅助进程自己会重新起来
            if (turn != attempt || e.ProcessFailedKind != CoreWebView2ProcessFailedKind.BrowserProcessExited && e.ProcessFailedKind != CoreWebView2ProcessFailedKind.RenderProcessExited && e.ProcessFailedKind != CoreWebView2ProcessFailedKind.RenderProcessUnresponsive) return;
            var why = "内核中途退出了（" + e.Reason + "，0x" + e.ExitCode.ToString("X8") + "）";
            foreach (var line in sent) Refuse(line, why + "，这一步没有完成，请再试一次");
            sent.Clear(); pending = 0;
            // 用着用着才退出的（比如一张图太大）：从头再来
            if (ready) attempt = 0;
            var old = controller;
            controller = null; ready = false;
            ui.BeginInvoke((Action)(() =>
            {
                try { old?.Close(); } catch { }
                if (attempt >= 3) { Break(why); return; }
                Start();
            }));
        }

        void Received(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (!e.Source.StartsWith(Root, StringComparison.Ordinal)) return;
            var m = Json.Deserialize<Args>(e.WebMessageAsJson);
            if (m.TryGetValue("reply", out var r))
            {
                pending--;
                if (sent.Count > 0) sent.Dequeue();     // 按收到的先后回答
                if (r is string s && s != "") { Send(s); Keep(s); }
                Finish();
            }
            else if (m.ContainsKey("ready")) { ready = true; Log("内核载入好了，用时 " + clock.ElapsedMilliseconds + " 毫秒"); Pump(); }
            else if (m.TryGetValue("failed", out var why)) Break(why as string);
        }

        void Keep(string reply)
        {
            if (asked.Count == 0) return;
            try
            {
                var m = Json.Deserialize<Args>(reply);
                if (!m.TryGetValue("id", out var id) || id == null || !asked.TryGetValue(id, out var method)) return;
                asked.Remove(id);
                hello.Keep(method, m);
            }
            catch (Exception e) { Log(e.Message); }
        }

        /// 启动不了：每个请求都回一句原因，免得客户端一直等
        void Break(string why) { broken = "GeoSketch 启动不了：" + why; Log(broken); Pump(); }
        void Refuse(string line, string why)
        {
            Args m = null;
            try { m = Json.Deserialize<Args>(line); } catch { }
            if (m == null || !m.TryGetValue("id", out var id) || id == null) return;
            Send(Json.Serialize(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["error"] = new Args { ["code"] = -32000, ["message"] = why } }));
        }

        void Send(string line)
        {
            var b = Encoding.UTF8.GetBytes(line + "\n");
            try { output.Write(b, 0, b.Length); output.Flush(); } catch (IOException) { ended = true; waiting.Clear(); }
        }
        static readonly Stopwatch clock = Stopwatch.StartNew();
        public static string LogFile => Path.Combine(Program.Data, "mcp.log");
        /// 写到标准错误和 %LOCALAPPDATA%\GeoSketch\mcp.log（连不上时看它）
        static void Log(string s)
        {
            try
            {
                Directory.CreateDirectory(Program.Data);
                if (File.Exists(LogFile) && new FileInfo(LogFile).Length > 200_000) File.Delete(LogFile);
                File.AppendAllText(LogFile, DateTime.Now.ToString("MM-dd HH:mm:ss.fff ") + "[" + Process.GetCurrentProcess().Id + "] " + s + "\r\n", new UTF8Encoding(false));
            }
            catch { }       // 几个 MCP 同时在写：少一行没关系
            var b = Encoding.UTF8.GetBytes("[geosketch-mcp] " + s + "\n");
            try { using (var e = Console.OpenStandardError()) e.Write(b, 0, b.Length); } catch (IOException) { }
        }

    }

    /// 网页里的 chrome.webview.hostObjects.sync.files。类和外面一层都必须是 public，否则正式的 .NET Framework 不肯把它交给 WebView2
    [ComVisible(true), ClassInterface(ClassInterfaceType.AutoDual)]
    public class McpFileObject
    {
        public string Do(string request)
        {
            var json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            var q = json.Deserialize<Args>(request);
            string s(string k) => q.TryGetValue(k, out var v) ? v as string : null;
            return json.Serialize(McpFiles.Do(s("op"), s("path"), s("to"), s("data")));
        }
    }

    /// 开头几条消息（握手、列工具）的回答：同一版本总是一样，存下来，下次一启动就能回
    sealed class McpHello
    {
        public static readonly HashSet<string> Methods = new HashSet<string> { "initialize", "tools/list", "prompts/list" };
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        readonly string file, version;
        readonly Args kept = new Args();

        public McpHello(string file, string version)
        {
            this.file = file; this.version = version;
            try
            {
                var all = Json.Deserialize<Args>(File.ReadAllText(file));
                if (all["version"] as string == version && all["replies"] is Args r) kept = r;
            }
            catch { }       // 没存过，或者坏了：等内核回答
        }

        /// 画板窗口打开后就把开头几条的回答准备好：第一次连接也不用等内核载入。replies：方法 → 回答
        public static void Save(string replies)
        {
            Directory.CreateDirectory(Program.Data);
            var hello = new McpHello(Mcp.HelloFile, System.Windows.Forms.Application.ProductVersion);
            foreach (var r in Json.Deserialize<Args>(replies)) if (Methods.Contains(r.Key) && r.Value is Args reply) hello.Keep(r.Key, reply);
        }

        /// 存过就给出这个请求的回答
        public string Reply(Args request)
        {
            var method = request["method"] as string;
            if (method == "ping") return Answer(request["id"], new Args());
            if (!Methods.Contains(method) || !kept.TryGetValue(method, out var r) || !(r is Args result)) return null;
            if (method == "initialize")
            {
                result = new Args(result);
                if (request.TryGetValue("params", out var p) && p is Args a && a.TryGetValue("protocolVersion", out var v) && v is string) result["protocolVersion"] = v;
            }
            return Answer(request["id"], result);
        }
        static string Answer(object id, Args result) => Json.Serialize(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["result"] = result });

        public void Keep(string method, Args reply)
        {
            if (!reply.TryGetValue("result", out var r) || kept.ContainsKey(method)) return;
            kept[method] = r;
            var temp = file + "." + Process.GetCurrentProcess().Id;
            File.WriteAllText(temp, Json.Serialize(new Args { ["version"] = version, ["replies"] = kept }), new UTF8Encoding(false));
            if (File.Exists(file)) File.Delete(file);
            File.Move(temp, file);
        }
    }
}
