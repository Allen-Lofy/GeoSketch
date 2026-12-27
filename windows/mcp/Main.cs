using System;
using System.IO;

namespace GeoSketch
{
    /// geosketch-mcp.exe：AI 软件启动它。要做的都在 ../Mcp.cs
    static class Program
    {
        public static readonly string Home = AppDomain.CurrentDomain.BaseDirectory;
        public static readonly string Data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GeoSketch");

        static void Main(string[] args)
        {
            if (!Console.IsInputRedirected)
            {
                // 用户自己双击的：说明一下，不要空着一个黑窗口
                Console.WriteLine("这是给 AI 软件用的 MCP 服务，不用自己打开。\n\n到 GeoSketch 的 设置 → AI 助手 里点“拷贝配置”，贴进 AI 软件的 MCP 设置，它会自己启动这个程序。\n\n按回车关闭。");
                Console.ReadLine();
                return;
            }
            Mcp.Run();
        }
    }
}
