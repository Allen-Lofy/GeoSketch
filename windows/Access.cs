using System;
using System.Runtime.InteropServices;
using System.Security.Principal;

namespace GeoSketch
{
    /// 现在有什么权限
    static class Access
    {
        public static bool IsAdmin
        {
            get { using (var me = WindowsIdentity.GetCurrent()) return new WindowsPrincipal(me).IsInRole(WindowsBuiltInRole.Administrator); }
        }

        /// 被别的程序（AI 客户端的沙箱、安全软件）限制了权限：WebView2 在里面起不来
        public static bool IsLimited
        {
            get
            {
                try { using (var me = WindowsIdentity.GetCurrent()) return IsTokenRestricted(me.Token) || Integrity(me.Token) < 0x2000; }
                catch { return false; }
            }
        }

        /// 完整性级别：0x1000 低，0x2000 普通，0x3000 管理员；查不到按普通算
        static int Integrity(IntPtr token)
        {
            GetTokenInformation(token, 25, IntPtr.Zero, 0, out var size);
            if (size <= 0) return 0x2000;
            var p = Marshal.AllocHGlobal(size);
            try
            {
                if (!GetTokenInformation(token, 25, p, size, out _)) return 0x2000;
                var sid = new SecurityIdentifier(Marshal.ReadIntPtr(p)).Value;     // S-1-16-8192
                return int.TryParse(sid.Substring(sid.LastIndexOf('-') + 1), out var v) ? v : 0x2000;
            }
            finally { Marshal.FreeHGlobal(p); }
        }

        /// 一行环境说明，写进记录和 MCP 检查
        public static string Environs() => "系统 " + Environment.OSVersion.Version + (Environment.Is64BitOperatingSystem ? "，64 位" : "，32 位")
            + "；管理员运行：" + (IsAdmin ? "是" : "否") + "；权限受限：" + (IsLimited ? "是" : "否");

        [DllImport("advapi32.dll")] static extern bool IsTokenRestricted(IntPtr token);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr data, int size, out int needed);
    }
}
