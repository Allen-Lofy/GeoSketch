using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace GeoSketch
{
    /// 更新：从 GitHub 下载安装程序，核对 sha256，用户点了“重新打开并更新”才运行。
    /// 查有没有新版、显示提示条在网页那边（web/site/app.js 的 checkUpdate）
    static class Updater
    {
        static string Folder => Path.Combine(Program.Data, "Updates");
        static readonly HttpClient Client = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        static CancellationTokenSource running;
        /// 下载好、核对过的安装程序和它的 sha256
        static string ready, digest;
        /// 测试（--dev）：从本机下载，见 tests/update.cjs
        public static readonly string Test = Environment.GetCommandLineArgs().Contains("--dev") ? Environment.GetEnvironmentVariable("GEOSKETCH_UPDATE") : null;

        /// 装过的那一份更新到原来的位置；解压就用的，装到电脑上
        public static bool Installed => File.Exists(Path.Combine(Program.Home, Install.List));

        static bool Trusted(Uri u) => u.Scheme == "https" && u.Host == "github.com" && u.AbsolutePath.StartsWith("/Allen-Lofy/GeoSketch/releases/download/", StringComparison.Ordinal)
            || Test != null && u.IsLoopback;

        /// 下载。断了的接着下。progress：已经有的字节
        public static async Task Download(string url, string sha256, string version, Action<long> progress)
        {
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || !Trusted(u)) throw new InvalidOperationException("下载地址不对");
            if (sha256.Length != 64 || !Version.TryParse(version, out _)) throw new InvalidOperationException("发布里没有校验值");
            if (running != null) throw new InvalidOperationException("正在下载");
            Directory.CreateDirectory(Folder);
            var file = Path.Combine(Folder, "GeoSketch-Setup-" + version + ".exe"); var part = file + ".part";
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            using (var cancel = running = new CancellationTokenSource())
                try
                {
                    if (!File.Exists(file) || await Task.Run(() => Hash(file)) != sha256)
                    {
                        var have = File.Exists(part) ? new FileInfo(part).Length : 0;
                        var ask = new HttpRequestMessage(HttpMethod.Get, u);
                        ask.Headers.UserAgent.ParseAdd("GeoSketch");        // 不带任何个人信息
                        if (have > 0) ask.Headers.Range = new RangeHeaderValue(have, null);
                        using (var got = await Client.SendAsync(ask, HttpCompletionOption.ResponseHeadersRead, cancel.Token))
                        {
                            if (got.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable) File.Delete(part);
                            if (!got.IsSuccessStatusCode) throw new IOException("服务器回答 " + (int)got.StatusCode);
                            if (got.StatusCode != HttpStatusCode.PartialContent) have = 0;
                            var all = have + (got.Content.Headers.ContentLength ?? 0);
                            using (var from = await got.Content.ReadAsStreamAsync())
                            using (var to = new FileStream(part, have > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write))
                            {
                                var b = new byte[1 << 16]; var told = Stopwatch.StartNew(); progress(have);
                                while (true)
                                {
                                    // 一分钟一个字节也没有，就算断了
                                    var read = from.ReadAsync(b, 0, b.Length);
                                    if (await Task.WhenAny(read, Task.Delay(60000, cancel.Token)) != read) { cancel.Token.ThrowIfCancellationRequested(); throw new IOException(Broken); }
                                    int n;
                                    try { n = await read; } catch (Exception e) when (e is IOException || e is HttpRequestException || e is ObjectDisposedException) { throw new IOException(Broken); }
                                    if (n == 0) break;
                                    to.Write(b, 0, n); have += n;
                                    if (told.ElapsedMilliseconds > 200) { told.Restart(); progress(have); }
                                }
                                if (have < all) throw new IOException(Broken);
                            }
                        }
                        if (await Task.Run(() => Hash(part)) != sha256) { File.Delete(part); throw new IOException("下载的文件和发布的不一样，没有保留。请再试一次"); }
                        if (File.Exists(file)) File.Delete(file);
                        File.Move(part, file);
                    }
                    ready = file; digest = sha256;
                }
                catch (OperationCanceledException) { throw new OperationCanceledException("取消了"); }
                catch (HttpRequestException e) { throw new IOException("连不上 GitHub：" + (e.InnerException?.Message ?? e.Message)); }
                finally { running = null; }
        }
        const string Broken = "网络断了，再试一次会接着下";
        public static void Cancel() => running?.Cancel();

        static string Hash(string file) { using (var s = File.OpenRead(file)) using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(s)).Replace("-", "").ToLowerInvariant(); }

        /// 画板都存好、关掉以后：打开安装程序，它自己装好、打开新版
        public static void Start()
        {
            if (ready == null || !File.Exists(ready) || Hash(ready) != digest) throw new IOException("下载的安装程序不见了，请重新下载。安全软件有提示的话，请选择允许");
            var home = Program.Home.TrimEnd('\\');
            Process.Start(new ProcessStartInfo(ready, "/update" + (Installed ? " \"/D=" + home + "\"" : "")) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() })?.Dispose();
        }

        /// 启动时：装过的安装程序不留着
        public static void Clean()
        {
            try
            {
                if (!Directory.Exists(Folder)) return;
                var mine = Version.Parse(System.Windows.Forms.Application.ProductVersion.Split('-', '+')[0]);
                foreach (var f in Directory.GetFiles(Folder, "GeoSketch-Setup-*"))
                    if (!Version.TryParse(Path.GetFileName(f).Substring(16).Replace(".part", "").Replace(".exe", ""), out var v) || v <= mine) File.Delete(f);
            }
            catch (Exception e) { StartProblem.Log("清理旧的安装程序", e); }
        }
    }
}
