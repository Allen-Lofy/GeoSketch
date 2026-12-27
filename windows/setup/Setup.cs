using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace GeoSketch
{
    /// 安装程序的界面。解压到临时文件夹后运行里面的 GeoSketch.exe --install，真正的安装在 ../Install.cs。
    /// 不显示界面：GeoSketch-Setup.exe /S [/D=文件夹]。画板里点了更新（../Updater.cs）：/update [/D=文件夹]，直接开始，装好就打开新版
    sealed class Setup : Form
    {
        const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\GeoSketch";
        static readonly string Version = Application.ProductVersion.Split('+')[0].Replace("-dev", "");

        [STAThread]
        static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var quiet = args.Any(a => a.Equals("/S", StringComparison.OrdinalIgnoreCase));
            var at = args.FirstOrDefault(a => a.StartsWith("/D=", StringComparison.OrdinalIgnoreCase))?.Substring(3).Trim('"');
            if (!Environment.Is64BitOperatingSystem)
            {
                if (!quiet) MessageBox.Show("GeoSketch 需要 64 位的 Windows 10 或 11，这台电脑是 32 位的。", "GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 1;
            }
            if (!quiet) { Application.Run(new Setup(at, args.Any(a => a.Equals("/update", StringComparison.OrdinalIgnoreCase)))); return 0; }
            try { Work(Check(at ?? Installed() ?? Usual), Installed() == null || HasIcon, true, true, _ => { }); return 0; }
            catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
        }

        static string Usual => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "GeoSketch");
        static string Registered(string name) { using (var k = Registry.CurrentUser.OpenSubKey(Key)) return k?.GetValue(name) as string; }
        /// 已经装在哪里；没装过是 null
        static string Installed() => Registered("InstallLocation") is string s && File.Exists(Path.Combine(s, "GeoSketch.exe")) ? s : null;

        static bool HasIcon => File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "GeoSketch.lnk"));

        /// 选的文件夹里有别的东西时，装进它下面的 GeoSketch
        static string Check(string folder)
        {
            folder = Path.GetFullPath(folder);
            // 平常的位置总是可以：卸载后可能还留着用户自己放的文件
            bool free(string d) => string.Equals(d.TrimEnd('\\'), Usual, StringComparison.OrdinalIgnoreCase) || !Directory.Exists(d) || !Directory.EnumerateFileSystemEntries(d).Any() || File.Exists(Path.Combine(d, "GeoSketch.exe"));
            if (free(folder)) return folder;
            var inner = Path.Combine(folder, "GeoSketch");
            if (free(inner)) return inner;
            throw new IOException("这个文件夹里有别的东西，请换一个：\n" + inner);
        }

        /// 解压、安装。progress：0–100
        static void Work(string target, bool desktop, bool files, bool quiet, Action<int> progress)
        {
            var temp = Path.Combine(Path.GetTempPath(), "GeoSketch-setup-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            var report = temp + ".txt";
            try
            {
                using (var zip = new ZipArchive(Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"), ZipArchiveMode.Read))
                {
                    var n = 0;
                    foreach (var e in zip.Entries)
                    {
                        // 包里的都在 GeoSketch/ 下面
                        var name = e.FullName.Substring(e.FullName.IndexOf('/') + 1);
                        if (name != "" && !name.EndsWith("/"))
                        {
                            var file = Path.Combine(temp, name.Replace('/', '\\'));
                            Directory.CreateDirectory(Path.GetDirectoryName(file));
                            using (var from = e.Open()) using (var to = File.Create(file)) from.CopyTo(to);
                        }
                        progress(++n * 70 / zip.Entries.Count);
                    }
                }
                var info = new ProcessStartInfo(Path.Combine(temp, "GeoSketch.exe"), "--install \"" + target.TrimEnd('\\') + "\"" + (desktop ? " --desktop" : "") + (files ? " --files" : "") + (quiet ? " --quiet" : "") + " --report \"" + report + "\"")
                    { UseShellExecute = false, WorkingDirectory = temp };
                using (var p = Process.Start(info)) p.WaitForExit();
                var said = File.Exists(report) ? File.ReadAllText(report) : "安装中途停了。如果安全软件有提示，请选择允许，再试一次。";
                if (said != "") throw new IOException(said);
                progress(100);
            }
            finally
            {
                try { File.Delete(report); } catch { }
                try { Directory.Delete(temp, true); } catch { }
            }
        }

        // MARK: 界面

        static readonly Color Ink = Color.FromArgb(28, 32, 40), Soft = Color.FromArgb(98, 104, 116), Blue = Color.FromArgb(29, 98, 224);
        readonly Label heading = new Label { AutoSize = true, ForeColor = Ink }, detail = new Label { ForeColor = Soft };
        readonly Panel choices = new Panel();
        readonly Label done = new Label { ForeColor = Ink };
        readonly TextBox place = new TextBox { ReadOnly = true, TabStop = false, BackColor = Color.White, ForeColor = Ink };
        readonly CheckBox desktop = new CheckBox { Text = "在桌面放一个图标", Checked = true, AutoSize = true, ForeColor = Ink };
        readonly CheckBox files = new CheckBox { Text = "双击 .geosketch 文件时用 GeoSketch 打开", Checked = true, AutoSize = true, ForeColor = Ink };
        readonly ProgressBar bar = new ProgressBar { Visible = false };
        readonly Button go = new Button { FlatStyle = FlatStyle.Flat, BackColor = Blue, ForeColor = Color.White }, cancel = new Button { Text = "取消", FlatStyle = FlatStyle.System };
        readonly string old = Installed();
        bool working, finished;

        public Setup(string at, bool now)
        {
            Text = "GeoSketch 安装程序";
            Font = new Font("Microsoft YaHei UI", 9f);
            AutoScaleDimensions = new SizeF(96, 96);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(500, 330);
            BackColor = Color.White;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("icon.ico")) Icon = new Icon(s);
            var picture = Image.FromStream(Assembly.GetExecutingAssembly().GetManifestResourceStream("icon.png"));

            var update = old != null;
            var was = update ? Registered("DisplayVersion")?.Split('+')[0].Replace("-dev", "") : null;
            Controls.Add(new PictureBox { Image = picture, SizeMode = PictureBoxSizeMode.Zoom, Bounds = new Rectangle(28, 26, 64, 64) });
            heading.Font = new Font(Font.FontFamily, 15f);
            heading.Text = update ? "更新 GeoSketch" : "安装 GeoSketch";
            heading.Location = new Point(108, 28);
            detail.Bounds = new Rectangle(111, 62, 360, 40);
            detail.Text = update && was != Version ? "现在装的是 " + was + "，要换成 " + Version + "。设置和模板都会留着。"
                : update ? "已经装过 " + Version + "，会重新装一遍。设置和模板都会留着。" : "版本 " + Version + "，不需要管理员权限。";
            Controls.Add(heading); Controls.Add(detail);

            choices.Bounds = new Rectangle(28, 116, 444, 130);
            choices.Controls.Add(new Label { Text = "装在", AutoSize = true, ForeColor = Soft, Location = new Point(0, 0) });
            place.Bounds = new Rectangle(0, 22, 350, 26);
            place.Text = at ?? old ?? Usual;
            var change = new Button { Text = "更改…", FlatStyle = FlatStyle.System, Bounds = new Rectangle(360, 20, 84, 28), Enabled = !update };
            change.Click += (o, e) =>
            {
                using (var d = new FolderBrowserDialog { Description = "把 GeoSketch 装在哪里", SelectedPath = Directory.Exists(place.Text) ? place.Text : "" })
                    if (d.ShowDialog(this) == DialogResult.OK) try { place.Text = Check(d.SelectedPath); } catch (Exception x) { Say(x.Message); }
            };
            desktop.Location = new Point(0, 66); files.Location = new Point(0, 94);
            choices.Controls.Add(place); choices.Controls.Add(change); choices.Controls.Add(desktop); choices.Controls.Add(files);
            // 更新时不自作主张：桌面图标原来没有就不加
            if (update) desktop.Checked = HasIcon;
            Controls.Add(choices);

            done.Bounds = choices.Bounds;
            Controls.Add(done);

            bar.Bounds = new Rectangle(28, 252, 444, 6);
            Controls.Add(bar);
            Controls.Add(new Label { Text = "免费的自由软件（AGPL-3.0）", AutoSize = true, ForeColor = Soft, Location = new Point(27, 286) });
            go.Bounds = new Rectangle(262, 278, 118, 32); cancel.Bounds = new Rectangle(388, 278, 84, 32);
            go.FlatAppearance.BorderSize = 0;
            go.Text = update ? "更新" : "安装";
            go.Click += async (o, e) => { if (finished) Open(); else await Begin(); };
            cancel.Click += (o, e) => Close();
            Controls.Add(go); Controls.Add(cancel);
            AcceptButton = go; CancelButton = cancel;
            Shown += async (o, e) =>
            {
                place.SelectionLength = 0; go.Focus();
                if (!now) return;
                await Begin();
                if (finished) Open();
            };
            FormClosing += (o, e) => { if (working) e.Cancel = true; };
        }

        async Task Begin()
        {
            string target;
            try { target = Check(place.Text); place.Text = target; } catch (Exception e) { Say(e.Message); return; }
            working = true; choices.Enabled = go.Enabled = cancel.Enabled = false; bar.Visible = true; bar.Value = 0;
            go.BackColor = Color.FromArgb(170, 190, 225);
            bool d = desktop.Checked, f = files.Checked;
            Exception bad = null;
            try { await Task.Run(() => Work(target, d, f, false, v => BeginInvoke((Action)(() => bar.Value = v)))); } catch (Exception e) { bad = e; }
            working = false; go.Enabled = cancel.Enabled = true; go.BackColor = Blue; bar.Visible = false;
            if (bad != null) { choices.Enabled = true; if (bad.Message != "取消了") Say(bad.Message); return; }
            finished = true; choices.Hide();
            done.Text = "在开始菜单里可以找到 GeoSketch。\n\n用 AI 软件画图（MCP）的话，打开后到 设置 → AI 助手 里点“拷贝配置”，贴进那个软件。以后更新不用重新贴。\n\n要卸载，到 Windows 的 设置 → 应用 → 已安装的应用。";
            heading.Text = "装好了"; detail.Text = "GeoSketch " + Version;
            go.Text = "打开 GeoSketch"; cancel.Text = "关闭";
            go.Focus();
        }

        void Open()
        {
            try { using (Process.Start(new ProcessStartInfo(Path.Combine(place.Text, "GeoSketch.exe")) { UseShellExecute = false, WorkingDirectory = place.Text })) { } } catch (Exception e) { Say(e.Message); return; }
            Close();
        }

        void Say(string what) => MessageBox.Show(this, what, "GeoSketch 安装程序", MessageBoxButtons.OK, MessageBoxIcon.Warning);
    }
}
