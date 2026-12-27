using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

namespace GeoSketch
{
    /// 设置、模板、工作区：每项一个文件，画板窗口和 MCP 共用。
    /// 原来靠共用 WebView2 的数据文件夹，但两边权限不一样时（AI 软件的沙箱里开着 MCP，用户自己双击打开画板）
    /// 后开的会报“请求的资源在使用中”（0x800700AA）。现在各用各的文件夹，只共用这里的文件。
    /// AI 助手的设置里有密钥，不放进来（网页那边不会交过来）
    static class SharedStore
    {
        /// 测试时换到别处
        public static string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GeoSketch", "Settings");
        const string Extension = ".json";
        static string Mark => Path.Combine(Folder, "ready");

        /// 旧版存在网页里的设置搬过来了没有
        public static bool Ready => File.Exists(Mark);

        /// 哪一项变了（null 是删掉了）；谁改的（别的程序改的为 null）
        public static event Action<string, string, object> Changed;

        static readonly Dictionary<string, string> known = new Dictionary<string, string>();
        static readonly Dictionary<string, Tuple<DateTime, long>> seen = new Dictionary<string, Tuple<DateTime, long>>();

        static string FileOf(string key) => Path.Combine(Folder, Uri.EscapeDataString(key) + Extension);

        /// 全部内容，先看一遍有没有新的
        public static Dictionary<string, object> All()
        {
            Refresh();
            return known.ToDictionary(p => p.Key, p => (object)p.Value);
        }

        /// 第一次：把网页里原来存的放进来。已经有的不覆盖
        public static void Fill(IDictionary<string, object> all)
        {
            Directory.CreateDirectory(Folder);
            if (Ready) return;
            foreach (var p in all) if (p.Value is string v && !File.Exists(FileOf(p.Key))) Save(p.Key, v);
            File.WriteAllText(Mark, "");
            Refresh();
        }

        public static void Set(string key, string value, object source)
        {
            Directory.CreateDirectory(Folder);
            var file = FileOf(key);
            if (known.TryGetValue(key, out var old) && old == value && seen.TryGetValue(file, out var stamp) && stamp.Equals(Stamp(new FileInfo(file)))) return;
            if (value == null) { File.Delete(file); known.Remove(key); seen.Remove(file); }
            else { Save(key, value); known[key] = value; seen[file] = Stamp(new FileInfo(file)); }
            Changed?.Invoke(key, value, source);
        }

        /// 别的程序改过的读进来，逐项通知
        public static void Refresh()
        {
            FileInfo[] files;
            try { files = new DirectoryInfo(Folder).GetFiles("*" + Extension); } catch (IOException) { return; } catch (UnauthorizedAccessException) { return; }
            foreach (var f in files)
            {
                var stamp = Stamp(f);
                if (seen.TryGetValue(f.FullName, out var last) && last.Equals(stamp)) continue;
                string v;
                try
                {
                    using (var s = new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var r = new StreamReader(s, Encoding.UTF8)) v = r.ReadToEnd();
                }
                catch (IOException) { continue; }       // 正在换：下次再看
                catch (UnauthorizedAccessException) { continue; }
                seen[f.FullName] = stamp;
                var key = Uri.UnescapeDataString(Path.GetFileNameWithoutExtension(f.Name));
                if (known.TryGetValue(key, out var old) && old == v) continue;
                known[key] = v;
                Changed?.Invoke(key, v, null);
            }
            var here = new HashSet<string>(files.Select(f => f.FullName));
            foreach (var key in known.Keys.Where(k => !here.Contains(FileOf(k))).ToList())
            {
                known.Remove(key); seen.Remove(FileOf(key));
                Changed?.Invoke(key, null, null);
            }
        }

        /// 只有测试用：当成刚启动
        public static void Forget() { known.Clear(); seen.Clear(); }

        static Tuple<DateTime, long> Stamp(FileInfo f) => Tuple.Create(f.LastWriteTimeUtc, f.Exists ? f.Length : -1);

        /// 先写到旁边再换过去，另一边不会读到半个文件；对方正好在读时等一下
        static void Save(string key, string value)
        {
            var file = FileOf(key);
            var temp = file + "." + Guid.NewGuid().ToString("N").Substring(0, 6);
            File.WriteAllText(temp, value, new UTF8Encoding(false));
            for (var turn = 1; ; turn++)
            {
                try { if (File.Exists(file)) File.Replace(temp, file, null); else File.Move(temp, file); return; }
                catch (Exception e) when ((e is IOException || e is UnauthorizedAccessException) && turn < 6) { System.Threading.Thread.Sleep(20 * turn); }
                catch { try { File.Delete(temp); } catch { } throw; }
            }
        }
    }
}
