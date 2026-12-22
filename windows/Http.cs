using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace GeoSketch
{
    /// AI 助手联网：网页直接请求各家服务会被跨域限制挡住，由这里转发。流式的回答一行一行推给网页
    static class Http
    {
        static readonly HttpClient Client = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        static readonly ConcurrentDictionary<string, CancellationTokenSource> Running = new ConcurrentDictionary<string, CancellationTokenSource>();

        /// line：流式时每读到一行调用一次。返回状态码和（不是流式或出错时的）内容
        public static async Task<Dictionary<string, object>> Send(Dictionary<string, object> a, Action<string> line)
        {
            var url = a["url"] as string ?? "";
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Scheme != "https" && !(u.Scheme == "http" && u.IsLoopback))
                throw new InvalidOperationException("接口地址要用 https（本机的服务除外）");
            var id = a.TryGetValue("rid", out var r) ? r as string ?? "" : "";
            using (var cancel = new CancellationTokenSource(TimeSpan.FromSeconds(!a.ContainsKey("stream") ? 30 : u.IsLoopback ? 1800 : 300)))
            {
                Running[id] = cancel;
                try
                {
                    var req = new HttpRequestMessage(a.ContainsKey("body") ? HttpMethod.Post : HttpMethod.Get, u);
                    if (a.TryGetValue("body", out var body)) req.Content = new StringContent(body as string ?? "", Encoding.UTF8, "application/json");
                    if (a.TryGetValue("headers", out var h) && h is Dictionary<string, object> headers)
                        foreach (var kv in headers) req.Headers.TryAddWithoutValidation(kv.Key, kv.Value as string ?? "");
                    using (var res = await Client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cancel.Token))
                    {
                        var status = (int)res.StatusCode;
                        var stream = await res.Content.ReadAsStreamAsync();
                        if (status != 200 || !a.ContainsKey("stream"))
                        {
                            var text = await new StreamReader(stream, Encoding.UTF8).ReadToEndAsync();
                            return new Dictionary<string, object> { ["status"] = status, ["body"] = text.Length > 2_000_000 ? text.Substring(0, 2_000_000) : text };
                        }
                        using (var reader = new StreamReader(stream, Encoding.UTF8))
                        {
                            string s;
                            while ((s = await ReadLine(reader, cancel.Token)) != null) if (s.Length > 0) line(s);
                        }
                        return new Dictionary<string, object> { ["status"] = status };
                    }
                }
                catch (OperationCanceledException) { throw new OperationCanceledException(Running.ContainsKey(id) ? "服务商没有回应，稍后再试" : "已停止"); }
                catch (HttpRequestException x) { throw new InvalidOperationException("连不上 " + u.Host + "：" + (x.InnerException?.Message ?? x.Message)); }
                finally { Running.TryRemove(id, out _); }
            }
        }

        static async Task<string> ReadLine(StreamReader r, CancellationToken c)
        {
            // ReadLineAsync 不认取消：和取消一起等
            var t = r.ReadLineAsync();
            if (await Task.WhenAny(t, Task.Delay(Timeout.Infinite, c)) != t) throw new OperationCanceledException();
            return await t;
        }

        public static void Cancel(string id)
        {
            if (Running.TryRemove(id, out var c)) try { c.Cancel(); } catch (ObjectDisposedException) { }
        }
    }
}
