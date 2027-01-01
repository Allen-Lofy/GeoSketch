using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace GeoSketch
{
    using Args = Dictionary<string, object>;

    /// 一个窗口：整个是当前画板的网页，顶栏和标签栏也画在里面（web/site/tabs.js）；
    /// 这里管标签名单、窗口边框和右上角三个按钮
    sealed class MainWindow : Form
    {
        static string BoundsFile => Path.Combine(Program.Data, "window.txt");

        readonly List<Board> boards = new List<Board>();
        readonly CaptionButtons buttons;
        /// 网页一个 CSS 像素是几个屏幕像素；网页说了才准（系统里可以把字单独放大）
        double? pageScale;
        double PageScale => pageScale ?? DeviceDpi / 96.0;
        Board current;
        bool dark;
        /// 正在一张一张地关（点了窗口的 ✕）
        bool closingAll;

        public IReadOnlyList<Board> Boards => boards;

        public MainWindow()
        {
            Text = "GeoSketch";
            AutoScaleMode = AutoScaleMode.Dpi;
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
            MinimumSize = new Size(760, 520);
            Size = new Size(1280, 820);
            StartPosition = FormStartPosition.CenterScreen;
            LoadBounds();
            buttons = new CaptionButtons(this);
            Controls.Add(buttons);
            dark = Board.LastDark();
            ApplyTheme();
        }

        // MARK: 标签

        public void Add(Board b)
        {
            b.TitleChanged += Refill;
            b.ThemeChanged += FollowTheme;
            b.Closed += BoardClosed;
            b.CloseCancelled += StopClosing;
            b.WindowKey = WindowKey;
            b.Ask = FromPage;
            boards.Add(b);   // 新画板排在最后
            Controls.Add(b);
            buttons.BringToFront();
            Select(b);
        }

        /// 从这个窗口拿走，画板本身不关
        public void Remove(Board b)
        {
            var i = boards.IndexOf(b);
            if (i < 0) return;
            b.TitleChanged -= Refill;
            b.ThemeChanged -= FollowTheme;
            b.Closed -= BoardClosed;
            b.CloseCancelled -= StopClosing;
            b.WindowKey = null;
            b.Ask = null;
            boards.RemoveAt(i);
            if (current == b)
            {
                current = null;
                if (boards.Count > 0) Select(boards[Math.Min(i, boards.Count - 1)]);
            }
            Controls.Remove(b);
            if (boards.Count == 0) Close(); else Refill();
        }

        void Select(Board b)
        {
            if (current != b)
            {
                current = b;
                buttons.Dim = 0;
                b.Visible = true;
                foreach (var o in boards) if (o != b) o.Visible = false;
                FollowTheme();
            }
            Refill();
            b.FocusCanvas();
        }

        /// 切到这张画板，并把窗口放到前面
        public void Show(Board b)
        {
            Select(b);
            if (WindowState == FormWindowState.Minimized) Native.Restore(Handle);
            Activate();
        }

        void Step(int by)
        {
            if (boards.Count > 1) Select(boards[(boards.IndexOf(current) + by + boards.Count) % boards.Count]);
        }

        void Refill()
        {
            if (current != null) Text = (current.Changed ? "● " : "") + current.Title + " - GeoSketch";
            var m = TabList();
            foreach (var b in boards) b.Post("boards", m);
        }

        /// 给网页画标签用：每张的编号、名字、有没有没存的改动，现在是哪张，标签栏滚到哪
        Args TabList() => new Args
        {
            ["list"] = boards.Select(b => new Args { ["id"] = b.Slot, ["title"] = b.Title, ["changed"] = b.Changed }).ToArray(),
            ["now"] = current?.Slot ?? -1, ["x"] = tabScroll,
        };
        object tabScroll;

        /// 网页里的标签栏、顶栏
        object FromPage(Board from, string what, Args a)
        {
            int num(string k) => a.TryGetValue(k, out var v) && v != null ? Convert.ToInt32(v, System.Globalization.CultureInfo.InvariantCulture) : 0;
            var b = a.ContainsKey("id") ? boards.FirstOrDefault(x => x.Slot == num("id")) : null;
            switch (what)
            {
                case "tab state": return TabList();
                case "tab new": Program.Current.NewBoard(null, null); break;
                case "tab pick": if (b != null) { tabScroll = a.TryGetValue("x", out var x) ? x : null; Select(b); } break;
                case "tab close": b?.RequestClose(); break;
                case "tab closeOthers": if (b != null) { keep = b; Select(b); CloseNext(); } break;
                case "tab detach": if (b != null && boards.Count > 1) Program.Current.MoveToNewWindow(this, b); break;
                case "tab move":
                    if (b == null) break;
                    boards.Remove(b);
                    boards.Insert(Math.Max(0, Math.Min(boards.Count, num("to"))), b);
                    Refill();
                    break;
                case "tab list": ShowList(PointToScreen(new Point(from.Left + num("left"), from.Top + num("top")))); break;
                case "window scale":
                    if (a.TryGetValue("scale", out var s) && s != null) { pageScale = Math.Max(0.5, Math.Min(8, Convert.ToDouble(s, System.Globalization.CultureInfo.InvariantCulture))); Arrange(); }
                    break;
                case "window drag":
                    // 消息过来时可能已经松手了，那就不能再开始拖
                    if (GetAsyncKeyState(SystemInformation.MouseButtonsSwapped ? 2 : 1) >= 0) break;
                    ReleaseCapture();
                    PostMessage(Handle, NcLeftDown, (IntPtr)2, Cursor2());
                    break;
                case "window move":
                    if (Maximized) break;
                    if (a.TryGetValue("start", out var go) && go is true) grabbed = Location;
                    Location = new Point(grabbed.X + num("x"), grabbed.Y + num("y"));
                    break;
                case "window dim": buttons.Dim = Math.Max(0, Math.Min(100, num("v"))); break;
                case "window zoom": Do(Caption.Max); break;
                case "window menu": PostMessage(Handle, 0x313, IntPtr.Zero, Cursor2()); break;   // 系统菜单
                default: throw new InvalidOperationException("没有这个命令：" + what);
            }
            return true;
        }
        Point grabbed;
        static IntPtr Cursor2() { var p = MousePosition; return (IntPtr)((p.Y << 16) | (p.X & 0xFFFF)); }

        bool WindowKey(Keys k)
        {
            switch (k)
            {
                case Keys.Control | Keys.Tab: Step(1); return true;
                case Keys.Control | Keys.Shift | Keys.Tab: Step(-1); return true;
                case Keys.Control | Keys.Shift | Keys.A: ShowList(null); return true;
                case Keys.Control | Keys.W: case Keys.Control | Keys.F4: current?.RequestClose(); return true;
                default: return false;
            }
        }

        /// 全部画板：按名字找
        void ShowList(Point? where)
        {
            var at = where ?? PointToScreen(new Point(ClientSize.Width, Caption.Px(Caption.Edge + Caption.Header + 34, PageScale)));
            var list = new BoardList(boards, current, dark);
            var area = Screen.FromControl(this).WorkingArea;
            list.Location = new Point(Math.Max(area.Left, Math.Min(at.X, area.Right - list.Width)), Math.Min(at.Y, area.Bottom - list.Height));
            list.Picked += Select;
            list.Show(this);
        }

        // MARK: 标题栏

        const int NcCalcSize = 0x83, NcHitTest = 0x84, NcLeftDown = 0xA1, SysCommand = 0x112;

        /// 去掉系统的标题栏，那一行是网页的顶栏。左、右、下的边框留着，拉大小、阴影、贴边都还是系统的；
        /// 上边没有边框了，留几像素自己当（Padding），网页盖不到
        protected override void WndProc(ref Message m)
        {
            switch (m.Msg)
            {
                case NcCalcSize when m.WParam != IntPtr.Zero && !IsIconic(Handle):
                    var top = Marshal.ReadInt32(m.LParam, 4);
                    base.WndProc(ref m);
                    // 最大化的窗口比屏幕大一圈（边框藏在外面），上边要让出来，不然顶栏被裁掉
                    Marshal.WriteInt32(m.LParam, 4, IsZoomed(Handle) ? top + FrameHeight() : top);
                    m.Result = IntPtr.Zero;
                    return;
                case NcHitTest:
                    base.WndProc(ref m);
                    if ((int)m.Result == 1 && EdgeAt(ScreenPoint(m.LParam)) is int edge && edge != 0) m.Result = (IntPtr)edge;
                    return;
            }
            base.WndProc(ref m);
        }

        public bool Maximized => IsHandleCreated ? IsZoomed(Handle) : WindowState == FormWindowState.Maximized;
        internal int EdgeAt(Point screen) { var p = PointToClient(screen); return Caption.EdgeAt(p.X, p.Y, ClientSize.Width, PageScale, Maximized); }
        /// 按了右上角的按钮
        internal void Do(int code) => PostMessage(Handle, SysCommand, (IntPtr)(code == Caption.Min ? 0xF020 : code == Caption.Close ? 0xF060 : Maximized ? 0xF120 : 0xF030), IntPtr.Zero);

        /// 三个按钮和网页顶栏一样高，贴着右上角
        void Arrange()
        {
            if (buttons == null) return;
            var edge = Maximized ? 0 : Caption.Px(Caption.Edge, PageScale);
            if (Padding.Top != edge) Padding = new Padding(0, edge, 0, 0);
            var w = 3 * Caption.Px(Caption.Button, PageScale);
            buttons.Bounds = new Rectangle(ClientSize.Width - w, 0, w, edge + Caption.Px(Caption.Header, PageScale));
        }
        protected override void OnLayout(LayoutEventArgs e) { Arrange(); base.OnLayout(e); }
        protected override void OnDpiChanged(DpiChangedEventArgs e) { pageScale = null; base.OnDpiChanged(e); Arrange(); }

        internal static Point ScreenPoint(IntPtr l) { var v = l.ToInt64(); return new Point((short)(v & 0xFFFF), (short)((v >> 16) & 0xFFFF)); }

        int FrameHeight()
        {
            try { return GetSystemMetricsForDpi(33, (uint)DeviceDpi) + GetSystemMetricsForDpi(92, (uint)DeviceDpi); }
            catch (EntryPointNotFoundException) { return SystemInformation.FrameBorderSize.Height; }   // Windows 10 1607 以前
        }

        internal static void TrackLeave(IntPtr window)
        {
            var t = new TrackMouse { size = Marshal.SizeOf(typeof(TrackMouse)), flags = 0x12, window = window };   // 离开、非客户区
            TrackMouseEvent(ref t);
        }

        protected override void OnDeactivate(EventArgs e) { base.OnDeactivate(e); buttons.Active = false; }
        protected override void OnSizeChanged(EventArgs e) { base.OnSizeChanged(e); buttons?.Invalidate(); }

        [StructLayout(LayoutKind.Sequential)] struct TrackMouse { public int size, flags; public IntPtr window; public int hover; }
        [DllImport("user32.dll")] static extern bool TrackMouseEvent(ref TrackMouse t);
        [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr window);
        [DllImport("user32.dll")] static extern bool ReleaseCapture();
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int index, uint dpi);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, int message, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

        // MARK: 关闭

        void BoardClosed()
        {
            var b = boards.FirstOrDefault(x => x.IsClosed);
            if (b == null) return;
            if (boards.Count == 1) SaveBounds();
            Remove(b);
            b.Dispose();
            if (closingAll && boards.Count > 0) CloseNext();
        }

        void StopClosing() { closingAll = false; keep = null; }

        /// 从当前这张开始，一张一张问要不要保存。“关闭其他画板”时 keep 是留下的那张
        Board keep;
        void CloseNext()
        {
            var next = keep == null ? current : boards.LastOrDefault(b => b != keep);
            closingAll = next != null;
            if (next == null) { keep = null; return; }
            next.RequestClose();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            // 关机、注销时不拦：自动备份还在，下次打开会恢复
            if (boards.Count > 0 && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                keep = null;
                CloseNext();
            }
            else if (boards.Count > 0) SaveBounds();
            base.OnFormClosing(e);
        }

        // MARK: 外观和位置

        public static Color Back(bool dark) => dark ? Color.FromArgb(0x1C, 0x1C, 0x1E) : Color.FromArgb(0xF0, 0xF0, 0xEF);

        /// 顶栏的颜色，和 style.css 的 --panel 一样
        public static Color Panel(bool dark) => dark ? Color.FromArgb(0x24, 0x24, 0x26) : Color.FromArgb(0xF7, 0xF7, 0xF6);

        void FollowTheme()
        {
            if (current == null || dark == current.Dark) return;
            dark = current.Dark;
            ApplyTheme();
        }

        /// 标题栏默认总是白的，要告诉系统用深色
        void ApplyTheme()
        {
            BackColor = Panel(dark);
            buttons.Dark = dark;
            if (!IsHandleCreated) return;
            int on = dark ? 1 : 0;
            // 20 是 Windows 10 20H1 以后的编号，更早的版本用 19
            if (DwmSetWindowAttribute(Handle, 20, ref on, sizeof(int)) != 0) DwmSetWindowAttribute(Handle, 19, ref on, sizeof(int));
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyTheme();
            int round = 2;   // Windows 11 的圆角：自己画标题栏的窗口要说一声才有
            DwmSetWindowAttribute(Handle, 33, ref round, sizeof(int));
            SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x37);   // 让系统重新问一遍边框多大
        }

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
            buttons.Active = true;
            current?.FocusCanvas();
        }

        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        void SaveBounds()
        {
            if (WindowState == FormWindowState.Minimized) return;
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
    }

    /// 右上角的最小化、最大化、关闭，盖在网页顶栏右边留出的地方。
    /// 告诉系统自己是哪个按钮，Windows 11 停在最大化上的布局菜单才会出来
    sealed class CaptionButtons : Control
    {
        const int NcHitTest = 0x84, NcMouseMove = 0xA0, NcLeftDown = 0xA1, NcLeftUp = 0xA2, NcLeftDouble = 0xA3, NcMouseLeave = 0x2A2;
        readonly MainWindow window;
        bool dark, active = true;
        int hot, held;
        public bool Dark { set { dark = value; Invalidate(); } }
        public bool Active { set { if (active != value) { active = value; if (!value) hot = 0; Invalidate(); } } }

        /// 网页里盖了一层黑（新手引导）时跟着暗，百分数
        public int Dim { set { if (dim != value) { dim = value; Invalidate(); } } }
        int dim;

        public CaptionButtons(MainWindow window)
        {
            this.window = window;
            SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            SetStyle(ControlStyles.Selectable, false);
            AccessibleName = "窗口按钮";
        }

        protected override void WndProc(ref Message m)
        {
            var code = (int)(m.WParam.ToInt64() & 0xFFFF);
            switch (m.Msg)
            {
                case NcHitTest:
                    var p = MainWindow.ScreenPoint(m.LParam);
                    // 最上面一条让给窗口：拉大小
                    m.Result = (IntPtr)(window.EdgeAt(p) != 0 ? -1 : Caption.ButtonAt(PointToClient(p).X, Width));
                    return;
                case NcMouseMove:
                    if ((MouseButtons & MouseButtons.Left) == 0) held = 0;
                    if (hot != code) { hot = code; Invalidate(); }
                    MainWindow.TrackLeave(Handle);
                    return;
                case NcMouseLeave: hot = 0; Invalidate(); return;
                // 自己管：交给系统的话，它会画上老式的按钮
                case NcLeftDown: case NcLeftDouble: held = hot = code; Invalidate(); return;
                case NcLeftUp:
                    // 在同一个按钮上按下、松开才算
                    var ok = held == code && Caption.IsButton(code);
                    held = 0; Invalidate();
                    if (ok) window.Do(code);
                    return;
            }
            base.WndProc(ref m);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            Color ink = dark ? Color.FromArgb(0xE8, 0xE8, 0xEA) : Color.FromArgb(0x1D, 0x1D, 0x1F), faint = dark ? Color.FromArgb(0x8A, 0x8A, 0x8E) : Color.FromArgb(0x99, 0x99, 0x99),
                  over = dark ? Color.FromArgb(0x3C, 0x3C, 0x40) : Color.FromArgb(0xE6, 0xE6, 0xE4);
            g.Clear(MainWindow.Panel(dark));
            var scale = Width / (3 * Caption.Button);
            int px(double v) => Caption.Px(v, scale);
            var codes = new[] { Caption.Min, Caption.Max, Caption.Close };
            for (var i = 0; i < 3; i++)
            {
                var r = Rectangle.FromLTRB(Width * i / 3, 0, Width * (i + 1) / 3, Height);
                var on = hot == codes[i];
                if (on) using (var b = new SolidBrush(i == 2 ? held == Caption.Close ? Color.FromArgb(0xB2, 0x2A, 0x1C) : Color.FromArgb(0xC4, 0x2B, 0x1C) : held == codes[i] ? Color.FromArgb(60, ink) : over)) g.FillRectangle(b, r);
                g.SmoothingMode = i == 2 ? SmoothingMode.AntiAlias : SmoothingMode.None;
                using (var pen = new Pen(on ? i == 2 ? Color.White : ink : active ? ink : faint, Math.Max(1, px(1))))
                {
                    int k = px(10), x = r.Left + (r.Width - k) / 2, y = (Height - k) / 2;
                    if (i == 0) g.DrawLine(pen, x, y + k / 2, x + k, y + k / 2);
                    else if (i == 1 && !window.Maximized) g.DrawRectangle(pen, x, y, k, k);
                    else if (i == 1)
                    {
                        var d = px(2);
                        g.DrawRectangle(pen, x, y + d, k - d, k - d);
                        g.DrawLines(pen, new[] { new Point(x + d, y + d), new Point(x + d, y), new Point(x + k, y), new Point(x + k, y + k - d), new Point(x + k - d, y + k - d) });
                    }
                    else { g.DrawLine(pen, x, y, x + k, y + k); g.DrawLine(pen, x + k, y, x, y + k); }
                }
            }
            g.SmoothingMode = SmoothingMode.None;
            if (dim > 0) using (var b = new SolidBrush(Color.FromArgb(dim * 255 / 100, 0x10, 0x13, 0x1A))) g.FillRectangle(b, ClientRectangle);
        }
    }

    /// 全部画板：上面打字找，上下键选，回车或单击切过去；点别处、Esc 收起
    sealed class BoardList : Form
    {
        readonly TextBox find = new TextBox { BorderStyle = BorderStyle.FixedSingle };
        readonly ListBox list = new ListBox { BorderStyle = BorderStyle.None, DrawMode = DrawMode.OwnerDrawFixed, IntegralHeight = false };
        readonly List<Board> boards;
        readonly Board current;
        readonly Color ink, faint, front, on;
        public event Action<Board> Picked;

        public BoardList(IEnumerable<Board> all, Board now, bool dark)
        {
            boards = all.ToList(); current = now;
            ink = dark ? Color.FromArgb(0xEC, 0xEC, 0xEE) : Color.FromArgb(0x1D, 0x1D, 0x1F); faint = dark ? Color.FromArgb(0x9A, 0x9A, 0xA0) : Color.FromArgb(0x6A, 0x6A, 0x6F);
            front = dark ? Color.FromArgb(0x2A, 0x2A, 0x2D) : Color.White; on = dark ? Color.FromArgb(0x1F, 0x3A, 0x66) : Color.FromArgb(0xDB, 0xE7, 0xFD);
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; KeyPreview = true;
            Font = new Font("Microsoft YaHei UI", 9f);
            BackColor = dark ? Color.FromArgb(0x4A, 0x4A, 0x4E) : Color.FromArgb(0xC8, 0xC8, 0xC6);   // 露出来一圈当边框
            int px(double v) => (int)Math.Round(v * DeviceDpi / 96.0);
            Size = new Size(px(300), px(52 + 30 * Math.Min(12, Math.Max(3, boards.Count))));
            var inside = new Panel { BackColor = front, Bounds = new Rectangle(1, 1, Width - 2, Height - 2) };
            find.Bounds = new Rectangle(px(8), px(8), inside.Width - px(16), px(26)); find.BackColor = front; find.ForeColor = ink; find.AccessibleName = "找画板";
            list.Bounds = new Rectangle(px(4), px(44), inside.Width - px(8), inside.Height - px(48)); list.BackColor = front; list.ItemHeight = px(30); list.AccessibleName = "全部画板";
            inside.Controls.Add(find); inside.Controls.Add(list); Controls.Add(inside);
            find.TextChanged += (o, e) => Fill();
            list.MouseClick += (o, e) => { var i = list.IndexFromPoint(e.Location); if (i >= 0) { list.SelectedIndex = i; Pick(); } };
            list.DrawItem += Draw;
            Deactivate += (o, e) => Close();
            Shown += (o, e) => { SendMessage(find.Handle, 0x1501, (IntPtr)1, "找画板"); find.Focus(); };
            Fill();
        }

        void Fill()
        {
            var words = find.Text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            var found = boards.Where(b => words.All(w => (b.Title + " " + b.FilePath).IndexOf(w, StringComparison.CurrentCultureIgnoreCase) >= 0)).ToArray();
            list.BeginUpdate();
            list.Items.Clear();
            list.Items.AddRange(found);
            if (found.Length > 0) list.SelectedIndex = Math.Max(0, words.Length == 0 ? Array.IndexOf(found, current) : 0);
            list.EndUpdate();
        }

        void Draw(object sender, DrawItemEventArgs e)
        {
            if (e.Index < 0) return;
            var b = (Board)list.Items[e.Index];
            using (var back = new SolidBrush((e.State & DrawItemState.Selected) != 0 ? on : front)) e.Graphics.FillRectangle(back, e.Bounds);
            var r = Rectangle.FromLTRB(e.Bounds.Left + e.Bounds.Height / 3, e.Bounds.Top, e.Bounds.Right - e.Bounds.Height / 3, e.Bounds.Bottom);
            const TextFormatFlags flags = TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix;
            var folder = b.FilePath == "" ? "还没存" : Path.GetFileName(Path.GetDirectoryName(b.FilePath) ?? "");
            var w = Math.Min(r.Width / 3, TextRenderer.MeasureText(folder, Font).Width);
            TextRenderer.DrawText(e.Graphics, folder, Font, new Rectangle(r.Right - w, r.Top, w, r.Height), faint, flags | TextFormatFlags.Right);
            TextRenderer.DrawText(e.Graphics, (b.Changed ? "● " : "") + b.Title, Font, new Rectangle(r.Left, r.Top, r.Width - w - 6, r.Height), ink, flags | TextFormatFlags.Left);
        }

        void Pick()
        {
            var b = list.SelectedItem as Board;
            Close();
            if (b != null) Picked?.Invoke(b);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            switch (e.KeyCode)
            {
                case Keys.Escape: Close(); break;
                case Keys.Enter: Pick(); break;
                case Keys.Down: if (list.SelectedIndex < list.Items.Count - 1) list.SelectedIndex++; break;
                case Keys.Up: if (list.SelectedIndex > 0) list.SelectedIndex--; break;
                default: return;
            }
            e.Handled = e.SuppressKeyPress = true;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr window, int message, IntPtr w, string l);
    }
}
