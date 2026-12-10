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
    /// 只有一个进程，可以有多个窗口；再次启动时把要打开的文件交给已经在运行的那个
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
            args = args.Where(a => a != "--dev").ToArray();
            if (!File.Exists(Path.Combine(Home, "site", "geo.wasm")) || !File.Exists(Path.Combine(Home, "Microsoft.Web.WebView2.WinForms.dll")))
            {
                MessageBox.Show("缺少文件。请先把整个压缩包解压出来，再运行里面的 GeoSketch.exe。", "GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            using (var mutex = new Mutex(true, "Local\\" + Name, out var first))
            {
                if (!first && Send(args)) return;
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Directory.CreateDirectory(Data);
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

        /// 每个参数一个文件；没有就开一个空窗口
        void OpenAll(string[] args)
        {
            var docs = args.Select(Document.TryRead).Where(d => d != null).ToList();
            if (docs.Count == 0) NewWindow(null, null);
            foreach (var d in docs) NewWindow(d, null);
        }

        /// slot：自动备份的编号，恢复上次没正常关闭的窗口时指定
        public void NewWindow(Document doc, int? slot)
        {
            if (slot is int s && windows.Any(w => w.Slot == s)) return;
            var n = slot ?? Enumerable.Range(0, 100).First(i => windows.All(w => w.Slot != i));
            var form = new MainWindow(n, !started, doc);
            started = true;
            if (windows.Count > 0)
            {
                var last = windows[windows.Count - 1];
                form.StartPosition = FormStartPosition.Manual;
                if (last.WindowState == FormWindowState.Normal) form.Location = last.Location + new System.Drawing.Size(28, 28);
            }
            windows.Add(form);
            form.FormClosed += (o, e) => { windows.Remove(form); if (windows.Count == 0) ExitThread(); };
            form.Show();
            form.Activate();
        }

        /// 第一个窗口负责恢复上次没正常关闭的其他窗口，只做一次
        bool started;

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
