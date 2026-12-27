using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace GeoSketch
{
    /// MCP 工具读写文件。op 和网页内核里的 Files 一一对应（web/Sources/GeoMCP/WebHost.swift）
    static class McpFiles
    {
        /// 覆盖画板之前的备份放在这里（测试时换到别处）
        public static string Backups = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GeoSketch", "Backups");
        /// 程序自己的位置：告诉模型用它打开 .geosketch
        public static string App;
        /// 打开画板窗口：OpenBoard.Open
        public static Func<string, string> Open = _ => "这里打不开窗口";
        const long Limit = 200_000_000;

        public static Dictionary<string, object> Do(string op, string path, string to, string data)
        {
            var r = new Dictionary<string, object>();
            try
            {
                switch (op)
                {
                    case "absolute": r["path"] = Absolute(path); break;
                    case "exists": r["yes"] = File.Exists(path) || Directory.Exists(path); break;
                    case "isDirectory": r["yes"] = Directory.Exists(path); break;
                    case "read":
                        if (new FileInfo(path).Length > Limit) throw new IOException("文件太大：" + path);
                        r["data"] = Convert.ToBase64String(File.ReadAllBytes(path));
                        break;
                    case "write": Write(path, Convert.FromBase64String(data ?? "")); break;
                    case "makeDirectory": Directory.CreateDirectory(path); break;
                    case "copy": File.Copy(path, to); break;
                    case "remove":
                        // 工具只会清理旧备份，别处的文件一律不删
                        if (!string.Equals(Path.GetDirectoryName(Path.GetFullPath(path)), Path.GetFullPath(Backups), StringComparison.OrdinalIgnoreCase)) throw new IOException("只能清理备份文件夹里的文件");
                        File.Delete(path);
                        break;
                    case "list":
                        r["list"] = new DirectoryInfo(path).GetFiles("*." + to).OrderBy(f => f.LastWriteTimeUtc).ThenBy(f => f.Name, StringComparer.Ordinal).Select(f => f.FullName).ToArray();
                        break;
                    case "size": r["size"] = (double)new FileInfo(path).Length; break;
                    case "pictures":
                        r["list"] = Directory.GetFiles(path).Where(f => Images.Contains(Path.GetExtension(f).ToLowerInvariant())).OrderBy(f => Natural(Path.GetFileName(f)), StringComparer.CurrentCultureIgnoreCase).ToArray();
                        break;
                    case "app": r["path"] = App; break;
                    case "open": if (Open(path) is string why) r["error"] = why; break;
                    case "backups": r["path"] = Backups; break;
                    case "timestamp": r["path"] = DateTime.Now.ToString("yyyyMMdd-HHmmss", System.Globalization.CultureInfo.InvariantCulture); break;
                    default: throw new NotSupportedException("不认识的操作 " + op);
                }
            }
            catch (Exception e) { r.Clear(); r["error"] = e.Message; }
            return r;
        }

        static readonly string[] Images = { ".png", ".jpg", ".jpeg", ".heic", ".gif", ".tif", ".tiff", ".bmp", ".webp" };
        /// 图 2 排在图 10 前面：数字补成一样长
        static string Natural(string s) => System.Text.RegularExpressions.Regex.Replace(s, "[0-9]+", n => n.Value.PadLeft(12, '0'));

        /// 绝对路径；可以用 ~、%USERPROFILE%、正斜杠。相对路径（和 C:foo、\foo 这样不完整的）返回 null
        public static string Absolute(string raw)
        {
            var p = Environment.ExpandEnvironmentVariables((raw ?? "").Trim().Trim('"'));
            if (p == "~" || p.StartsWith("~/") || p.StartsWith("~\\"))
                p = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + p.Substring(1);
            var drive = p.Length > 2 && char.IsLetter(p[0]) && p[1] == ':' && (p[2] == '\\' || p[2] == '/');
            var share = p.StartsWith("\\\\") || p.StartsWith("//");
            if (!drive && !share && !(Path.DirectorySeparatorChar == '/' && p.StartsWith("/"))) return null;
            return Path.GetFullPath(p);
        }

        /// 先写到旁边的临时文件再换过去，写到一半断电也不会弄坏原来的文件
        static void Write(string path, byte[] data)
        {
            var temp = path + ".tmp" + Guid.NewGuid().ToString("N").Substring(0, 6);
            try
            {
                File.WriteAllBytes(temp, data);
                if (File.Exists(path)) File.Replace(temp, path, null); else File.Move(temp, path);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
