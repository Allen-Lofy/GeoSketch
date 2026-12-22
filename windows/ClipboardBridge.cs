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
        /// svg：拷贝成 SVG 时才有，这时 png 为空：设计软件只要有图片就粘成图片。
        /// emf：拷贝成 EMF 时为 true，svg 是用来画 EMF 的；画出来了就只放 EMF（Word、WPS 见到 GVML、PNG 就粘成图片）
        /// 返回 false 表示要的是 EMF 但没画出来（这时按图片拷贝）
        public static bool Write(IntPtr owner, string objects, byte[] png, byte[] flat, string svg = "", bool emf = false)
        {
            // [改动] 用 0.3.4 里验证过的写法：SVG 一定放；能画出 EMF 就只给 EMF（不额外放纯文本，WPS 才不会粘成源码）
            var items = new List<KeyValuePair<uint, byte[]>> { new KeyValuePair<uint, byte[]>(Objects, Encoding.UTF8.GetBytes(objects + "\0")) };
            Metafile mf = null;
            if (!string.IsNullOrEmpty(svg))
            {
                items.Add(new KeyValuePair<uint, byte[]>(Svg, Encoding.UTF8.GetBytes(svg)));
                // [改动] 和 0.3.4 一致：不生成 EMF，改成写一份临时 .svg 用 CF_HDROP 交给系统
            }
            if (png.Length > 0)
            {
                items.Add(new KeyValuePair<uint, byte[]>(Gvml, Formats.Gvml(png)));
                items.Add(new KeyValuePair<uint, byte[]>(Png, png));
                items.Add(new KeyValuePair<uint, byte[]>(Dib, ToDib(flat, Formats.PixelsPerMeter(png))));
            }
            else if (!string.IsNullOrEmpty(svg))
            {
                // [改动] 和 0.3.4 一样：EMF 画不出来时写一份临时 .svg，用 CF_HDROP 交给系统（WPS/Word 会当图片导入）
                var wroteFile = false;
                try
                {
                    var path = Path.Combine(Path.GetTempPath(), "GeoSketch-" + DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + ".svg");
                    File.WriteAllText(path, svg, new UTF8Encoding(false));
                    items.Add(new KeyValuePair<uint, byte[]>(Hdrop, HdropData(path)));
                    wroteFile = true;
                }
                catch { }
                if (!wroteFile) items.Add(new KeyValuePair<uint, byte[]>(UnicodeText, Encoding.Unicode.GetBytes(svg + "\0")));
            }
            using (Session(owner))
            {
                if (!Native.EmptyClipboard()) { if (mf != null) { var h0 = mf.GetHenhmetafile(); if (h0 != IntPtr.Zero) Native.DeleteEnhMetaFile(h0); } throw new Win32Exception(); }
                foreach (var it in items) Put(it.Key, it.Value);
                if (mf != null)
                {
                    var h = mf.GetHenhmetafile();
                    if (h != IntPtr.Zero) Native.SetClipboardData(EnhMetafile, h);
                    GC.KeepAlive(mf);
                }
            }
            return !emf || mf != null;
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
        public static bool WriteSde(IntPtr owner, byte[] wsd, string objects, bool nativeAxes = false, string axesBox = null, string tickUnit = null, string originX = null, string originY = null)
        {
            if (wsd == null || wsd.Length == 0) return false;
            var sde = TikzWsd.SdeGraphics(wsd);
            if (sde == null) return false;
            // [改动 2026-12-21] 图里有坐标系：SDE 记录流末尾加一条 EE 原生「坐标轴和曲线」记录 → EE 粘出来是原生坐标系
            if (nativeAxes) sde = TikzWsd.AppendNativeAxes(sde, axesBox, tickUnit);
            else if (!string.IsNullOrEmpty(originX) && !string.IsNullOrEmpty(originY))
            {
                int ox, oy;
                if (int.TryParse(originX, out ox) && int.TryParse(originY, out oy)) sde = TikzWsd.AppendOriginMark(sde, ox, oy);
            }
            using (Session(owner))
            {
                if (!Native.EmptyClipboard()) throw new Win32Exception();
                if (!string.IsNullOrEmpty(objects)) Put(Objects, Encoding.UTF8.GetBytes(objects + "\0"));
                Put(Native.RegisterClipboardFormat("SDE Graphics"), sde);
                Put(Native.RegisterClipboardFormat("GeoSketch WSD"), wsd);
            }
            return true;
        }

        /// 有什么给什么；图片都是 base64
        static byte[] HdropData(string path)
        {
            var name = Encoding.Unicode.GetBytes(path + "\0");
            var b = new byte[20 + name.Length + 2];
            BitConverter.GetBytes(20).CopyTo(b, 0);
            BitConverter.GetBytes(true).CopyTo(b, 16);
            name.CopyTo(b, 20);
            return b;
        }

        public static async Task<Dictionary<string, object>> ReadAsync(IntPtr owner)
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
                // [改动 2026-12-21] «拷贝回来的 SDE 也能重新编辑»：SDE Graphics → GeoSketch 对象片段 JSON
                try { objText = SdeImport.ToObjects(sde); } catch { objText = null; }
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
    }

    /// 双击 .geosketch 文件用 GeoSketch 打开：只写当前用户的注册表，不需要管理员
    static class FileType
    {
        public static void Register()
        {
            const string classes = @"HKEY_CURRENT_USER\Software\Classes\";
            var exe = System.Windows.Forms.Application.ExecutablePath;
            void set(string key, string value) => Microsoft.Win32.Registry.SetValue(classes + key, "", value);
            set("GeoSketch.Sketch", "GeoSketch 画板");
            set(@"GeoSketch.Sketch\DefaultIcon", "\"" + exe + "\",0");
            set(@"GeoSketch.Sketch\shell\open\command", "\"" + exe + "\" \"%1\"");
            set(".geosketch", "GeoSketch.Sketch");
            Native.SHChangeNotify(0x08000000 /* SHCNE_ASSOCCHANGED */, 0, IntPtr.Zero, IntPtr.Zero);
        }
    }
}
