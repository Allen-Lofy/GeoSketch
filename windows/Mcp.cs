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
        CoreWebView2Controller controller;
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
                Application.Run(new Mcp());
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
                        if (text != "") ui.BeginInvoke((Action)(() => { waiting.Enqueue(text); Pump(); }));
                    }
            }
            catch (IOException) { }
            // 客户端走了：手上的做完就退出
            ui.BeginInvoke((Action)(() => { ended = true; Finish(); }));
        }

        void Pump()
        {
            while (waiting.Count > 0 && (ready || broken != null))
            {
                var line = waiting.Dequeue();
                if (broken != null) { Refuse(line); continue; }
                pending++;
                controller.CoreWebView2.PostWebMessageAsString(line);
            }
            Finish();
        }

        void Finish() { if (ended && pending == 0 && waiting.Count == 0) { controller?.Close(); ExitThread(); } }

        async void Start()
        {
            try
            {
                if (!File.Exists(Path.Combine(Program.Home, "site", "mcp.html"))) throw new IOException("缺少文件，请把整个压缩包解压出来再用");
                Directory.CreateDirectory(Program.Data);
                var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(Program.Data, "WebView2"));
                controller = await env.CreateCoreWebView2ControllerAsync(MessageOnly);
                controller.IsVisible = false;
                var core = controller.CoreWebView2;
                core.Settings.AreDevToolsEnabled = false;
                core.Settings.AreDefaultScriptDialogsEnabled = false;
                core.SetVirtualHostNameToFolderMapping("geosketch.example", Path.Combine(Program.Home, "site"), CoreWebView2HostResourceAccessKind.DenyCors);
                core.NavigationStarting += (o, e) => { if (!e.Uri.StartsWith(Root, StringComparison.Ordinal)) e.Cancel = true; };
                core.NewWindowRequested += (o, e) => e.Handled = true;
                core.WebMessageReceived += Received;
                core.ProcessFailed += (o, e) => { Log("内核停了：" + e.ProcessFailedKind); Environment.Exit(1); };   // 客户端会重新启动
                core.AddHostObjectToScript("files", new Files());
                core.Navigate(Root + "mcp.html");
            }
            catch (WebView2RuntimeNotFoundException) { Break("这台电脑缺少微软的 WebView2 组件：先双击打开一次 GeoSketch，按提示装好"); }
            catch (Exception e) { Break(e.Message); }
        }

        void Received(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (!e.Source.StartsWith(Root, StringComparison.Ordinal)) return;
            var m = Json.Deserialize<Args>(e.WebMessageAsJson);
            if (m.TryGetValue("reply", out var r)) { pending--; if (r is string s && s != "") Send(s); Finish(); }
            else if (m.ContainsKey("ready")) { ready = true; Pump(); }
            else if (m.TryGetValue("failed", out var why)) Break(why as string);
        }

        /// 启动不了：每个请求都回一句原因，免得客户端一直等
        void Break(string why) { broken = "GeoSketch 启动不了：" + why; Log(broken); Pump(); }
        void Refuse(string line)
        {
            Args m = null;
            try { m = Json.Deserialize<Args>(line); } catch { }
            if (m == null || !m.TryGetValue("id", out var id) || id == null) return;
            Send(Json.Serialize(new Args { ["jsonrpc"] = "2.0", ["id"] = id, ["error"] = new Args { ["code"] = -32000, ["message"] = broken } }));
        }

        void Send(string line)
        {
            var b = Encoding.UTF8.GetBytes(line + "\n");
            try { output.Write(b, 0, b.Length); output.Flush(); } catch (IOException) { ended = true; waiting.Clear(); }
        }
        static void Log(string s)
        {
            var b = Encoding.UTF8.GetBytes("[geosketch-mcp] " + s + "\n");
            try { using (var e = Console.OpenStandardError()) e.Write(b, 0, b.Length); } catch (IOException) { }
        }

        /// 网页里的 chrome.webview.hostObjects.sync.files
        [ComVisible(true), ClassInterface(ClassInterfaceType.AutoDual)]
        public sealed class Files
        {
            public string Do(string request)
            {
                var q = Json.Deserialize<Args>(request);
                string s(string k) => q.TryGetValue(k, out var v) ? v as string : null;
                return Json.Serialize(McpFiles.Do(s("op"), s("path"), s("to"), s("data")));
            }
        }
    }
}
