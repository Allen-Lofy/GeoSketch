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

    /// 一张画板（窗口里的一个标签页）：里面是网页版（site 文件夹），这里只管网页做不了的事
    sealed class Board : Panel
    {
        // .example 是保留域名，不会真的联网；文件都来自程序文件夹
        const string Host = "geosketch.example", Root = "https://" + Host + "/";
        static Task<CoreWebView2Environment> environment;
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        public readonly int Slot;
        readonly bool first;
        readonly Document initial;
        WebView2 web;
        bool ready, closed;
        /// 问过网页要不要关，还没有回音
        DateTime? asked;

        /// 标签上的名字；有没有没存的改动
        public string Title { get; private set; } = BoardNames.Default;
        public bool Changed { get; private set; }
        /// 对应的文件；还没存过为空
        public string FilePath { get; private set; } = "";
        public event Action TitleChanged, ThemeChanged, Closed;
        /// 问过要不要保存，用户选了取消
        public event Action CloseCancelled;
        /// Ctrl+Tab 这类归窗口管的键；返回 true 表示用掉了
        public Func<Keys, bool> WindowKey;
        /// 网页里的标签栏、顶栏要窗口做的事（MainWindow.FromPage）
        public Func<Board, string, Args, object> Ask;

        public Board(int slot, bool first, Document initial, string title = null)
        {
            Slot = slot;
            this.first = first;
            this.initial = initial;
            Title = !string.IsNullOrEmpty(title) ? title : BoardNames.Pick(initial?.Path, initial?.Name, null);
            FilePath = initial?.Path ?? "";
            Dock = DockStyle.Fill;
            dark = LastDark();
            NewWeb();
            SharedStore.Changed += Stored;
            Disposed += (o, e) => SharedStore.Changed -= Stored;
        }

        /// 别的标签页、别的程序（MCP）改了设置、模板
        void Stored(string key, string value, object source) { if (source != this && ready) Post("stored", new Args { ["k"] = key, ["v"] = value }); }

        /// 放一个网页控件；上一个没启动成功的不能再用，换新的
        void NewWeb()
        {
            var old = web;
            web = new WebView2 { Dock = DockStyle.Fill };
            ApplyTheme();
            Controls.Add(web);
            web.KeyDown += (o, e) => { if (WindowKey?.Invoke(e.KeyData) == true) e.Handled = true; };
            if (old == null) return;
            Controls.Remove(old);
            try { old.Dispose(); } catch { }
        }

        bool started;
        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            if (started) return;
            started = true;
            // 等画板真正放进窗口、排好大小再开网页
            BeginInvoke((Action)(async () => await Start()));
        }

        public void FocusCanvas() { if (ready) web.Focus(); }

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
        public bool Dark => dark;
        static string ThemeFile => Path.Combine(Program.Data, "theme.txt");

        /// 上次用的外观（网页按设置算好后告诉我们）；没有记录就看系统。启动时先用它上色，网页加载前不闪
        public static bool LastDark()
        {
            try { if (File.Exists(ThemeFile)) return File.ReadAllText(ThemeFile).Trim() == "dark"; } catch { }
            return SystemDark();
        }

        /// 外观由设置决定（跟随系统 / 浅色 / 深色），网页算好后发 theme 过来
        void ApplyTheme()
        {
            BackColor = MainWindow.Back(dark);
            web.DefaultBackgroundColor = BackColor;   // 网页加载出来之前不闪白
        }

        /// 平常的数据文件夹（设置、自动备份都在里面）；它打不开时用备用的
        const string DataFolder = "WebView2", SpareFolder = "WebView2-备用";
        static string folder = DataFolder, opened;     // opened：environment 用的是哪个

        /// 启动网页控件，成功返回 null。偶尔一次起不来，过一会儿再试；还不行就换一个数据文件夹
        /// （原来那个的权限被改坏了，或者被 AI 软件沙箱里的旧版 MCP 占着：0x800700AA）
        async Task<Exception> Load()
        {
            Exception problem = null;
            const int turns = 4;
            for (var turn = 1; turn <= turns; turn++)
            {
                var use = turn == 4 ? SpareFolder + "2" : turn == 3 ? SpareFolder : folder;
                try
                {
                    TryWrite(Path.Combine(Program.Data, use));
                    if (environment == null || opened != use)
                    {
                        opened = use;
                        environment = CoreWebView2Environment.CreateAsync(null, Path.Combine(Program.Data, use));
                    }
                    await web.EnsureCoreWebView2Async(await environment);
                    var change = use != folder;
                    folder = use;
                    // 设置、模板另外存着（SharedStore），换了文件夹也在；自动备份和 AI 密钥在原来的里面，要说一声
                    if (change)
                        MessageBox.Show(this, StartProblem.Spare(problem, DataFolder), "GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return null;
                }
                catch (Exception e)
                {
                    environment = null;
                    if (IsDisposed || e is WebView2RuntimeNotFoundException) return e;
                    StartProblem.Log("第 " + turn + " 次启动界面，数据文件夹 " + use, e);
                    problem = problem ?? e;
                    if (turn == turns) break;
                    if (e is UnauthorizedAccessException || e is IOException) turn = Math.Max(turn, 2);     // 写不进去，再试也一样：直接换备用的
                    else await Task.Delay(800);
                    if (IsDisposed) return e;
                    NewWeb();
                }
            }
            return problem;
        }

        /// 数据文件夹能不能写。写不了时 WebView2 会自己弹一个英文的框，所以先试一下
        static void TryWrite(string path)
        {
            foreach (var d in new[] { path, Path.Combine(path, "EBWebView") })
            {
                Directory.CreateDirectory(d);
                var f = Path.Combine(d, "geosketch-" + Guid.NewGuid().ToString("N") + ".tmp");
                File.WriteAllText(f, "");
                File.Delete(f);
            }
        }

        async Task Start()
        {
            var problem = await Load();
            if (IsDisposed) return;
            if (problem != null)
            {
                if (problem is WebView2RuntimeNotFoundException)
                {
                    if (MessageBox.Show(this, "这台电脑缺少微软的 WebView2 组件（Windows 11 自带，旧一些的 Windows 10 可能没有）。\n\n要打开微软的下载页面吗？装好后重新打开 GeoSketch。",
                                        "GeoSketch", MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
                        OpenLink("https://developer.microsoft.com/microsoft-edge/webview2/consumer/");
                }
                else MessageBox.Show(this, StartProblem.Explain(problem), "GeoSketch 打不开", MessageBoxButtons.OK, MessageBoxIcon.Error);
                Finish();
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
            core.NavigationCompleted += (o, e) => { ready = e.IsSuccess; if (Visible) web.Focus(); };
            var boot = new Args { ["slot"] = Slot, ["first"] = first, ["name"] = Title, ["version"] = Application.ProductVersion, ["exe"] = Application.ExecutablePath, ["installed"] = Updater.Installed };
            if (Updater.Test != null) boot["updateApi"] = Updater.Test;
            if (initial != null) boot["initial"] = initial.Json;
            await core.AddScriptToExecuteOnDocumentCreatedAsync(Resource("bridge.js").Replace("__BOOT__", Json.Serialize(boot)));
            core.Navigate(Root + "index.html");

            // [调试] 把 %TEMP%\gs-cmd.js 的内容当脚本执行，结果写到 %TEMP%\gs-out.json。只在带 --dev 启动时开
            if (!dev) return;
            try
            {
                var t = new System.Windows.Forms.Timer { Interval = 300 };
                t.Tick += async (s2, e2) =>
                {
                    if (IsDisposed || web.CoreWebView2 == null) { t.Stop(); return; }
                    if (!Visible) return;   // 只在当前的画板里执行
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
                    reply["result"] = command == "read" ? await ClipboardBridge.ReadAsync(Handle, EEUnit(args))
                        : command == "http" ? await Http.Send(args, line => Post("http", new Args { ["rid"] = args["rid"], ["line"] = line }))
                        : command == "update" ? await Download(args)
                        : Run(command, args);
                }
                catch (Exception x) { reply["error"] = x.Message; }
                if (!IsDisposed && web.CoreWebView2 != null) web.CoreWebView2.PostWebMessageAsJson(Json.Serialize(reply));
            }));
        }

        async Task<object> Download(Args a)
        {
            await Updater.Download((string)a["url"], (string)a["sha256"], (string)a["version"], n => Post("updated", new Args { ["got"] = n }));
            return true;
        }

        static double EEUnit(Args args) => args.TryGetValue("unit", out var v) && v != null
            ? Convert.ToDouble(v, System.Globalization.CultureInfo.InvariantCulture) : SdeImport.LegacyUnit;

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
                        return SdeImport.ToObjectsFromWsd(wsd, EEUnit(a)) ?? "";
                    }
                case "tikzBox":
                    {
                        // [改动 2026-12-21] 给 JS 算图的尺寸用：TikZ → "x0,y0,x1,y1,U"
                        return TikzWsd.BoxJson(s("tex"));
                    }
                case "writeSde":
                    {
                        // [改动] ⌘C 拷贝为 SDE Graphics：EduEditor 图形剪贴板格式 + GeoSketch Objects（自己可粘回）
                        return ClipboardBridge.WriteSde(Handle, Convert.FromBase64String(s("wsd")), s("objects"));
                    }
                case "copyWsd":
                    {
                        // [改动] 把 .wsd 文件放进剪贴板（CF_HDROP）：「拷贝为 WSD」
                        return ClipboardBridge.WriteWsd(Handle, Convert.FromBase64String(s("wsd")));
                    }
                case "newWindow":
                    Program.Current.NewBoard(s("text") == "" ? null : new Document { Path = s("path"), Name = s("name"), Text = s("text") },
                                              a.TryGetValue("slot", out var n) && n is int i ? i : (int?)null);
                    return true;
                case "activate": Program.Current.ShowBoard(this); return true;
                case "theme":
                    dark = a.TryGetValue("dark", out var d) && d is true;
                    ApplyTheme();
                    ThemeChanged?.Invoke();
                    try { File.WriteAllText(ThemeFile, dark ? "dark" : "light"); } catch { }
                    return true;
                case "title": Title = s("name"); Changed = a["changed"] is true; TitleChanged?.Invoke(); return true;
                case "tab": case "window": return Ask?.Invoke(this, cmd + " " + s("op"), a);
                case "ask":
                    switch (MessageBox.Show(this, "要存储对“" + s("name") + "”的修改吗？", "GeoSketch", MessageBoxButtons.YesNoCancel, MessageBoxIcon.Question))
                    {
                        case DialogResult.Yes: return "save";
                        case DialogResult.No: return "discard";
                        default: CloseCancelled?.Invoke(); return "cancel";
                    }
                case "close": BeginInvoke((Action)Finish); return true;
                case "register": FileType.Register(); return true;
                case "updateCancel": Updater.Cancel(); return true;
                case "updateNow": BeginInvoke((Action)Program.Current.CloseToUpdate); return true;
                case "httpCancel": Http.Cancel(s("rid")); return true;
                case "prefs": return new Args { ["ready"] = SharedStore.Ready, ["prefs"] = SharedStore.All() };
                case "fill": SharedStore.Fill((Args)a["prefs"]); return true;
                case "store": SharedStore.Set(s("k"), s("v"), this); return true;
                default: throw new InvalidOperationException("没有这个命令：" + cmd);
            }
        }

        /// 主动推给网页的消息
        public void Post(string name, Args args)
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
                    if (d.ShowDialog(this) != DialogResult.OK) { CloseCancelled?.Invoke(); return null; }
                    path = d.FileName;
                }
            Document.Write(path, new UTF8Encoding(false).GetBytes(text));
            FilePath = path;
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

        // MARK: 关闭

        /// 用户要关这一页：先让网页问要不要保存，它问完会发 close 过来
        public void RequestClose()
        {
            // 网页卡死、一直没有回音时，再点一次就直接关
            var stuck = asked is DateTime t && DateTime.UtcNow - t > TimeSpan.FromSeconds(3);
            if (!ready || stuck) { Finish(); return; }
            asked = asked ?? DateTime.UtcNow;
            web.CoreWebView2.PostWebMessageAsJson("{\"event\":\"closing\"}");
        }

        public bool IsClosed => closed;

        void Finish()
        {
            if (IsDisposed || closed) return;
            closed = true;
            Closed?.Invoke();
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
            using (var r = new StreamReader(typeof(Board).Assembly.GetManifestResourceStream(name), Encoding.UTF8)) return r.ReadToEnd();
        }
    }
}
