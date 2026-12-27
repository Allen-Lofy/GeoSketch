using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;

namespace GeoSketch
{
    /// 识图要的：打开图片、PDF，认字。都用 Windows 自带的（GDI+、WIC、Windows.Data.Pdf、Windows.Media.Ocr），在本机上算，不联网
    static class Pictures
    {
        /// 打开文件，铺上白底，长边不超过 most 像素
        public static Bitmap Open(string path, int page, int most)
        {
            if (!File.Exists(path)) throw new IOException("没有这个文件：{name}");
            if (new FileInfo(path).Length > 200_000_000) throw new IOException("{name} 太大");
            var b = File.ReadAllBytes(path);
            if (b.Length > 4 && b[0] == '%' && b[1] == 'P' && b[2] == 'D' && b[3] == 'F') b = Pdf(b, page, most);
            using (var i = Decode(b))
            {
                Turn(i, Orientation(b));
                var k = Math.Min(1.0, (double)most / Math.Max(i.Width, i.Height));
                var to = new Bitmap(Math.Max(1, (int)Math.Round(i.Width * k)), Math.Max(1, (int)Math.Round(i.Height * k)), PixelFormat.Format32bppArgb);
                using (var g = Graphics.FromImage(to)) using (var a = new ImageAttributes())
                {
                    g.Clear(Color.White);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    a.SetWrapMode(WrapMode.TileFlipXY);
                    g.DrawImage(i, new Rectangle(0, 0, to.Width, to.Height), 0, 0, i.Width, i.Height, GraphicsUnit.Pixel, a);
                }
                return to;
            }
        }

        static Image Decode(byte[] b)
        {
            // 图片用到流关掉之前都要在：不关
            try { return Image.FromStream(new MemoryStream(b)); } catch (ArgumentException) { }
            // HEIC、WebP：GDI+ 不认，看系统的图片组件认不认（装了扩展才有）
            try { return Image.FromStream(new MemoryStream(ThroughWic(b))); } catch (Exception e) { Trouble = e.Message; }
            throw new IOException(b.Length > 12 && b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p'
                ? "{name} 是 HEIC 照片，这台电脑没有装 HEIF 扩展，打不开。请存成 JPEG 或 PNG 再试" : "{name} 不是图片，或者这台电脑打不开这种格式。请存成 PNG 或 JPEG 再试");
        }
        /// 最近一次打不开、认不了的原因，写进记录
        public static string Trouble;

        [MethodImpl(MethodImplOptions.NoInlining)]
        static byte[] ThroughWic(byte[] b)
        {
            var from = System.Windows.Media.Imaging.BitmapDecoder.Create(new MemoryStream(b), System.Windows.Media.Imaging.BitmapCreateOptions.IgnoreColorProfile, System.Windows.Media.Imaging.BitmapCacheOption.OnLoad);
            var to = new System.Windows.Media.Imaging.PngBitmapEncoder();
            to.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(from.Frames[0]));
            var s = new MemoryStream(); to.Save(s);
            return s.ToArray();
        }

        /// 手机照片按拍的方向放正
        static void Turn(Image i, int how)
        {
            var to = new[] { RotateFlipType.RotateNoneFlipNone, RotateFlipType.RotateNoneFlipNone, RotateFlipType.RotateNoneFlipX, RotateFlipType.Rotate180FlipNone, RotateFlipType.Rotate180FlipX,
                             RotateFlipType.Rotate90FlipX, RotateFlipType.Rotate90FlipNone, RotateFlipType.Rotate270FlipX, RotateFlipType.Rotate270FlipNone };
            if (how > 1 && how < to.Length) i.RotateFlip(to[how]);
        }
        /// JPEG 里记的拍摄方向（EXIF），1–8；没有是 1
        public static int Orientation(byte[] b)
        {
            if (b.Length < 4 || b[0] != 0xFF || b[1] != 0xD8) return 1;
            for (var i = 2; i + 4 < b.Length && b[i] == 0xFF && b[i + 1] != 0xDA;)
            {
                var n = b[i + 2] << 8 | b[i + 3];
                if (b[i + 1] == 0xE1 && n > 20 && i + 2 + n <= b.Length && b[i + 4] == 'E' && b[i + 5] == 'x')
                {
                    int t = i + 10, end = i + 2 + n; var little = b[t] == 'I';
                    int two(int p) => p + 2 > end ? 0 : little ? b[p] | b[p + 1] << 8 : b[p] << 8 | b[p + 1];
                    var d = t + (little ? two(t + 4) : two(t + 6));
                    for (var k = 0; k < two(d) && d + 14 + 12 * k <= end; k++) if (two(d + 2 + 12 * k) == 0x0112) return two(d + 10 + 12 * k);
                    return 1;
                }
                i += 2 + n;
            }
            return 1;
        }

        // MARK: Windows 10 以后自带的功能（WinRT）。编译时没有引用，运行时按名字找；找不到就说清楚

        static Type Rt(string name) => Type.GetType(name + ", Windows.Foundation, ContentType=WindowsRuntime", false) ?? throw new NotSupportedException("这个版本的 Windows 没有 " + name);
        static readonly Lazy<Assembly> Glue = new Lazy<Assembly>(() => Assembly.Load("System.Runtime.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089"));

        /// 等一个异步操作做完。result：结果的类型，没有结果是 null
        static object Wait(object doing, Type result)
        {
            var all = Glue.Value.GetType("System.WindowsRuntimeSystemExtensions", true).GetMethods().Where(m => m.Name == "AsTask" && m.GetParameters().Length == 1);
            var how = result == null ? all.First(m => !m.IsGenericMethod && m.GetParameters()[0].ParameterType.Name == "IAsyncAction")
                                     : all.First(m => m.IsGenericMethod && m.GetParameters()[0].ParameterType.Name == "IAsyncOperation`1").MakeGenericMethod(result);
            var task = (Task)how.Invoke(null, new[] { doing });
            if (!task.Wait(60000)) throw new TimeoutException("等了一分钟还没有做完");
            return result == null ? null : task.GetType().GetProperty("Result").GetValue(task);
        }
        static object RandomAccess(Stream s) => Glue.Value.GetType("System.IO.WindowsRuntimeStreamExtensions", true).GetMethods().First(m => m.Name == "AsRandomAccessStream" && m.GetParameters().Length == 1).Invoke(null, new object[] { s });
        static object Do(Type t, object on, string method, params object[] a)
        {
            var m = t.GetMethods().First(x => x.Name == method && x.GetParameters().Length == a.Length);
            try { return m.Invoke(on, a); } catch (TargetInvocationException e) { throw e.InnerException; }
        }
        static object Get(Type t, object on, string property) => t.GetProperty(property).GetValue(on);

        /// PDF 的一页 → PNG
        static byte[] Pdf(byte[] b, int page, int most)
        {
            try
            {
                Type document = Rt("Windows.Data.Pdf.PdfDocument"), sheet = Rt("Windows.Data.Pdf.PdfPage"), options = Rt("Windows.Data.Pdf.PdfPageRenderOptions");
                var d = Wait(Do(document, null, "LoadFromStreamAsync", RandomAccess(new MemoryStream(b))), document);
                var count = (uint)Get(document, d, "PageCount");
                if (page < 1 || page > count) throw new IOException("{name} 没有第 " + page + " 页，一共 " + count + " 页");
                var p = Do(document, d, "GetPage", (uint)(page - 1));
                using ((IDisposable)p)
                {
                    var size = Get(sheet, p, "Size");
                    double w = Convert.ToDouble(size.GetType().GetProperty("Width").GetValue(size)), h = Convert.ToDouble(size.GetType().GetProperty("Height").GetValue(size));
                    // 页面的单位是 1/96 英寸；和 Mac 版一样，最多放到每点 4 个像素
                    var k = Math.Min(3, most / Math.Max(1, Math.Max(w, h)));
                    var o = Activator.CreateInstance(options);
                    options.GetProperty("DestinationWidth").SetValue(o, (uint)Math.Max(1, Math.Round(w * k)));
                    options.GetProperty("DestinationHeight").SetValue(o, (uint)Math.Max(1, Math.Round(h * k)));
                    var to = new MemoryStream();
                    Wait(Do(sheet, p, "RenderToStreamAsync", RandomAccess(to), o), null);
                    return to.ToArray();
                }
            }
            catch (IOException) { throw; }
            catch (Exception e)
            {
                Trouble = e.GetBaseException().Message;
                throw new IOException("读不了 {name}（" + Trouble.Trim() + "）。可以先把那一页存成图片再试");
            }
        }

        public struct Word { public string Text; public double X, Y; }

        /// 认字。一行里隔得远的分开（图里不相干的字母会排在同一行）
        public static List<Word> Read(Bitmap b)
        {
            Type engine = Rt("Windows.Media.Ocr.OcrEngine"), result = Rt("Windows.Media.Ocr.OcrResult"), line = Rt("Windows.Media.Ocr.OcrLine"), word = Rt("Windows.Media.Ocr.OcrWord"),
                 decoder = Rt("Windows.Graphics.Imaging.BitmapDecoder"), picture = Rt("Windows.Graphics.Imaging.SoftwareBitmap");
            var e = Do(engine, null, "TryCreateFromUserProfileLanguages") ?? throw new NotSupportedException("这台电脑没有装文字识别的语言包（Windows 设置 → 时间和语言 → 语言，给中文装上“光学字符识别”）");
            // 小图放大一些，单个的字母才认得出来；四周留白，贴边的字也认得出来
            var k = Math.Max(1, Math.Min(4, 1600.0 / Math.Max(b.Width, b.Height)));
            const int pad = 24;
            using (var big = new Bitmap((int)(b.Width * k) + 2 * pad, (int)(b.Height * k) + 2 * pad, PixelFormat.Format24bppRgb))
            using (var file = new MemoryStream())
            {
                using (var g = Graphics.FromImage(big))
                {
                    g.Clear(Color.White);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(b, new RectangleF(pad, pad, (float)(b.Width * k), (float)(b.Height * k)));
                }
                big.Save(file, ImageFormat.Bmp);
                file.Position = 0;
                var d = Wait(Do(decoder, null, "CreateAsync", RandomAccess(file)), decoder);
                var soft = Wait(Do(decoder, d, "GetSoftwareBitmapAsync"), picture);
                using ((IDisposable)soft)
                {
                    var found = new List<Word>();
                    foreach (var l in (IEnumerable)Get(result, Wait(Do(engine, e, "RecognizeAsync", soft), result), "Lines"))
                    {
                        var part = new List<(string, RectangleF)>();
                        foreach (var w in (IEnumerable)Get(line, l, "Words"))
                        {
                            var r = Get(word, w, "BoundingRect");
                            float v(string n) => Convert.ToSingle(r.GetType().GetProperty(n).GetValue(r));
                            part.Add(((string)Get(word, w, "Text"), new RectangleF(v("X"), v("Y"), v("Width"), v("Height"))));
                        }
                        found.AddRange(Join(part).Select(w => new Word { Text = w.Text, X = (w.X - pad) / k, Y = (w.Y - pad) / k }));
                    }
                    return found;
                }
            }
        }

        /// 一行里的词连起来：隔得比字高还远就另起一段；汉字之间不加空格
        public static List<Word> Join(List<(string Text, RectangleF Box)> words)
        {
            var to = new List<Word>(); var text = ""; var box = RectangleF.Empty;
            void end() { if (text != "") to.Add(new Word { Text = text, X = box.X + box.Width / 2, Y = box.Y + box.Height / 2 }); text = ""; }
            bool wide(char c) => c >= 0x2E80;
            foreach (var (s, r) in words)
            {
                if (string.IsNullOrEmpty(s)) continue;
                if (text != "" && r.X - box.Right > Math.Max(box.Height, r.Height) * 1.1f) end();
                if (text == "") { text = s; box = r; continue; }
                text += (wide(text[text.Length - 1]) || wide(s[0]) ? "" : " ") + s;
                box = RectangleF.Union(box, r);
            }
            end();
            return to;
        }
    }
}
