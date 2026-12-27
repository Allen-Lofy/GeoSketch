using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

namespace GeoSketch
{
    /// 界面打不开时，查一下是在什么环境里运行的，说清楚怎么办。
    /// 系统只会说“灾难性故障”（0x8000FFFF）：WebView2 的子进程没起来，多半是权限不对，或者 WebView2 坏了
    static class StartProblem
    {
        public static string LogFile => Path.Combine(Program.Data, "start.log");

        /// 一行环境说明，写进记录和 MCP 检查
        public static string Environs()
        {
            string runtime;
            try { runtime = CoreWebView2Environment.GetAvailableBrowserVersionString(); } catch (Exception e) { runtime = "没有找到（" + e.Message + "）"; }
            return Access.Environs() + "；WebView2 " + runtime;
        }

        public static void Log(string what, Exception e)
        {
            try
            {
                Directory.CreateDirectory(Program.Data);
                if (File.Exists(LogFile) && new FileInfo(LogFile).Length > 200_000) File.Delete(LogFile);
                // 发给别人看的，不带上用户文件夹的名字
                var text = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " GeoSketch " + Application.ProductVersion + "\r\n" + Environs() + "\r\n" + what + "\r\n0x" + e.HResult.ToString("X8") + " " + e + "\r\n\r\n";
                File.AppendAllText(LogFile, text.Replace(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "%USERPROFILE%"), new UTF8Encoding(true));
            }
            catch { }
        }

        /// 换了备用的数据文件夹时的说明
        public static string Spare(Exception e, string folder)
        {
            const string same = "这次用了备用的数据文件夹：设置和模板都在，只是暂时看不到以前的自动备份和 AI 助手的密钥（没有删）。\n\n";
            if (e.HResult == unchecked((int)0x800700AA))
                return "GeoSketch 的数据文件夹正被别的程序占着，多半是 AI 软件里还开着旧版的 GeoSketch（MCP）。\n\n" + same + "关掉那个 AI 软件，在它的 MCP 设置里换成这一版的配置，再打开 GeoSketch 就正常了。";
            if (e is UnauthorizedAccessException || e is IOException)
                return "GeoSketch 的数据文件夹写不进去，多半是权限被改过。\n\n" + same + "关掉 GeoSketch，把 %LOCALAPPDATA%\\GeoSketch\\" + folder + " 改个名字，以后就不会再提示。";
            return "GeoSketch 平常用的数据文件夹打不开（0x" + e.HResult.ToString("X8") + "）。\n\n" + same + "重启电脑后再打开试试。每次都这样的话，把 %LOCALAPPDATA%\\GeoSketch\\start.log 发给开发者。";
        }

        /// 给用户看的说明
        public static string Explain(Exception e)
        {
            if (e is UnauthorizedAccessException || e is IOException)
                return "GeoSketch 的数据文件夹写不进去，多半是权限被改过：\n%LOCALAPPDATA%\\GeoSketch\n\n把这个文件夹改个名字，再打开 GeoSketch，它会自己建一个新的。设置和自动备份在原来的文件夹里，不会丢。\n\n还是不行的话，把里面的 start.log 发给开发者。";
            var s = new StringBuilder("画板的界面没有打开：微软的 WebView2 组件启动失败（0x" + e.HResult.ToString("X8") + "）。\n\n");
            if (Access.IsLimited)
                s.Append("GeoSketch 现在的权限受限制，多半是 AI 助手或别的软件替你打开的。请自己在文件夹里双击 GeoSketch.exe 打开。\n\n还是不行的话：\n");
            else if (Access.IsAdmin)
                s.Append("GeoSketch 现在是以管理员身份运行的，它不需要。请直接双击打开；如果每次都这样，右键 GeoSketch.exe → 属性 → 兼容性，取消“以管理员身份运行此程序”。\n\n还是不行的话：\n");
            else s.Append("请依次试试：\n");
            s.Append("1. 重启电脑，再打开一次。\n");
            s.Append("2. 打开 Windows 的 设置 → 应用 → 已安装的应用，找到 Microsoft Edge WebView2 Runtime，点“修改”，再点“修复”。\n");
            s.Append("3. 把这个文件发给开发者：\n%LOCALAPPDATA%\\GeoSketch\\start.log");
            return s.ToString();
        }
    }
}
