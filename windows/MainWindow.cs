using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Win32;
using Microsoft.Web.WebView2.WinForms;

namespace GeoSketch
{
    using Args = Dictionary<string, object>;

    /// 一个窗口：里面是网页版（site 文件夹），这里只管网页做不了的事
    sealed class MainWindow : Form
    {
        // .example 是保留域名，不会真的联网；文件都来自程序文件夹
        const string Host = "geosketch.example", Root = "https://" + Host + "/";
        static Task<CoreWebView2Environment> environment;
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        static string BoundsFile => Path.Combine(Program.Data, "window.txt");

        public readonly int Slot;
        readonly bool first;
        readonly Document initial;
        readonly WebView2 web = new WebView2 { Dock = DockStyle.Fill };
        bool ready, closing;
        /// 问过网页要不要关，还没有回音
        DateTime? asked;

        public MainWindow(int slot, bool first, Document initial)
        {
            Slot = slot;
            this.first = first;
            this.initial = initial;
            Text = "GeoSketch";
            AutoScaleMode = AutoScaleMode.Dpi;
            dark = LastDark();
            ApplyTheme();
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
            MinimumSize = new Size(760, 520);
            Size = new Size(1280, 820);
            StartPosition = FormStartPosition.CenterScreen;
            LoadBounds();
            Controls.Add(web);
            Load += async (o, e) => await Start();
        }

        // MARK: 深色模式

        /// Windows 的“应用模式”是不是深色
        static bool SystemDark()
        {
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                    return k?.GetValue("AppsUseLightTheme") is int v && v == 0;
            }
            catch { return false; }
        }

        bool dark;
        static string ThemeFile => Path.Combine(Program.Data, "theme.txt");

        /// 上次用的外观（网页按设置算好后告诉我们）；没有记录就看系统。启动时先用它上色，网页加载前不闪
        static bool LastDark()
        {
            try { if (File.Exists(ThemeFile)) return File.ReadAllText(ThemeFile).Trim() == "dark"; } catch { }
            return SystemDark();
        }

        /// 窗口底色和标题栏：标题栏默认总是白的，要告诉系统用深色。外观由设置决定（跟随系统 / 浅色 / 深色），网页算好后发 theme 过来
        void ApplyTheme()
        {
            BackColor = dark ? Color.FromArgb(0x1C, 0x1C, 0x1E) : Color.FromArgb(0xF0, 0xF0, 0xEF);
            web.DefaultBackgroundColor = BackColor;   // 网页加载出来之前不闪白
            if (!IsHandleCreated) return;
            int on = dark ? 1 : 0;
            // 20 是 Windows 10 20H1 以后的编号，更早的版本用 19
            if (DwmSetWindowAttribute(Handle, 20, ref on, sizeof(int)) != 0) DwmSetWindowAttribute(Handle, 19, ref on, sizeof(int));
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyTheme();
        }


        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        async Task Start()
        {
            try
            {
                environment = environment ?? CoreWebView2Environment.CreateAsync(null, Path.Combine(Program.Data, "WebView2"));
                await web.EnsureCoreWebView2Async(await environment);
            }
            catch (Exception e)
            {
                environment = null;
                if (IsDisposed) return;
                if (e is WebView2RuntimeNotFoundException)
                {
                    if (MessageBox.Show(this, "这台电脑缺少微软的 WebView2 组件（Windows 11 自带，旧一些的 Windows 10 可能没有）。\n\n要打开微软的下载页面吗？装好后重新打开 GeoSketch。",
                                        "GeoSketch", MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
                        OpenLink("https://developer.microsoft.com/microsoft-edge/webview2/consumer/");
                }
                else MessageBox.Show(this, e.Message, "GeoSketch 打不开", MessageBoxButtons.OK, MessageBoxIcon.Error);
                Close();
                return;
            }
            var core = web.CoreWebView2;
            var dev = Environment.GetCommandLineArgs().Contains("--dev");
            core.Settings.AreDevToolsEnabled = dev;
            core.Settings.AreBrowserAcceleratorKeysEnabled = dev;     // F5、Ctrl+P 这些浏览器的键不要；拷贝粘贴不受影响
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.Settings.IsPinchZoomEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsSwipeNavigationEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.SetVirtualHostNameToFolderMapping(Host, Path.Combine(Program.Home, "site"), CoreWebView2HostResourceAccessKind.DenyCors);
            core.NavigationStarting += (o, e) => { if (!e.Uri.StartsWith(Root, StringComparison.Ordinal)) { e.Cancel = true; OpenLink(e.Uri); } };
            core.NewWindowRequested += (o, e) => { e.Handled = true; OpenLink(e.Uri); };
            core.ScriptDialogOpening += Dialog;
            core.WebMessageReceived += Received;
            core.ProcessFailed += (o, e) => { if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited) BeginInvoke((Action)core.Reload); };
            core.NavigationCompleted += (o, e) => { ready = e.IsSuccess; web.Focus(); };
            var boot = new Args { ["slot"] = Slot, ["first"] = first, ["version"] = Application.ProductVersion };
            if (initial != null) boot["initial"] = initial.Json;
            await core.AddScriptToExecuteOnDocumentCreatedAsync(Resource("bridge.js").Replace("__BOOT__", Json.Serialize(boot)));
            core.Navigate(Root + "index.html");

            // [调试] 把 %TEMP%\gs-cmd.js 的内容当脚本执行，结果写到 %TEMP%\gs-out.json
            try
            {
                var t = new System.Windows.Forms.Timer { Interval = 300 };
                t.Tick += async (s2, e2) =>
                {
                    try
                    {
                        var cmd = Path.Combine(Path.GetTempPath(), "gs-cmd.js");
                        if (!File.Exists(cmd)) return;
                        var js = File.ReadAllText(cmd);
                        File.Delete(cmd);
                        var res = await web.CoreWebView2.ExecuteScriptAsync(js);
                        File.WriteAllText(Path.Combine(Path.GetTempPath(), "gs-out.json"), res ?? "null");
                    }
                    catch (Exception ex)
                    {
                        try { File.WriteAllText(Path.Combine(Path.GetTempPath(), "gs-out.json"), "\"ERR:" + ex.Message.Replace("\\", "/").Replace("\"", "'") + "\""); } catch { }
                    }
                };
                t.Start();
            }
            catch { }
        }

        // MARK: 网页发来的请求

        void Received(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (!e.Source.StartsWith(Root, StringComparison.Ordinal)) return;
            asked = null;
            var m = Json.Deserialize<Args>(e.WebMessageAsJson);
            // 对话框会阻塞，不能在消息回调里直接弹
            BeginInvoke((Action)(async () =>
            {
                if (IsDisposed) return;
                var reply = new Args { ["id"] = m["id"] };
                try
                {
                    var command = (string)m["cmd"];
                    var args = m["args"] as Args ?? new Args();
                    reply["result"] = command == "read" ? await ClipboardBridge.ReadAsync(Handle)
                        : command == "http" ? await Http.Send(args, line => Post("http", new Args { ["rid"] = args["rid"], ["line"] = line }))
                        : Run(command, args);
                }
                catch (Exception x) { reply["error"] = x.Message; }
                if (!IsDisposed && web.CoreWebView2 != null) web.CoreWebView2.PostWebMessageAsJson(Json.Serialize(reply));
            }));
        }

        object Run(string cmd, Args a)
        {
            string s(string k) => a.TryGetValue(k, out var v) ? v as string ?? "" : "";
            switch (cmd)
            {
                                case "write": ClipboardBridge.Write(Handle, s("objects"), Convert.FromBase64String(s("png")), Convert.FromBase64String(s("flat")), s("svg"), a.TryGetValue("emf", out var emf) && emf is true); return true;
                case "open": return Open()?.Json;
                case "save": return Save(s("path"), s("name"), s("text"));
                case "exportFile": return Export(s("name"), Convert.FromBase64String(s("data")));
                case "exportAny": return ExportAny(s("name"), s("filter"), a.TryGetValue("exts", out var ex) ? ex as System.Collections.IList : null, a.TryGetValue("data", out var dd) ? dd as System.Collections.IList : null);
                case "svgBox":
                    {
                        // [改动] 用同一个渲染器量出墨迹框（SVG 用户坐标），裁剪以它为准
                        var bx = SvgInk.BoxJson(s("svg"));
                        return bx;
                    }
                case "svgToEmf":
                    {
                        // [改动] 给“导出 EMF”用：把 SVG 画成 EMF 字节（base64 返回给网页）
                        var mf = SvgEmf.Render(s("svg"), out _, out _);
                        var hmf = mf.GetHenhmetafile();
                        var need = EmfNative.GetEnhMetaFileBits(hmf, 0, null);
                        var buf = new byte[need];
                        need = EmfNative.GetEnhMetaFileBits(hmf, need, buf);
                        EmfNative.DeleteEnhMetaFile(hmf);
                        // [改动] 把图形数据塞进 EMF 注释里：插回 GeoSketch 能还原成可编辑对象（和 PNG / SVG 一样）
                        var geo = EmfComment.GeoBase64FromSvg(s("svg"));
                        if (geo != null) { buf = EmfComment.Embed(buf, geo); return Convert.ToBase64String(buf, 0, buf.Length); }
                        return Convert.ToBase64String(buf, 0, (int)need);
                    }
                case "tikzToWsd":
                    {
                        // [改动] TikZ 文本 → EduEditor .wsd（TikzWsd.cs 移植自 tikz2wsd.py）
                        var wsd = TikzWsd.Convert(s("tikz"));
                        return wsd == null ? "" : Convert.ToBase64String(wsd);
                    }
                case "wsdToObjects":
                    {
                        // [改动 2026-12-21] 插入 .wsd（EduEditor 文档）→ GeoSketch 对象片段 JSON（同 SDE 回读）
                        var wsd = Convert.FromBase64String(s("wsd"));
                        return SdeImport.ToObjectsFromWsd(wsd) ?? "";
                    }
                case "tikzBox":
                    {
                        // [改动 2026-12-21] 给 JS 算原生坐标系的 bbox 用：TikZ → "x0,y0,x1,y1,U"
                        return TikzWsd.BoxJson(s("tex"));
                    }
                case "writeSde":
                    {
                        // [改动] ⌘C 拷贝为 SDE Graphics：EduEditor 图形剪贴板格式 + GeoSketch Objects（自己可粘回）
                        return ClipboardBridge.WriteSde(Handle, Convert.FromBase64String(s("wsd")), s("objects"), s("axes") == "1", s("axesBox"), s("tickUnit"), s("originX"), s("originY"));
                    }
                case "copyWsd":
                    {
                        // [改动] 把 .wsd 文件放进剪贴板（CF_HDROP）：「拷贝为 WSD」
                        return ClipboardBridge.WriteWsd(Handle, Convert.FromBase64String(s("wsd")));
                    }
                case "newWindow":
                    Program.Current.NewWindow(s("text") == "" ? null : new Document { Path = s("path"), Name = s("name"), Text = s("text") },
                                              a.TryGetValue("slot", out var n) && n is int i ? i : (int?)null);
                    return true;
                case "theme":
                    dark = a.TryGetValue("dark", out var d) && d is true;
                    ApplyTheme();
                    try { File.WriteAllText(ThemeFile, dark ? "dark" : "light"); } catch { }
                    return true;
                case "title": Text = (a["changed"] is true ? "● " : "") + s("name") + " - GeoSketch"; return true;
                case "ask":
                    switch (MessageBox.Show(this, "要存储对“" + s("name") + "”的修改吗？", "GeoSketch", MessageBoxButtons.YesNoCancel, MessageBoxIcon.Question))
                    {
                        case DialogResult.Yes: return "save";
                        case DialogResult.No: return "discard";
                        default: return "cancel";
                    }
                case "close": closing = a.ContainsKey("sure"); BeginInvoke((Action)Close); return true;
                case "register": FileType.Register(); return true;
                case "httpCancel": Http.Cancel(s("rid")); return true;
                default: throw new InvalidOperationException("没有这个命令：" + cmd);
            }
        }

        /// 主动推给网页的消息
        void Post(string name, Args args)
        {
            if (InvokeRequired) { BeginInvoke((Action)(() => Post(name, args))); return; }
            if (!IsDisposed && web.CoreWebView2 != null) web.CoreWebView2.PostWebMessageAsJson(Json.Serialize(new Args { ["event"] = name, ["args"] = args }));
        }

        Document Open()
        {
            using (var d = new OpenFileDialog { Filter = "GeoSketch 画板、GeoGebra 文件|*.geosketch;*.json;*.ggb|GeoSketch 画板|*.geosketch;*.json|GeoGebra 文件|*.ggb|所有文件|*.*" })
                return d.ShowDialog(this) == DialogResult.OK ? Document.Read(d.FileName) : null;
        }

        Args Save(string path, string name, string text)
        {
            if (path == "")
                using (var d = new SaveFileDialog { Filter = "GeoSketch 画板|*.geosketch", FileName = name, DefaultExt = "geosketch" })
                {
                    if (d.ShowDialog(this) != DialogResult.OK) return null;
                    path = d.FileName;
                }
            Document.Write(path, new UTF8Encoding(false).GetBytes(text));
            return new Args { ["path"] = path, ["name"] = Path.GetFileName(path) };
        }

        /// 一个保存对话框里选格式：filter/exts/data 一一对应，按用户选的扩展名写对应字节
        bool ExportAny(string defaultName, string filter, System.Collections.IList exts, System.Collections.IList blobs)
        {
            if (exts == null || blobs == null || exts.Count == 0 || exts.Count != blobs.Count) return false;
            var ext0 = Path.GetExtension(defaultName).TrimStart('.').ToLowerInvariant();
            var idx = 1;
            for (var i = 0; i < exts.Count; i++)
                if (string.Equals(exts[i] as string, ext0, StringComparison.OrdinalIgnoreCase)) { idx = i + 1; break; }
            using (var d = new SaveFileDialog { FileName = defaultName, Filter = filter, FilterIndex = idx })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return false;
                var chosen = Path.GetExtension(d.FileName).TrimStart('.').ToLowerInvariant();
                var pick = -1;
                for (var i = 0; i < exts.Count; i++)
                    if (string.Equals(exts[i] as string, chosen, StringComparison.OrdinalIgnoreCase)) { pick = i; break; }
                if (pick < 0) pick = Math.Max(0, Math.Min(exts.Count - 1, d.FilterIndex - 1));
                Document.Write(d.FileName, Convert.FromBase64String(blobs[pick] as string ?? ""));
                return true;
            }
        }

        bool Export(string name, byte[] data)
        {
            var ext = Path.GetExtension(name);
            using (var d = new SaveFileDialog { FileName = name, DefaultExt = ext.TrimStart('.'), Filter = ext.TrimStart('.').ToUpperInvariant() + "|*" + ext })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return false;
                Document.Write(d.FileName, data);
                return true;
            }
        }

        // MARK: 窗口

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            // 关机、注销时不拦：自动备份还在，下次打开会恢复
            // 网页卡死、一直没有回音时，再点一次就直接关
            var stuck = asked is DateTime t && DateTime.UtcNow - t > TimeSpan.FromSeconds(3);
            if (!closing && ready && !stuck && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                asked = asked ?? DateTime.UtcNow;
                web.CoreWebView2.PostWebMessageAsJson("{\"event\":\"closing\"}");
            }
            if (!e.Cancel && WindowState != FormWindowState.Minimized) SaveBounds();
            base.OnFormClosing(e);
        }

        void SaveBounds()
        {
            var r = WindowState == FormWindowState.Normal ? Bounds : RestoreBounds;
            try { File.WriteAllText(BoundsFile, string.Join(",", r.X, r.Y, r.Width, r.Height, WindowState == FormWindowState.Maximized ? 1 : 0)); } catch { }
        }

        void LoadBounds()
        {
            try
            {
                var v = File.ReadAllText(BoundsFile).Split(',').Select(int.Parse).ToArray();
                var r = new Rectangle(v[0], v[1], v[2], v[3]);
                // 外接显示器拔掉之后，不要开在看不见的地方
                if (!Screen.AllScreens.Any(x => Rectangle.Intersect(x.WorkingArea, r).Width > 200 && Rectangle.Intersect(x.WorkingArea, r).Height > 150)) return;
                StartPosition = FormStartPosition.Manual;
                Bounds = r;
                if (v[4] == 1) WindowState = FormWindowState.Maximized;
            }
            catch { }
        }

        void Dialog(object sender, CoreWebView2ScriptDialogOpeningEventArgs e)
        {
            var later = e.GetDeferral();
            BeginInvoke((Action)(() =>
            {
                using (later)
                {
                    if (e.Kind == CoreWebView2ScriptDialogKind.Alert) MessageBox.Show(this, e.Message, "GeoSketch");
                    else if (e.Kind == CoreWebView2ScriptDialogKind.Confirm)
                    {
                        if (MessageBox.Show(this, e.Message, "GeoSketch", MessageBoxButtons.OKCancel) == DialogResult.OK) e.Accept();
                    }
                    else e.Accept();
                }
            }));
        }

        static void OpenLink(string url)
        {
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Scheme != "https" && u.Scheme != "http") return;
            try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); } catch { }
        }

        static string Resource(string name)
        {
            using (var r = new StreamReader(typeof(MainWindow).Assembly.GetManifestResourceStream(name), Encoding.UTF8)) return r.ReadToEnd();
        }
    }
}
