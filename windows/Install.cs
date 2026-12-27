using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Windows.Forms;
using Microsoft.Win32;

namespace GeoSketch
{
    /// 安装、更新、卸载。装在用户自己的文件夹里，不要管理员权限。
    /// 安装程序（setup/Setup.cs）只管界面：把新版解压到临时文件夹，再运行里面的 GeoSketch.exe --install 目标文件夹
    static class Install
    {
        const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\GeoSketch";
        /// 装了哪些文件：更新时清掉不要的，卸载时只删这些
        public const string List = "installed.txt";
        const string OldMark = ".old-";

        static string StartMenu => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "GeoSketch.lnk");
        static string Desktop => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "GeoSketch.lnk");
        static bool Same(string a, string b) => string.Equals(Path.GetFullPath(a).TrimEnd('\\'), Path.GetFullPath(b).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);

        /// --install 目标 [--desktop] [--files] [--quiet] --report 文件：结果写进 report，空的是成功
        public static void Run(string[] args)
        {
            string after(string name) { var i = Array.IndexOf(args, name); return i >= 0 && i + 1 < args.Length ? args[i + 1] : null; }
            var said = "";
            try { Do(after("--install"), args.Contains("--desktop"), args.Contains("--files"), args.Contains("--quiet")); }
            catch (Exception e) { said = e is OperationCanceledException ? "取消了" : e.Message; StartProblem.Log("安装没有完成", e); }
            var report = after("--report");
            if (report != null) File.WriteAllText(report, said, new UTF8Encoding(false));
            Environment.ExitCode = said == "" ? 0 : 1;
        }

        static void Do(string target, bool desktop, bool files, bool quiet)
        {
            target = Path.GetFullPath(target).TrimEnd('\\');
            var from = Program.Home.TrimEnd('\\');
            if (Same(from, target)) throw new IOException("不能装到自己所在的文件夹");
            if (!Program.CloseAll(quiet)) throw new OperationCanceledException();
            Directory.CreateDirectory(target);
            var list = Path.Combine(target, List);
            var before = File.Exists(list) ? File.ReadAllLines(list, Encoding.UTF8) : new string[0];
            var now = Directory.GetFiles(from, "*", SearchOption.AllDirectories).Select(f => f.Substring(from.Length + 1)).ToArray();
            // 先记下来：装到一半断了，也知道哪些是自己的
            File.WriteAllLines(list, before.Union(now), new UTF8Encoding(true));
            foreach (var f in now) Place(Path.Combine(from, f), Path.Combine(target, f));
            foreach (var f in before.Except(now, StringComparer.OrdinalIgnoreCase)) if (Inside(target, f) is string p) Remove(p);
            File.WriteAllLines(list, now, new UTF8Encoding(true));
            CleanOld(target);

            var exe = Path.Combine(target, "GeoSketch.exe");
            Shortcut(StartMenu, exe, target);
            if (desktop) Shortcut(Desktop, exe, target);
            if (files) FileType.Register(exe);
            using (var k = Registry.CurrentUser.CreateSubKey(Key))
            {
                k.SetValue("DisplayName", "GeoSketch 几何画板");
                k.SetValue("DisplayVersion", Application.ProductVersion);
                k.SetValue("Publisher", "Allen-Lofy");
                k.SetValue("DisplayIcon", exe);
                k.SetValue("InstallLocation", target);
                k.SetValue("URLInfoAbout", "https://github.com/Allen-Lofy/GeoSketch");
                k.SetValue("UninstallString", "\"" + exe + "\" --uninstall");
                k.SetValue("QuietUninstallString", "\"" + exe + "\" --uninstall --quiet");
                k.SetValue("EstimatedSize", (int)(now.Sum(f => new FileInfo(Path.Combine(target, f)).Length) / 1024), RegistryValueKind.DWord);
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            }
        }

        public static void Uninstall(bool quiet)
        {
            var home = Program.Home.TrimEnd('\\');
            var list = Path.Combine(home, List);
            if (!File.Exists(list))
            {
                if (!quiet) MessageBox.Show("这一份是解压就能用的，不用卸载：直接删掉这个文件夹就行。\n" + home, "GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            const string kept = "设置、模板和自动备份会留着，在：\n%LOCALAPPDATA%\\GeoSketch";
            if (!quiet && MessageBox.Show("要卸载 GeoSketch 吗？\n\n" + kept, "卸载 GeoSketch", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            if (!Program.CloseAll(quiet)) return;
            var exe = Path.Combine(home, "GeoSketch.exe");
            foreach (var link in new[] { StartMenu, Desktop }) try { if (File.Exists(link) && Same(TargetOf(link), exe)) File.Delete(link); } catch { }
            FileType.Unregister(exe);
            using (var k = Registry.CurrentUser.OpenSubKey(Key)) if (k?.GetValue("InstallLocation") is string at && Same(at, home)) Registry.CurrentUser.DeleteSubKeyTree(Key, false);
            var left = 0;
            foreach (var f in File.ReadAllLines(list, Encoding.UTF8).Concat(new[] { "MCP检查结果.txt" })) if (Inside(home, f) is string p && !Remove(p)) left++;
            CleanOld(home);
            Remove(list);
            // 只删空文件夹；用户自己放进来的文件不动
            foreach (var d in Directory.GetDirectories(home, "*", SearchOption.AllDirectories).OrderByDescending(d => d.Length).Concat(new[] { home }))
                try { if (!Directory.EnumerateFileSystemEntries(d).Any()) Directory.Delete(d); } catch { }
            if (!quiet) MessageBox.Show("GeoSketch 已经卸载。" + (left > 0 ? "\n有 " + left + " 个文件正在用，没有删掉，可以重启后自己删：\n" + home : "") + "\n\n" + kept + "\n不要了可以自己删。", "卸载 GeoSketch", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        // MARK: 文件

        /// 清单里的一行 → 完整路径；跑到文件夹外面的不认
        static string Inside(string folder, string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return null;
            var p = Path.GetFullPath(Path.Combine(folder, name));
            return p.StartsWith(folder + "\\", StringComparison.OrdinalIgnoreCase) ? p : null;
        }

        /// 换上新文件。旧的正在用（AI 软件里开着的 MCP）删不掉，但能改名：先挪开，下次更新时清掉
        static void Place(string from, string to)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(to));
            var temp = to + ".new";
            File.Copy(from, temp, true);
            File.SetAttributes(temp, FileAttributes.Normal);
            if (File.Exists(to))
                try { File.SetAttributes(to, FileAttributes.Normal); File.Delete(to); }
                catch (Exception e) when (e is IOException || e is UnauthorizedAccessException) { File.Move(to, to + OldMark + Guid.NewGuid().ToString("N").Substring(0, 6)); }
            File.Move(temp, to);
        }

        /// 删掉；正在用的（包括正在运行的自己）挪到临时文件夹
        static bool Remove(string file)
        {
            if (!File.Exists(file)) return true;
            try { File.SetAttributes(file, FileAttributes.Normal); File.Delete(file); return true; } catch { }
            try { File.Move(file, Path.Combine(Path.GetTempPath(), Path.GetFileName(file) + OldMark + Guid.NewGuid().ToString("N").Substring(0, 6))); return true; } catch { return false; }
        }

        static void CleanOld(string folder)
        {
            foreach (var f in Directory.GetFiles(folder, "*" + OldMark + "*", SearchOption.AllDirectories)) try { File.Delete(f); } catch { }
        }

        // MARK: 快捷方式

        static void Shortcut(string link, string exe, string folder)
        {
            var l = (IShellLink)new ShellLink();
            l.SetPath(exe); l.SetWorkingDirectory(folder); l.SetIconLocation(exe, 0); l.SetDescription("GeoSketch 几何画板");
            Directory.CreateDirectory(Path.GetDirectoryName(link));
            ((IPersistFile)l).Save(link, true);
        }
        static string TargetOf(string link)
        {
            var l = (IShellLink)new ShellLink();
            ((IPersistFile)l).Load(link, 0);
            var s = new StringBuilder(1024);
            l.GetPath(s, s.Capacity, IntPtr.Zero, 0);
            return s.ToString();
        }
        [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class ShellLink { }
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
        interface IShellLink
        {
            void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder file, int max, IntPtr data, uint flags);
            void GetIDList(out IntPtr list); void SetIDList(IntPtr list);
            void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder s, int max); void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string s);
            void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder s, int max); void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string s);
            void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder s, int max); void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string s);
            void GetHotkey(out short key); void SetHotkey(short key);
            void GetShowCmd(out int cmd); void SetShowCmd(int cmd);
            void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder s, int max, out int index); void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string s, int index);
            void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string s, uint reserved);
            void Resolve(IntPtr window, uint flags); void SetPath([MarshalAs(UnmanagedType.LPWStr)] string s);
        }
    }
}
