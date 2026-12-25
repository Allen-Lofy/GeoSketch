using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace GeoSketch
{
    /// 只有一个进程；新建、打开的画板开成窗口里的标签页，也可以移到单独的窗口。
    /// 再次启动时把要打开的文件交给已经在运行的那个
    sealed class Program : ApplicationContext
    {
        static readonly string Name = "GeoSketch-" + Environment.UserName + "-" + System.Diagnostics.Process.GetCurrentProcess().SessionId;
        public static readonly string Home = AppDomain.CurrentDomain.BaseDirectory;
        public static readonly string Data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GeoSketch");
        public static Program Current;

        readonly List<MainWindow> windows = new List<MainWindow>();
        readonly Control ui = new Control();

        [STAThread]
        static void Main(string[] args)
        {
            if (args.Contains("--mcp")) { Mcp.Run(); return; }
            if (args.Contains("--mcp-check")) { McpCheck.Run(args.Contains("--quiet")); return; }
            args = args.Where(a => a != "--dev").ToArray();
            if (!File.Exists(Path.Combine(Home, "site", "geo.wasm")) || !File.Exists(Path.Combine(Home, "Microsoft.Web.WebView2.WinForms.dll")))
            {
                MessageBox.Show("缺少文件。请先把整个压缩包解压出来，再运行里面的 GeoSketch.exe。", "GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var mutex = new Mutex(true, "Local\\" + Name, out var first))
            {
                if (!first && !ReplaceOther() && Send(args)) return;
                Directory.CreateDirectory(Data);
                FileType.Refresh();
                Current = new Program();
                Current.OpenAll(args);
                Application.Run(Current);
                GC.KeepAlive(mutex);
            }
        }

        Program()
        {
            ui.CreateControl();
            _ = ui.Handle;
            new Thread(Listen) { IsBackground = true }.Start();
        }

        /// 每个参数一个文件；没有就开一张空画板
        void OpenAll(string[] args)
        {
            var docs = args.Select(Document.TryRead).Where(d => d != null).ToList();
            if (docs.Count == 0) NewBoard(null, null);
            foreach (var d in docs) NewBoard(d, null);
        }

        /// 开一张画板：放进最近用过的窗口，没有窗口才新开。
        /// slot：自动备份的编号，恢复上次没正常关闭的画板时指定
        public void NewBoard(Document doc, int? slot)
        {
            var used = windows.SelectMany(w => w.Boards).Select(b => b.Slot).ToList();
            if (slot is int s && used.Contains(s)) return;
            // 这个文件已经开着：切过去，不开第二份
            if (doc != null && !string.IsNullOrEmpty(doc.Path))
                foreach (var w in windows)
                    if (w.Boards.FirstOrDefault(b => string.Equals(b.FilePath, doc.Path, StringComparison.OrdinalIgnoreCase)) is Board open) { w.Show(open); return; }
            var n = slot ?? Enumerable.Range(0, 100000).First(i => !used.Contains(i));
            var board = new Board(n, !started, doc);
            started = true;
            var window = windows.LastOrDefault() ?? NewWindow(null);
            window.Add(board);
            window.Show(board);
        }

        /// windows 按最近用过的排，最后一个最近
        MainWindow NewWindow(MainWindow beside)
        {
            var form = new MainWindow();
            if (beside != null && beside.WindowState == FormWindowState.Normal)
            {
                form.StartPosition = FormStartPosition.Manual;
                form.Location = beside.Location + new System.Drawing.Size(28, 28);
            }
            windows.Add(form);
            form.Activated += (o, e) => { windows.Remove(form); windows.Add(form); };
            form.FormClosed += (o, e) => { windows.Remove(form); if (windows.Count == 0) ExitThread(); };
            form.Show();
            return form;
        }

        /// 标签右键“移到新窗口”：两张画板并排看
        /// 切到这个标签页，它的窗口放到最前
        public void ShowBoard(Board board) => windows.FirstOrDefault(w => w.Boards.Contains(board))?.Show(board);

        public void MoveToNewWindow(MainWindow from, Board board)
        {
            var to = NewWindow(from);
            from.Remove(board);
            to.Add(board);
            to.Activate();
        }

        /// 第一张画板负责恢复上次没正常关闭的其他画板，只做一次
        bool started;

        /// 正在运行的是另一个版本：不能悄悄交给它（不然下载了新版，打开的还是旧版）。
        /// 问过以后关掉它，返回 true 表示它已经退出、由这个版本接着启动
        static bool ReplaceOther()
        {
            var old = Other(out var version);
            if (old == null) return false;
            using (old)
            {
                var mine = Application.ProductVersion;
                if (MessageBox.Show("GeoSketch " + version + " 正开着，这次要打开的是 " + mine + "。两个版本不能同时开。\n\n"
                                    + "要关掉 " + version + "，换成 " + mine + " 吗？没存的画板，它关之前会先问你。",
                                    "GeoSketch", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return false;
                while (true)
                {
                    Native.CloseWindows(old.Id);
                    // 它正在问要不要保存、选存在哪里时一直等；没有在问、过了 8 秒还没退出，才提示
                    for (var idle = 0; idle < 16; idle = Native.HasDialog(old.Id) ? 0 : idle + 1)
                        if (old.WaitForExit(500)) return true;
                    if (MessageBox.Show("GeoSketch " + version + " 还没有关掉。\n\n请在它的窗口里存好画板并关掉所有窗口，再点“重试”。",
                                        "GeoSketch", MessageBoxButtons.RetryCancel, MessageBoxIcon.Information) != DialogResult.Retry) return false;
                }
            }
        }

        static System.Diagnostics.Process Other(out string version)
        {
            version = null;
            using (var me = System.Diagnostics.Process.GetCurrentProcess())
                foreach (var p in System.Diagnostics.Process.GetProcessesByName(me.ProcessName))
                {
                    try
                    {
                        if (p.Id != me.Id && p.SessionId == me.SessionId && !IsMcp(p.Id))
                        {
                            version = System.Diagnostics.FileVersionInfo.GetVersionInfo(p.MainModule.FileName).ProductVersion;
                            if (!string.IsNullOrEmpty(version) && version != Application.ProductVersion) return p;
                        }
                    }
                    catch { }   // 刚好退出，或者没有权限看
                    p.Dispose();
                }
            return null;
        }

        /// AI 客户端在后台开着的 MCP 服务：没有窗口，不用问要不要关
        static bool IsMcp(int process)
        {
            if (!Mutex.TryOpenExisting(Mcp.Mark(process), out var m)) return false;
            m.Dispose();
            return true;
        }

        static bool Send(string[] args)
        {
            try
            {
                using (var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out))
                {
                    pipe.Connect(3000);
                    // 让已经在运行的窗口可以到前面来
                    Native.AllowSetForegroundWindow(-1);
                    var bytes = Encoding.UTF8.GetBytes(string.Join("\n", args.Select(a => { try { return Path.GetFullPath(a); } catch { return a; } })));
                    pipe.Write(bytes, 0, bytes.Length);
                }
                return true;
            }
            catch { return false; }
        }

        void Listen()
        {
            while (true)
            {
                try
                {
                    using (var pipe = new NamedPipeServerStream(Name, PipeDirection.In, 1))
                    {
                        pipe.WaitForConnection();
                        string text;
                        using (var r = new StreamReader(pipe, Encoding.UTF8)) text = r.ReadToEnd();
                        ui.BeginInvoke((Action)(() => OpenAll(text.Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries))));
                    }
                }
                catch { Thread.Sleep(500); }
            }
        }
    }

    /// 一个画板文件
    sealed class Document
    {
        public string Path, Name, Text;

        public static Document Read(string path)
        {
            if (new FileInfo(path).Length > 200_000_000) throw new IOException("文件太大");
            // GeoGebra 文件是 zip：交给网页转换。没有对应的路径，存盘时另存为 .geosketch，不碰原文件
            if (System.IO.Path.GetExtension(path).Equals(".ggb", StringComparison.OrdinalIgnoreCase))
                return new Document { Path = "", Name = System.IO.Path.GetFileName(path), Text = "ggb:" + Convert.ToBase64String(File.ReadAllBytes(path)) };
            return new Document { Path = path, Name = System.IO.Path.GetFileName(path), Text = File.ReadAllText(path, Encoding.UTF8) };
        }

        public static Document TryRead(string path)
        {
            try { return Read(System.IO.Path.GetFullPath(path)); }
            catch (Exception e)
            {
                MessageBox.Show(path + "\n" + e.Message, "打不开文件", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return null;
            }
        }

        /// 先写到旁边的临时文件再换过去，写到一半断电也不会弄坏原来的文件
        public static void Write(string path, byte[] data)
        {
            var temp = path + ".tmp" + Guid.NewGuid().ToString("N").Substring(0, 6);
            try
            {
                File.WriteAllBytes(temp, data);
                if (File.Exists(path)) File.Replace(temp, path, null); else File.Move(temp, path);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }

        public Dictionary<string, object> Json => new Dictionary<string, object> { ["path"] = Path, ["name"] = Name, ["text"] = Text };
    }
}
