using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;

namespace GeoSketch
{
    /// 原生的内核 geosketch-kernel.dll：由网页版的 geo.wasm 翻译成 Windows 机器码（kernel/build.sh），不需要浏览器。
    /// 网页版由 web/site/host.js 提供的东西（量文字、排公式、画图、读写文件），这里各写一份。
    /// 只能在同一个线程里用
    sealed class Kernel
    {
        const string Dll = "geosketch-kernel.dll";
        delegate ulong Host(int module, int import, IntPtr args);
        [DllImport(Dll)] static extern int kernel_open(Host host);
        [DllImport(Dll)] static extern void kernel_stop(int on);
        [DllImport(Dll)] static extern IntPtr geo_reset();
        [DllImport(Dll)] static extern IntPtr geo_import(int i);
        [DllImport(Dll)] static extern uint geo_pages();
        [DllImport(Dll)] static extern int geo_initialize(ulong[] a);
        [DllImport(Dll)] static extern int geo_alloc(ulong[] a);
        [DllImport(Dll)] static extern int geo_boot(ulong[] a);
        [DllImport(Dll)] static extern int geo_call(ulong[] a);
        [DllImport(Dll)] static extern int geo_outPtr(ulong[] a);
        [DllImport(Dll)] static extern IntPtr js_reset();
        [DllImport(Dll)] static extern IntPtr js_import(int i);
        [DllImport(Dll)] static extern uint js_pages();
        [DllImport(Dll)] static extern int js_alloc(ulong[] a);
        [DllImport(Dll)] static extern int js_run(ulong[] a);
        [DllImport(Dll)] static extern int js_size(ulong[] a);

        /// 内核停下来了：要重新载入
        public sealed class Stopped : Exception { public Stopped(string why) : base(why) { } }
        delegate int Entry(ulong[] a);
        /// 外面提供的函数出的错：不能穿过内核往外抛，先记下
        static Exception inside;

        static uint Enter(Entry f, params ulong[] a)
        {
            var box = new ulong[Math.Max(1, a.Length)];
            a.CopyTo(box, 0);
            var code = f(box);
            if (code == 0) return (uint)box[0];
            var e = inside; inside = null; kernel_stop(0);
            throw new Stopped(code == 6 ? "嵌套得太深" : code == 9 && e != null ? e.Message : "内核停下来了（" + code + "）");
        }

        // MARK: 两个模块的内存

        /// 内核、公式引擎各有一块自己的内存，里面的地址从 0 开始
        sealed class Memory
        {
            public IntPtr Base; readonly Func<uint> pages; public readonly List<Func<Args, ulong>> Imports = new List<Func<Args, ulong>>();
            public Memory(Func<uint> pages) { this.pages = pages; }
            public IntPtr At(uint p, long n)
            {
                if (n < 0 || p + n > (long)pages() << 16) throw new IOException("内核给的位置不对");
                return new IntPtr(Base.ToInt64() + p);
            }
            public byte[] Bytes(uint p, int n) { var b = new byte[n]; Marshal.Copy(At(p, n), b, 0, n); return b; }
            public string Text(uint p, int n) => Encoding.UTF8.GetString(Bytes(p, n));
            public void Put(uint p, byte[] b) => Marshal.Copy(b, 0, At(p, b.Length), b.Length);
            public void Put(uint p, params double[] v) => Marshal.Copy(v, 0, At(p, v.Length * 8L), v.Length);
            public void Put32(uint p, uint v) => Marshal.WriteInt32(At(p, 4), (int)v);
            public void Put64(uint p, long v) => Marshal.WriteInt64(At(p, 8), v);
        }
        /// 传进来的参数
        struct Args
        {
            public IntPtr P;
            public uint U(int i) => (uint)Marshal.ReadInt64(P, i * 8);
            public int I(int i) => (int)U(i);
            public double D(int i) => BitConverter.Int64BitsToDouble(Marshal.ReadInt64(P, i * 8));
        }

        readonly Memory geo = new Memory(geo_pages), js = new Memory(js_pages);
        readonly Host host;
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 1000 };
        readonly Formulas formulas;
        Painter painter;
        byte[] last = new byte[0];

        /// 设置改了：哪一项、新内容（null 是删掉）
        public Action<string, string> Store = (k, v) => { };
        public Action<string> Log = s => { };

        public Kernel()
        {
            host = Answer;
            formulas = new Formulas(RunScript);
            if (kernel_open(host) == 0) throw new IOException("内核没有启动");
            Bind(geo, geo_import); Bind(js, js_import);
        }

        /// 从头载入（第一次，或者停下来以后）。prefs：设置、模板这些
        public void Load(IDictionary<string, object> prefs)
        {
            inside = null; kernel_stop(0);
            if ((geo.Base = geo_reset()) == IntPtr.Zero) throw new IOException("内存不够");
            formulas.Clear();
            painter?.Dispose(); movie?.Dispose(); movie = null;
            painter = new Painter(formulas);
            Enter(geo_initialize);
            var b = Encoding.UTF8.GetBytes(json.Serialize(prefs));
            geo.Put(Enter(geo_alloc, (ulong)b.Length), b);
            Enter(geo_boot, (ulong)b.Length, 0);
        }

        /// 和网页版的 call(m, args) 一样
        public object Call(string method, Dictionary<string, object> args)
        {
            var b = Encoding.UTF8.GetBytes(json.Serialize(new Dictionary<string, object>(args) { ["m"] = method }));
            geo.Put(Enter(geo_alloc, (ulong)b.Length), b);
            var n = (int)Enter(geo_call, (ulong)b.Length);
            return json.DeserializeObject(geo.Text(Enter(geo_outPtr), n));
        }

        // MARK: 公式引擎

        string RunScript(string script)
        {
            if (js.Base == IntPtr.Zero && (js.Base = js_reset()) == IntPtr.Zero) throw new IOException("内存不够");
            try
            {
                var b = Encoding.UTF8.GetBytes(script);
                var p = Enter(js_alloc, (ulong)b.Length + 1);
                js.Put(p, b);
                var r = Enter(js_run, p, (ulong)b.Length);
                return js.Text(r, (int)Enter(js_size));
            }
            catch (Stopped) { js.Base = IntPtr.Zero; throw; }      // 下次从头开始
        }

        // MARK: 提供给它们的函数

        ulong Answer(int module, int import, IntPtr args)
        {
            try { return (module == 0 ? geo : js).Imports[import](new Args { P = args }); }
            catch (Exception e) { inside = e; kernel_stop(1); return 0; }
        }

        static void Bind(Memory m, Func<int, IntPtr> name, Dictionary<string, Func<Args, ulong>> known)
        {
            for (var i = 0; name(i) is var p && p != IntPtr.Zero; i++)
                m.Imports.Add(known.TryGetValue(Marshal.PtrToStringAnsi(p), out var f) ? f : a => 52);      // 52：没有这个功能（WASI 的 ENOSYS）
        }

        void Bind(Memory m, Func<int, IntPtr> name)
        {
            const string wasi = "wasi_snapshot_preview1.";
            ulong none(Args a) { m.Put32(a.U(0), 0); m.Put32(a.U(1), 0); return 0; }
            Bind(m, name, new Dictionary<string, Func<Args, ulong>>
            {
                [wasi + "clock_time_get"] = a => { m.Put64(a.U(2), a.U(0) == 0 ? (DateTime.UtcNow - new DateTime(1970, 1, 1)).Ticks * 100 : (long)(clock.Elapsed.TotalMilliseconds * 1e6)); return 0; },
                [wasi + "clock_res_get"] = a => { m.Put64(a.U(1), 1000); return 0; },
                [wasi + "random_get"] = a => { var b = new byte[a.I(1)]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b); m.Put(a.U(0), b); return 0; },
                [wasi + "args_sizes_get"] = none, [wasi + "environ_sizes_get"] = none,
                [wasi + "args_get"] = a => 0, [wasi + "environ_get"] = a => 0,
                [wasi + "fd_prestat_get"] = a => 8, [wasi + "fd_fdstat_get"] = a => 8,
                [wasi + "fd_write"] = a =>
                {
                    var text = new MemoryStream();
                    for (uint i = 0; i < a.U(2); i++)
                    {
                        var v = m.Bytes(a.U(1) + 8 * i, 8);
                        var part = m.Bytes(BitConverter.ToUInt32(v, 0), BitConverter.ToInt32(v, 4));
                        text.Write(part, 0, part.Length);
                    }
                    var s = Encoding.UTF8.GetString(text.ToArray());
                    if (s.Trim() != "") Log(s.TrimEnd());
                    m.Put32(a.U(3), (uint)text.Length);
                    return 0;
                },
                [wasi + "proc_exit"] = a => throw new IOException("内核退出 " + a.I(0)),

                ["geo.measure"] = a => { m.Put(a.U(4), painter.Measure(m.Text(a.U(0), a.I(1)), a.D(2), a.I(3))); return 0; },
                ["geo.math"] = a =>
                {
                    var f = formulas.Get(m.Text(a.U(0), a.I(1)), a.I(2) != 0);
                    if (f.Error != null) { last = Encoding.UTF8.GetBytes(f.Error); m.Put(a.U(3) + 24, last.Length); return uint.MaxValue; }
                    m.Put(a.U(3), f.Width, f.Above, f.Below);
                    return (ulong)f.Id;
                },
                ["geo.mathParts"] = a => Keep(Encoding.UTF8.GetBytes(json.Serialize(formulas.Parts(a.I(0))))),
                ["geo.take"] = a => { m.Put(a.U(0), last); return 0; },
                ["geo.raster"] = a =>
                {
                    var ops = new double[a.I(1)];
                    Marshal.Copy(m.At(a.U(0), ops.Length * 8L), ops, 0, ops.Length);
                    try { return Keep(painter.Png(ops, json.Deserialize<string[]>(m.Text(a.U(2), a.I(3))), a.I(4), a.I(5), a.D(6))); }
                    catch (Exception e) { Log("没有画出来：" + e.Message); return Keep(new byte[0]); }
                },
                ["geo.pixels"] = a =>
                {
                    var ops = new double[a.I(1)];
                    Marshal.Copy(m.At(a.U(0), ops.Length * 8L), ops, 0, ops.Length);
                    return Keep(painter.Pixels(ops, json.Deserialize<string[]>(m.Text(a.U(2), a.I(3))), a.I(4), a.I(5), a.D(6), a.D(7)));
                },
                ["geo.bitmap"] = a => (ulong)painter.AddBitmap(m.Bytes(a.U(0), a.I(1) * a.I(2) * 4), a.I(1), a.I(2)),
                ["geo.forget"] = a => { painter.Forget(a.I(0)); return 0; },
                ["geo.outline"] = a => Keep(Encoding.UTF8.GetBytes(json.Serialize(painter.Outline(m.Text(a.U(0), a.I(1)), a.I(2))))),
                ["geo.decode"] = a =>
                {
                    try
                    {
                        var q = json.Deserialize<Dictionary<string, object>>(m.Text(a.U(0), a.I(1)));
                        using (var b = Pictures.Open((string)q["path"], Convert.ToInt32(q["page"]), Convert.ToInt32(q["long"])))
                        {
                            var px = Painter.Rgba(b);
                            var to = new byte[px.Length + 8];
                            BitConverter.GetBytes(b.Width).CopyTo(to, 0); BitConverter.GetBytes(b.Height).CopyTo(to, 4); px.CopyTo(to, 8);
                            return Keep(to);
                        }
                    }
                    catch (Exception e) { Log("图片打不开：" + e.Message + (Pictures.Trouble == null ? "" : "（" + Pictures.Trouble + "）")); return (ulong)-(long)Keep(Error(e)); }
                },
                ["geo.words"] = a =>
                {
                    try
                    {
                        using (var b = Painter.Picture(m.Bytes(a.U(0), a.I(1) * a.I(2) * 4), a.I(1), a.I(2)))
                            return Keep(Encoding.UTF8.GetBytes(json.Serialize(new Dictionary<string, object> { ["words"] = Pictures.Read(b).ConvertAll(w => new Dictionary<string, object> { ["t"] = w.Text, ["x"] = w.X, ["y"] = w.Y }) })));
                    }
                    catch (Exception e) { Log("没有认字：" + e.GetBaseException()); return Keep(Error(e.GetBaseException())); }
                },
                ["geo.movie"] = a =>
                {
                    try
                    {
                        switch (a.I(0))
                        {
                            case 0:
                                movie?.Dispose(); movie = null;
                                film = json.Deserialize<Dictionary<string, object>>(m.Text(a.U(3), a.I(4)));
                                movie = new Movie((string)film["path"], Film("w"), Film("h"), Film("fps"), Film("bitrate"));
                                break;
                            case 1:
                                var ops = new double[a.I(2)];
                                Marshal.Copy(m.At(a.U(1), ops.Length * 8L), ops, 0, ops.Length);
                                using (var b = painter.Frame(ops, json.Deserialize<string[]>(m.Text(a.U(3), a.I(4))), Film("w"), Film("h"), Convert.ToDouble(film["sx"]), Convert.ToDouble(film["sy"]))) movie.Add(b);
                                break;
                            case 2: movie.Finish(); movie.Dispose(); movie = null; break;
                            default: movie?.Dispose(); movie = null; break;
                        }
                        return 0;
                    }
                    catch (Exception e) { Log("视频没有写成：" + e); movie?.Dispose(); movie = null; return Keep(Encoding.UTF8.GetBytes(e is COMException ? "MP4 没有写成（" + e.Message.Trim() + "）。可以改存 GIF：output 用 .gif" : e.Message)); }
                },
                ["geo.image"] = a => (ulong)painter.AddImage(m.Bytes(a.U(0), a.I(1))),
                ["geo.file"] = a =>
                {
                    var q = json.Deserialize<Dictionary<string, object>>(m.Text(a.U(0), a.I(1)));
                    string s(string k) => q.TryGetValue(k, out var v) ? v as string : null;
                    return Keep(Encoding.UTF8.GetBytes(json.Serialize(McpFiles.Do(s("op"), s("path"), s("to"), s("data")))));
                },
                ["geo.store"] = a => { Store(m.Text(a.U(0), a.I(1)), a.I(3) < 0 ? null : m.Text(a.U(2), a.I(3))); return 0; },
                ["geo.log"] = a => { Log(m.Text(a.U(0), a.I(1))); return 0; },
                ["geo.download"] = a => 0,
            });
        }
        static readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
        Movie movie; Dictionary<string, object> film;
        int Film(string key) => Convert.ToInt32(film[key]);
        byte[] Error(Exception e) => Encoding.UTF8.GetBytes(json.Serialize(new Dictionary<string, object> { ["error"] = e.Message.Trim() }));
        ulong Keep(byte[] b) { last = b; return (ulong)b.Length; }
    }
}
