using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;

namespace GeoSketch
{
    /// Wine 只转发已知的剪贴板格式。由选用此启动器的 Mac 进程补读 Word 的原图包。
    static class MacClipboard
    {
        const int MaxBytes = 64 * 1024 * 1024;

        public static async Task<byte[]> ReadOfficeDrawingAsync()
        {
            var directory = Environment.GetEnvironmentVariable("GEOSKETCH_MAC_CLIPBOARD");
            if (string.IsNullOrEmpty(directory)) return null;

            var name = Path.Combine(directory, Guid.NewGuid().ToString());
            var request = name + ".request";
            var response = name + ".gvml";
            try
            {
                File.Create(request).Dispose();
                var elapsed = Stopwatch.StartNew();
                do
                {
                    if (File.Exists(response))
                    {
                        var size = new FileInfo(response).Length;
                        return size > 0 && size <= MaxBytes ? File.ReadAllBytes(response) : null;
                    }
                    await Task.Delay(20);
                } while (elapsed.ElapsedMilliseconds < 2000);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            finally
            {
                Remove(request);
                Remove(response);
            }
            return null;
        }

        static void Remove(string path)
        {
            try { File.Delete(path); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
