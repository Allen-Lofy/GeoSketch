using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace GeoSketch
{
    /// 系统剪贴板。用 Win32 而不是 WinForms 的 Clipboard：别的软件按顺序挑格式，WinForms 不保证顺序
    static class ClipboardBridge
    {
        static readonly uint Objects = Native.RegisterClipboardFormat("GeoSketch Objects");
        // Office 和 WPS 拷贝图片的私有格式：zip，里面是原图。我们也写一份，粘过去就是原图、大小也对
        static readonly uint Gvml = Native.RegisterClipboardFormat("Art::GVML ClipFormat");
        static readonly uint Png = Native.RegisterClipboardFormat("PNG");
        static readonly uint Rtf = Native.RegisterClipboardFormat("Rich Text Format");
        // Illustrator、Affinity、Inkscape、Figma 认的矢量格式
        static readonly uint Svg = Native.RegisterClipboardFormat("image/svg+xml");
        const uint Dib = 8, DibV5 = 17, UnicodeText = 13, Hdrop = 15, EnhMetafile = 14;

        /// png：带图形数据和分辨率，原样写。flat：像素里也藏了数据的同一张图，做成位图给只认位图的软件。
        /// svg：普通拷贝只放在 Office 包里；单独拷贝成 SVG 时 png 为空，才直接写 SVG 格式。
        /// emf：拷贝成 EMF 时为 true，svg 是用来画 EMF 的；画出来了就只放 EMF（Word、WPS 见到 GVML、PNG 就粘成图片）
        /// 返回 false 表示要的是 EMF 但没画出来（这时按图片拷贝）
        public static bool Write(IntPtr owner, string objects, byte[] png, byte[] flat, string svg = "", bool emf = false)
        {
            var hemf = IntPtr.Zero;
            if (emf && !string.IsNullOrEmpty(svg))
            {
                try { hemf = EmfRenderer.Create(svg); } catch { hemf = IntPtr.Zero; }   // 画不出来就只给图片
                // 有的环境（Wine）给的句柄是空的：放不进剪贴板，也按画不出来算
                if (hemf != IntPtr.Zero && EmfNative.GetEnhMetaFileBits(hemf, 0, null) == 0) hemf = IntPtr.Zero;
            }
            var items = new List<KeyValuePair<uint, byte[]>> { new KeyValuePair<uint, byte[]>(Objects, Encoding.UTF8.GetBytes(objects + "\0")) };
            if (png.Length == 0 && !string.IsNullOrEmpty(svg) && !emf) items.Add(new KeyValuePair<uint, byte[]>(Svg, Encoding.UTF8.GetBytes(svg)));
            // 有 EMF 时不再放 PNG、位图：WPS 不按顺序挑，见到 PNG 就粘成 PNG。只认位图的软件由系统从 EMF 转出
            if (png.Length > 0 && hemf == IntPtr.Zero)
            {
                items.Add(new KeyValuePair<uint, byte[]>(Gvml, Formats.Gvml(png, emf ? null : svg)));
                items.Add(new KeyValuePair<uint, byte[]>(Png, png));
                items.Add(new KeyValuePair<uint, byte[]>(Dib, ToDib(flat, Formats.PixelsPerMeter(png))));
            }
            // 没有图片时（拷贝成 SVG）SVG 源码也作为文字给一份：Affinity、Figma 只认这个
            else if (png.Length == 0 && !string.IsNullOrEmpty(svg)) items.Add(new KeyValuePair<uint, byte[]>(UnicodeText, Encoding.Unicode.GetBytes(svg + "\0")));
            using (Session(owner))
            {
                if (!Native.EmptyClipboard()) { if (hemf != IntPtr.Zero) Native.DeleteEnhMetaFile(hemf); throw new Win32Exception(); }
                Put(items[0].Key, items[0].Value);
                // 交给剪贴板后句柄归剪贴板
                if (hemf != IntPtr.Zero && Native.SetClipboardData(EnhMetafile, hemf) == IntPtr.Zero) Native.DeleteEnhMetaFile(hemf);
                foreach (var i in items.Skip(1)) Put(i.Key, i.Value);
            }
            return !emf || hemf != IntPtr.Zero;
        }

        /// [改动] 拷贝为 WSD：把 .wsd 写到临时文件，用 CF_HDROP 放剪贴板（在文件夹里能粘出文件；EduEditor 里会当文件对象粘贴）
        public static bool WriteWsd(IntPtr owner, byte[] wsd)
        {
            if (wsd == null || wsd.Length == 0) return false;
            var path = Path.Combine(Path.GetTempPath(), "GeoSketch-" + DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + ".wsd");
            File.WriteAllBytes(path, wsd);
            using (Session(owner))
            {
                if (!Native.EmptyClipboard()) throw new Win32Exception();
                // EduEditor 自己的图形剪贴板格式：放这个，EduEditor 里 Ctrl+V 直接粘出可编辑图形
                var sde = TikzWsd.SdeGraphics(wsd);
                if (sde != null) Put(Native.RegisterClipboardFormat("SDE Graphics"), sde);
                Put(Hdrop, HdropData(path));
                Put(Native.RegisterClipboardFormat("GeoSketch WSD"), wsd);
            }
            return true;
        }

        /// [改动] ⌘C 拷贝为 SDE Graphics（EduEditor 图形）：SDE Graphics 剪贴板格式 + GeoSketch Objects（GeoSketch 里还能粘回来）
        public static bool WriteSde(IntPtr owner, byte[] wsd, string objects)
        {
            if (wsd == null || wsd.Length == 0) return false;
            var sde = TikzWsd.SdeGraphics(wsd);
            if (sde == null) return false;
            using (Session(owner))
            {
                if (!Native.EmptyClipboard()) throw new Win32Exception();
                if (!string.IsNullOrEmpty(objects)) Put(Objects, Encoding.UTF8.GetBytes(objects + "\0"));
                Put(Native.RegisterClipboardFormat("SDE Graphics"), sde);
                Put(Native.RegisterClipboardFormat("GeoSketch WSD"), wsd);
            }
            return true;
        }

        static byte[] HdropData(string path)
        {
            var name = Encoding.Unicode.GetBytes(path + "\0");
            var b = new byte[20 + name.Length + 2];
            BitConverter.GetBytes(20).CopyTo(b, 0);
            BitConverter.GetBytes(true).CopyTo(b, 16);
            name.CopyTo(b, 20);
            return b;
        }

        /// 有什么给什么；图片都是 base64
        public static async Task<Dictionary<string, object>> ReadAsync(IntPtr owner, double unit = SdeImport.LegacyUnit)
        {
            byte[] objects, gvml, png, rtf, dib = null, sde = null;
            using (Session(owner))
            {
                objects = Get(Objects);
                gvml = Get(Gvml);
                rtf = Get(Rtf);
                png = Get(Png);
                if (png == null) dib = Get(DibV5) ?? Get(Dib);
                // [改动 2026-12-21] 从 EduEditor 拷贝回来的 SDE Graphics：没有 GeoSketch Objects 时把它还原成 GeoSketch 对象
                if (objects == null) sde = Get(Native.RegisterClipboardFormat("SDE Graphics"));
            }
            if (objects == null && gvml == null) gvml = await MacClipboard.ReadOfficeDrawingAsync();
            if (dib != null) png = FromDib(dib);
            var end = objects == null ? -1 : Array.IndexOf(objects, (byte)0);
            var objText = objects == null ? null : Encoding.UTF8.GetString(objects, 0, end < 0 ? objects.Length : end);
            if (objText == null && sde != null)
            {
                // [改动 2026-12-21] 拷贝回来的 SDE 也能重新编辑：SDE Graphics → GeoSketch 对象片段 JSON
                try { objText = SdeImport.ToObjects(sde, unit: unit); } catch { objText = null; }
            }
            return new Dictionary<string, object>
            {
                ["objects"] = objText,
                ["gvml"] = gvml == null ? null : Convert.ToBase64String(gvml),
                ["png"] = png == null ? null : Convert.ToBase64String(png),
                // 只有文字里夹着图时才用得到；太长的不传
                ["rtf"] = rtf == null || rtf.Length > 60_000_000 ? null : Encoding.ASCII.GetString(rtf),
            };
        }

        // MARK: 位图

        static byte[] ToDib(byte[] png, int ppm)
        {
            using (var b = new Bitmap(new MemoryStream(png)))
            {
                var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                var px = new byte[b.Width * b.Height * 4];
                for (var y = 0; y < b.Height; y++) Marshal.Copy(d.Scan0 + y * d.Stride, px, y * b.Width * 4, b.Width * 4);
                b.UnlockBits(d);
                return Formats.Dib(px, b.Width, b.Height, ppm);
            }
        }

        static byte[] FromDib(byte[] dib)
        {
            try
            {
                using (var b = new Bitmap(new MemoryStream(Formats.BmpFile(dib))))
                using (var o = new MemoryStream())
                {
                    b.Save(o, ImageFormat.Png);
                    return o.ToArray();
                }
            }
            catch { return null; }
        }

        // MARK: Win32

        sealed class Opened : IDisposable { public void Dispose() => Native.CloseClipboard(); }

        static IDisposable Session(IntPtr owner)
        {
            // 别的软件（剪贴板管理器、远程桌面）可能正占着，等一会儿
            for (var i = 0; i < 20; i++)
            {
                if (Native.OpenClipboard(owner)) return new Opened();
                Thread.Sleep(25);
            }
            throw new InvalidOperationException("剪贴板正被别的程序占用");
        }

        static void Put(uint format, byte[] data)
        {
            var h = Native.GlobalAlloc(0x0002 /* GMEM_MOVEABLE */, (UIntPtr)data.Length);
            if (h == IntPtr.Zero) throw new OutOfMemoryException();
            var p = Native.GlobalLock(h);
            Marshal.Copy(data, 0, p, data.Length);
            Native.GlobalUnlock(h);
            if (Native.SetClipboardData(format, h) == IntPtr.Zero) { Native.GlobalFree(h); throw new Win32Exception(); }
        }

        static byte[] Get(uint format)
        {
            if (!Native.IsClipboardFormatAvailable(format)) return null;
            var h = Native.GetClipboardData(format);
            if (h == IntPtr.Zero) return null;
            var n = (long)Native.GlobalSize(h).ToUInt64();
            if (n == 0 || n > 400_000_000) return null;
            var p = Native.GlobalLock(h);
            if (p == IntPtr.Zero) return null;
            try
            {
                var b = new byte[n];
                Marshal.Copy(p, b, 0, b.Length);
                return b;
            }
            finally { Native.GlobalUnlock(h); }
        }
    }

    static class Native
    {
        [DllImport("user32.dll", SetLastError = true)] public static extern bool OpenClipboard(IntPtr owner);
        [DllImport("user32.dll")] public static extern bool CloseClipboard();
        [DllImport("user32.dll", SetLastError = true)] public static extern bool EmptyClipboard();
        [DllImport("user32.dll")] public static extern bool IsClipboardFormatAvailable(uint format);
        [DllImport("user32.dll")] public static extern IntPtr GetClipboardData(uint format);
        [DllImport("user32.dll", SetLastError = true)] public static extern IntPtr SetClipboardData(uint format, IntPtr h);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "RegisterClipboardFormatW")] public static extern uint RegisterClipboardFormat(string name);
        [DllImport("gdi32.dll")] public static extern bool DeleteEnhMetaFile(IntPtr h);
        [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int process);
        [DllImport("kernel32.dll")] public static extern IntPtr GlobalAlloc(uint flags, UIntPtr size);
        [DllImport("kernel32.dll")] public static extern IntPtr GlobalFree(IntPtr h);
        [DllImport("kernel32.dll")] public static extern IntPtr GlobalLock(IntPtr h);
        [DllImport("kernel32.dll")] public static extern bool GlobalUnlock(IntPtr h);
        [DllImport("kernel32.dll")] public static extern UIntPtr GlobalSize(IntPtr h);
        [DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint flags, IntPtr a, IntPtr b);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int how);
        /// 从最小化恢复成原来的大小（可能是最大化）
        public static void Restore(IntPtr window) => ShowWindow(window, 9);
        delegate bool EachWindow(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(EachWindow each, IntPtr data);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int process);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr window);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, System.Text.StringBuilder name, int length);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);

        /// 有没有正开着的对话框（保存询问、选文件）
        public static bool HasDialog(int process)
        {
            var found = false;
            EnumWindows((window, _) =>
            {
                GetWindowThreadProcessId(window, out var owner);
                var name = new System.Text.StringBuilder(64);
                if (owner == process && IsWindowVisible(window) && GetClassName(window, name, 64) > 0 && name.ToString() == "#32770") found = true;
                return !found;
            }, IntPtr.Zero);
            return found;
        }

        /// 和点窗口的 ✕ 一样（SC_CLOSE）：没存的画板会先问。直接发 WM_CLOSE 会被当成关机，不问就关。
        /// 正弹着对话框的窗口（不能点的）不打扰
        public static void CloseWindows(int process)
        {
            EnumWindows((window, _) =>
            {
                GetWindowThreadProcessId(window, out var owner);
                if (owner == process && IsWindowVisible(window) && IsWindowEnabled(window)) PostMessage(window, 0x0112, (IntPtr)0xF060, IntPtr.Zero);
                return true;
            }, IntPtr.Zero);
        }
    }

    /// 双击 .geosketch 文件用 GeoSketch 打开：只写当前用户的注册表，不需要管理员
    static class FileType
    {
        public static void Register() => Register(System.Windows.Forms.Application.ExecutablePath);
        public static void Register(string exe)
        {
            const string classes = @"HKEY_CURRENT_USER\Software\Classes\";
            void set(string key, string value) => Microsoft.Win32.Registry.SetValue(classes + key, "", value);
            set("GeoSketch.Sketch", "GeoSketch 画板");
            set(@"GeoSketch.Sketch\DefaultIcon", "\"" + exe + "\",0");
            set(@"GeoSketch.Sketch\shell\open\command", "\"" + exe + "\" \"%1\"");
            set(".geosketch", "GeoSketch.Sketch");
            Native.SHChangeNotify(0x08000000 /* SHCNE_ASSOCCHANGED */, 0, IntPtr.Zero, IntPtr.Zero);
        }

        /// 卸载时：双击打开指着 exe 的才去掉
        public static void Unregister(string exe)
        {
            try
            {
                using (var classes = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Classes", true))
                {
                    if (classes == null) return;
                    string command;
                    using (var k = classes.OpenSubKey(@"GeoSketch.Sketch\shell\open\command")) command = k?.GetValue("") as string;
                    if (command == null || !command.StartsWith("\"" + exe + "\"", StringComparison.OrdinalIgnoreCase)) return;
                    classes.DeleteSubKeyTree("GeoSketch.Sketch", false);
                    using (var k = classes.OpenSubKey(".geosketch", true)) if (k?.GetValue("") as string == "GeoSketch.Sketch") k.DeleteValue("", false);
                }
                Native.SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
            }
            catch { }
        }

        /// 设过双击打开、但指着别处的旧版（或已经删掉的）：改成这个版本，不然双击文件打开的还是旧版
        public static void Refresh()
        {
            try
            {
                var command = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Classes\GeoSketch.Sketch\shell\open\command", "", null) as string;
                if (string.IsNullOrEmpty(command) || !command.StartsWith("\"")) return;
                var exe = command.Substring(1, Math.Max(0, command.IndexOf('"', 1) - 1));
                var mine = System.Windows.Forms.Application.ExecutablePath;
                if (string.Equals(exe, mine, StringComparison.OrdinalIgnoreCase)) return;
                if (System.IO.File.Exists(exe))
                {
                    Version parse(string file) { var v = System.Diagnostics.FileVersionInfo.GetVersionInfo(file); return new Version(v.FileMajorPart, v.FileMinorPart, v.FileBuildPart); }
                    if (parse(exe) >= parse(mine)) return;
                }
                Register();
            }
            catch { }
        }
    }
}
