using System;
using System.Runtime.InteropServices;
using System.Text;

namespace GeoSketch
{
    /// MCP 的 open_sketch：由服务自己打开画板窗口。让 AI 自己跑命令去开，会在它的沙箱里失败（explorer.exe 报 0xc0000142）
    static class OpenBoard
    {
        /// path 为空时只打开程序。成功返回 null，否则返回原因
        public static string Open(string path)
        {
            // 权限受限时开出来的窗口也用不了（WebView2 起不来），不如说清楚
            if (Access.IsLimited)
                return "这个 AI 软件限制了权限，从这里打不开 GeoSketch 的窗口。不要再用命令去试，请让用户自己双击打开：" + (string.IsNullOrEmpty(path) ? McpFiles.App : path);
            var info = new StartupInfo { cb = Marshal.SizeOf(typeof(StartupInfo)) };
            var line = "\"" + McpFiles.App + "\"" + (string.IsNullOrEmpty(path) ? "" : " \"" + path + "\"");
            // 不把标准输入输出传给窗口：不然 AI 软件关掉连接后，管道还被窗口占着。
            // 先试着和这边的任务组脱开，AI 软件退出时窗口不会跟着关；不允许就算了
            const uint breakaway = 0x01000000;
            if (!CreateProcessW(McpFiles.App, new StringBuilder(line), IntPtr.Zero, IntPtr.Zero, false, breakaway, IntPtr.Zero, Program.Home, ref info, out var made)
                && !CreateProcessW(McpFiles.App, new StringBuilder(line), IntPtr.Zero, IntPtr.Zero, false, 0, IntPtr.Zero, Program.Home, ref info, out made))
                return "没有打开：" + new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()).Message + "。请让用户自己双击打开：" + (string.IsNullOrEmpty(path) ? McpFiles.App : path);
            try
            {
                // 已经开着的话，新的这个把文件交过去就退出（0）；一启动就出错的退出码不是 0
                if (WaitForSingleObject(made.process, 1500) == 0 && GetExitCodeProcess(made.process, out var code) && code != 0)
                    return "GeoSketch 一启动就退出了（0x" + code.ToString("X8") + "）。请让用户自己双击打开：" + (string.IsNullOrEmpty(path) ? McpFiles.App : path);
                return null;
            }
            finally { CloseHandle(made.process); CloseHandle(made.thread); }
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct StartupInfo
        {
            public int cb; public string reserved, desktop, title; public int x, y, w, h, cols, rows, fill, flags;
            public short show, reserved2; public IntPtr reserved3, input, output, error;
        }
        [StructLayout(LayoutKind.Sequential)] struct ProcessInformation { public IntPtr process, thread; public int processId, threadId; }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool CreateProcessW(string app, StringBuilder line, IntPtr a, IntPtr b, bool inherit, uint flags, IntPtr env, string dir, ref StartupInfo info, out ProcessInformation made);
        [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
        [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    }
}
