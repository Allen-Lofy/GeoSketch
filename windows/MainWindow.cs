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
    /// 一个窗口：上面一条标签栏（只有一张画板时也显示，方便点 + 新建），下面是当前的画板
    sealed class MainWindow : Form
    {
        static string BoundsFile => Path.Combine(Program.Data, "window.txt");

        readonly List<Board> boards = new List<Board>();
        readonly TabStrip strip;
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
            strip = new TabStrip { Dock = DockStyle.Top, Visible = false };
            strip.Picked += Select;
            strip.CloseClicked += b => b.RequestClose();
            strip.NewClicked += () => Program.Current.NewBoard(null, null);
            strip.Moved += (from, to) => { var b = boards[from]; boards.RemoveAt(from); boards.Insert(to, b); Refill(); };
            strip.MenuWanted += ShowTabMenu;
            Controls.Add(strip);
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
            // 新画板排在当前这张的右边
            boards.Insert(current == null ? boards.Count : boards.IndexOf(current) + 1, b);
            Controls.Add(b);
            b.BringToFront();   // 排在标签栏后面停靠，占标签栏下面剩下的地方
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
            strip.Fill(boards, current);
            strip.Visible = boards.Count > 0;
        }

        bool WindowKey(Keys k)
        {
            switch (k)
            {
                case Keys.Control | Keys.Tab: Step(1); return true;
                case Keys.Control | Keys.Shift | Keys.Tab: Step(-1); return true;
                case Keys.Control | Keys.W: case Keys.Control | Keys.F4: current?.RequestClose(); return true;
                default: return false;
            }
        }

        void ShowTabMenu(Board b, Point at)
        {
            var m = new ContextMenuStrip { ShowImageMargin = false };
            m.Items.Add("关闭", null, (o, e) => b.RequestClose());
            m.Items.Add("移到新窗口", null, (o, e) => Program.Current.MoveToNewWindow(this, b)).Enabled = boards.Count > 1;
            m.Closed += (o, e) => BeginInvoke((Action)m.Dispose);
            m.Show(strip, at);
        }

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

        void StopClosing() { closingAll = false; }

        /// 从当前这张开始，一张一张问要不要保存
        void CloseNext()
        {
            closingAll = true;
            current?.RequestClose();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            // 关机、注销时不拦：自动备份还在，下次打开会恢复
            if (boards.Count > 0 && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                CloseNext();
            }
            else if (boards.Count > 0) SaveBounds();
            base.OnFormClosing(e);
        }

        // MARK: 外观和位置

        public static Color Back(bool dark) => dark ? Color.FromArgb(0x1C, 0x1C, 0x1E) : Color.FromArgb(0xF0, 0xF0, 0xEF);

        void FollowTheme()
        {
            if (current == null || dark == current.Dark) return;
            dark = current.Dark;
            ApplyTheme();
        }

        /// 标题栏默认总是白的，要告诉系统用深色
        void ApplyTheme()
        {
            BackColor = Back(dark);
            strip.Dark = dark;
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

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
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

    /// 标签栏：单击切换，中键或 ✕ 关闭，拖动换位置，双击空白处或点 ＋ 新建
    sealed class TabStrip : Control
    {
        List<Board> boards = new List<Board>();
        Board current;
        int hover = -1, pressed = -1;
        bool overClose, dragging;
        Point down;
        readonly ToolTip tip = new ToolTip();
        bool dark;

        public event Action<Board> Picked, CloseClicked;
        public event Action NewClicked;
        public event Action<int, int> Moved;
        public event Action<Board, Point> MenuWanted;
        public bool Dark { set { dark = value; Invalidate(); } }

        public TabStrip()
        {
            SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            SetStyle(ControlStyles.Selectable, false);
            Font = new Font("Microsoft YaHei UI", 9f);
            Height = Px(34);
            AccessibleName = "画板标签";
        }

        int Px(double v) => (int)Math.Round(v * DeviceDpi / 96.0);
        protected override void OnDpiChangedAfterParent(EventArgs e) { base.OnDpiChangedAfterParent(e); Height = Px(34); Invalidate(); }

        public void Fill(List<Board> list, Board now)
        {
            boards = list;
            current = now;
            if (hover >= list.Count) hover = -1;
            Invalidate();
        }

        // ＋ 跟在最后一个标签后面
        int TabWidth => Math.Max(Px(56), Math.Min(Px(210), (Width - Px(48)) / Math.Max(1, boards.Count)));
        Rectangle TabRect(int i) => new Rectangle(Px(6) + i * TabWidth, Px(4), TabWidth - Px(3), Height - Px(4));
        Rectangle CloseRect(int i) { var r = TabRect(i); return new Rectangle(r.Right - Px(24), r.Top + (r.Height - Px(18)) / 2, Px(18), Px(18)); }
        Rectangle NewRect => new Rectangle(Px(8) + boards.Count * TabWidth, Px(6), Px(26), Px(24));
        /// 标签很窄时只有当前这张有 ✕，免得误点
        bool HasClose(int i) => TabWidth > Px(90) || boards[i] == current;
        int At(Point p) { for (var i = 0; i < boards.Count; i++) if (TabRect(i).Contains(p)) return i; return -1; }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Color bar = dark ? Color.FromArgb(0x16, 0x16, 0x18) : Color.FromArgb(0xD9, 0xD9, 0xD6), front = dark ? Color.FromArgb(0x2F, 0x2F, 0x33) : Color.FromArgb(0xF7, 0xF7, 0xF6),
                  ink = dark ? Color.FromArgb(0xEC, 0xEC, 0xEE) : Color.FromArgb(0x1D, 0x1D, 0x1F), faint = dark ? Color.FromArgb(0x9A, 0x9A, 0xA0) : Color.FromArgb(0x5C, 0x5C, 0x60),
                  over = dark ? Color.FromArgb(0x22, 0x22, 0x25) : Color.FromArgb(0xE4, 0xE4, 0xE1);
            g.Clear(bar);
            for (var i = 0; i < boards.Count; i++)
            {
                var on = boards[i] == current;
                var r = TabRect(i);
                if (on || i == hover)
                    using (var path = RoundTop(r, Px(7))) using (var b = new SolidBrush(on ? front : over)) g.FillPath(b, path);
                // 两张都没选中的标签之间一条细线
                else if (i + 1 < boards.Count && boards[i + 1] != current && i + 1 != hover)
                    using (var pen = new Pen(Color.FromArgb(70, faint))) g.DrawLine(pen, r.Right + Px(1), r.Top + Px(8), r.Right + Px(1), r.Bottom - Px(8));
                var close = HasClose(i) && (on || i == hover);
                var text = Rectangle.FromLTRB(r.Left + Px(11), r.Top, close ? CloseRect(i).Left - Px(3) : r.Right - Px(8), r.Bottom);
                TextRenderer.DrawText(g, (boards[i].Changed ? "● " : "") + boards[i].Title, Font, text, on ? ink : faint,
                                      TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
                if (!close) continue;
                var c = CloseRect(i);
                if (i == hover && overClose) using (var path = Round(c, Px(4))) using (var b = new SolidBrush(Color.FromArgb(40, ink))) g.FillPath(b, path);
                using (var pen = new Pen(faint, Px(1.3))) { var d = Px(5.5); g.DrawLine(pen, c.Left + d, c.Top + d, c.Right - d, c.Bottom - d); g.DrawLine(pen, c.Right - d, c.Top + d, c.Left + d, c.Bottom - d); }
            }
            var n = NewRect;
            if (NewRect.Contains(PointToClient(MousePosition))) using (var path = Round(n, Px(5))) using (var b = new SolidBrush(over)) g.FillPath(b, path);
            using (var pen = new Pen(faint, Px(1.4))) { int x = n.Left + n.Width / 2, y = n.Top + n.Height / 2, d = Px(5); g.DrawLine(pen, x - d, y, x + d, y); g.DrawLine(pen, x, y - d, x, y + d); }
        }

        static GraphicsPath Round(Rectangle r, int k)
        {
            var p = new GraphicsPath();
            p.AddArc(r.Left, r.Top, 2 * k, 2 * k, 180, 90); p.AddArc(r.Right - 2 * k, r.Top, 2 * k, 2 * k, 270, 90);
            p.AddArc(r.Right - 2 * k, r.Bottom - 2 * k, 2 * k, 2 * k, 0, 90); p.AddArc(r.Left, r.Bottom - 2 * k, 2 * k, 2 * k, 90, 90);
            p.CloseFigure();
            return p;
        }

        static GraphicsPath RoundTop(Rectangle r, int k)
        {
            var p = new GraphicsPath();
            p.AddArc(r.Left, r.Top, 2 * k, 2 * k, 180, 90); p.AddArc(r.Right - 2 * k, r.Top, 2 * k, 2 * k, 270, 90);
            p.AddLine(r.Right, r.Bottom, r.Left, r.Bottom);
            p.CloseFigure();
            return p;
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (pressed >= 0 && e.Button == MouseButtons.Left && (dragging || Math.Abs(e.X - down.X) > Px(6)))
            {
                dragging = true;
                var to = Math.Max(0, Math.Min(boards.Count - 1, (e.X - Px(6)) / TabWidth));
                if (to != pressed) { var from = pressed; pressed = hover = to; Moved?.Invoke(from, to); }
                return;
            }
            var i = At(e.Location);
            var c = i >= 0 && HasClose(i) && CloseRect(i).Contains(e.Location);
            if (i != hover) tip.SetToolTip(this, i >= 0 ? boards[i].Title : NewRect.Contains(e.Location) ? "新建画板（Ctrl+N）" : null);
            hover = i; overClose = c;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = -1; overClose = false; Invalidate(); }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            down = e.Location;
            pressed = -1;
            var i = At(e.Location);
            if (i < 0 || e.Button != MouseButtons.Left || HasClose(i) && CloseRect(i).Contains(e.Location)) return;
            pressed = i;
            Picked?.Invoke(boards[i]);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            var was = dragging;
            dragging = false; pressed = -1;
            if (was) return;
            var i = At(e.Location);
            if (i != At(down)) return;
            if (i < 0) { if (e.Button == MouseButtons.Left && NewRect.Contains(e.Location) && NewRect.Contains(down)) NewClicked?.Invoke(); return; }
            if (e.Button == MouseButtons.Right) MenuWanted?.Invoke(boards[i], e.Location);
            else if (e.Button == MouseButtons.Middle || e.Button == MouseButtons.Left && HasClose(i) && CloseRect(i).Contains(e.Location) && CloseRect(i).Contains(down)) CloseClicked?.Invoke(boards[i]);
        }

        protected override void OnMouseDoubleClick(MouseEventArgs e)
        {
            base.OnMouseDoubleClick(e);
            if (e.Button == MouseButtons.Left && At(e.Location) < 0 && !NewRect.Contains(e.Location)) NewClicked?.Invoke();
        }
    }
}
