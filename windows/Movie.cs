using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

namespace GeoSketch
{
    /// 写 MP4（H.264），用 Windows 自带的编码器（Media Foundation 的 Sink Writer）。先写到旁边的临时文件，写完再换过去
    sealed class Movie : IDisposable
    {
        readonly string path, temp; readonly int w, h, fps;
        IMFSinkWriter writer; int stream; long count; bool started;

        public Movie(string path, int w, int h, int fps, int bitrate)
        {
            this.path = path; this.w = w; this.h = h; this.fps = fps;
            temp = path + ".tmp" + Guid.NewGuid().ToString("N").Substring(0, 6) + ".mp4";       // 按扩展名选格式
            try { Check(MFStartup(0x20070, 0)); started = true; }
            catch (DllNotFoundException) { throw new NotSupportedException(Missing); }
            try
            {
                try { Check(MFCreateSinkWriterFromURL(temp, IntPtr.Zero, IntPtr.Zero, out writer)); }
                catch (DllNotFoundException) { throw new NotSupportedException(Missing); }
                var to = Type(H264); Set(to, AverageBitrate, bitrate); Set(to, Profile, 100);
                try { Check(writer.AddStream(to, out stream)); } finally { Marshal.ReleaseComObject(to); }
                // RGB32 在这里默认从下到上：给正的行宽，说明是从上到下
                var from = Type(Rgb32); Set(from, Stride, w * 4);
                try { Check(writer.SetInputMediaType(stream, from, IntPtr.Zero)); } finally { Marshal.ReleaseComObject(from); }
                Check(writer.BeginWriting());
            }
            catch (COMException e) { Dispose(); throw new NotSupportedException("这台电脑的 H.264 编码器用不了（" + e.Message.Trim() + "）。可以改存 GIF：output 用 .gif"); }
            catch { Dispose(); throw; }
        }
        const string Missing = "这台电脑没有 Media Foundation（Windows N 版要另装“媒体功能包”），写不了 MP4。可以改存 GIF：output 用 .gif";

        /// b 是 w × h 的 32 位位图
        public void Add(Bitmap b)
        {
            Check(MFCreateMemoryBuffer(w * h * 4, out var buffer));
            try
            {
                Check(buffer.Lock(out var to, out _, out _));
                var d = b.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                try { Check(MFCopyImage(to, w * 4, d.Scan0, d.Stride, w * 4, h)); } finally { b.UnlockBits(d); }
                Check(buffer.Unlock());
                Check(buffer.SetCurrentLength(w * h * 4));
                Check(MFCreateSample(out var sample));
                try
                {
                    Check(sample.AddBuffer(buffer));
                    long at(long i) => i * 10_000_000 / fps;
                    Check(sample.SetSampleTime(at(count))); Check(sample.SetSampleDuration(at(count + 1) - at(count)));
                    Check(writer.WriteSample(stream, sample));
                }
                finally { Marshal.ReleaseComObject(sample); }
            }
            finally { Marshal.ReleaseComObject(buffer); }
            count++;
        }

        public void Finish()
        {
            Check(writer.FinalizeWriting());
            Marshal.ReleaseComObject(writer); writer = null;
            if (File.Exists(path)) File.Replace(temp, path, null); else File.Move(temp, path);
        }

        public void Dispose()
        {
            if (writer != null) { Marshal.ReleaseComObject(writer); writer = null; }
            if (started) { started = false; MFShutdown(); }
            try { if (File.Exists(temp)) File.Delete(temp); } catch (IOException) { }
        }

        IMFMediaType Type(Guid format)
        {
            Check(MFCreateMediaType(out var t));
            var key = MajorType; var value = Video; Check(t.SetGUID(ref key, ref value));
            key = SubType; Check(t.SetGUID(ref key, ref format));
            Set(t, Interlace, 2);      // 逐行
            Pair(t, FrameSize, w, h); Pair(t, FrameRate, fps, 1); Pair(t, PixelAspect, 1, 1);
            return t;
        }
        static void Set(IMFMediaType t, Guid key, int v) => Check(t.SetUINT32(ref key, v));
        static void Pair(IMFMediaType t, Guid key, int a, int b) => Check(t.SetUINT64(ref key, (long)a << 32 | (uint)b));
        static void Check(int hr) { if (hr < 0) throw new COMException(Marshal.GetExceptionForHR(hr)?.Message ?? "0x" + hr.ToString("X8"), hr); }

        // MARK: Media Foundation

        static readonly Guid MajorType = new Guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"), SubType = new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"),
            Video = new Guid("73646976-0000-0010-8000-00aa00389b71"), H264 = new Guid("34363248-0000-0010-8000-00aa00389b71"), Rgb32 = new Guid("00000016-0000-0010-8000-00aa00389b71"),
            AverageBitrate = new Guid("20332624-fb0d-4d9e-bd0d-cbf6786c102e"), Profile = new Guid("ad76a80b-2d5c-4e0b-b375-64e520137036"), Interlace = new Guid("e2724bb8-e676-4806-b4b2-a8d6efb44ccd"),
            FrameSize = new Guid("1652c33d-d6b2-4012-b834-72030849a37d"), FrameRate = new Guid("c459a2e8-3d2c-4e44-b132-fee5156c7bb0"), PixelAspect = new Guid("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6"),
            Stride = new Guid("644b4e48-1e02-4516-b0eb-c01ca9d49ac6");

        [DllImport("mfplat.dll")] static extern int MFStartup(int version, int flags);
        [DllImport("mfplat.dll")] static extern int MFShutdown();
        [DllImport("mfplat.dll")] static extern int MFCreateMediaType(out IMFMediaType t);
        [DllImport("mfplat.dll")] static extern int MFCreateSample(out IMFSample s);
        [DllImport("mfplat.dll")] static extern int MFCreateMemoryBuffer(int size, out IMFMediaBuffer b);
        [DllImport("mfplat.dll")] static extern int MFCopyImage(IntPtr to, int toStride, IntPtr from, int fromStride, int width, int lines);
        [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode)] static extern int MFCreateSinkWriterFromURL(string url, IntPtr stream, IntPtr attributes, out IMFSinkWriter w);

        // 顺序和 mfobjects.h 里一样；没用到的只占位置
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("44ae0fa8-ea31-4109-8d2e-4cae4997c555")]
        interface IMFMediaType
        {
            [PreserveSig] int GetItem(); [PreserveSig] int GetItemType(); [PreserveSig] int CompareItem(); [PreserveSig] int Compare(); [PreserveSig] int GetUINT32(); [PreserveSig] int GetUINT64(); [PreserveSig] int GetDouble();
            [PreserveSig] int GetGUID(); [PreserveSig] int GetStringLength(); [PreserveSig] int GetString(); [PreserveSig] int GetAllocatedString(); [PreserveSig] int GetBlobSize(); [PreserveSig] int GetBlob();
            [PreserveSig] int GetAllocatedBlob(); [PreserveSig] int GetUnknown(); [PreserveSig] int SetItem(); [PreserveSig] int DeleteItem(); [PreserveSig] int DeleteAllItems();
            [PreserveSig] int SetUINT32(ref Guid key, int v);
            [PreserveSig] int SetUINT64(ref Guid key, long v);
            [PreserveSig] int SetDouble();
            [PreserveSig] int SetGUID(ref Guid key, ref Guid v);
        }
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("c40a00f2-b93a-4d80-ae8c-5a1c634f58e4")]
        interface IMFSample
        {
            [PreserveSig] int a1(); [PreserveSig] int a2(); [PreserveSig] int a3(); [PreserveSig] int a4(); [PreserveSig] int a5(); [PreserveSig] int a6(); [PreserveSig] int a7(); [PreserveSig] int a8(); [PreserveSig] int a9(); [PreserveSig] int a10();
            [PreserveSig] int a11(); [PreserveSig] int a12(); [PreserveSig] int a13(); [PreserveSig] int a14(); [PreserveSig] int a15(); [PreserveSig] int a16(); [PreserveSig] int a17(); [PreserveSig] int a18(); [PreserveSig] int a19(); [PreserveSig] int a20();
            [PreserveSig] int a21(); [PreserveSig] int a22(); [PreserveSig] int a23(); [PreserveSig] int a24(); [PreserveSig] int a25(); [PreserveSig] int a26(); [PreserveSig] int a27(); [PreserveSig] int a28(); [PreserveSig] int a29(); [PreserveSig] int a30();
            [PreserveSig] int GetSampleFlags(); [PreserveSig] int SetSampleFlags(); [PreserveSig] int GetSampleTime();
            [PreserveSig] int SetSampleTime(long t);
            [PreserveSig] int GetSampleDuration();
            [PreserveSig] int SetSampleDuration(long t);
            [PreserveSig] int GetBufferCount(); [PreserveSig] int GetBufferByIndex(); [PreserveSig] int ConvertToContiguousBuffer();
            [PreserveSig] int AddBuffer(IMFMediaBuffer b);
        }
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("045fa593-8799-42b8-bc8d-8968c6453507")]
        interface IMFMediaBuffer
        {
            [PreserveSig] int Lock(out IntPtr data, out int max, out int length);
            [PreserveSig] int Unlock();
            [PreserveSig] int GetCurrentLength(out int length);
            [PreserveSig] int SetCurrentLength(int length);
        }
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("3137f1cd-fe5e-4805-a5d8-fb477448cb3d")]
        interface IMFSinkWriter
        {
            [PreserveSig] int AddStream(IMFMediaType t, out int index);
            [PreserveSig] int SetInputMediaType(int index, IMFMediaType t, IntPtr parameters);
            [PreserveSig] int BeginWriting();
            [PreserveSig] int WriteSample(int index, IMFSample s);
            [PreserveSig] int SendStreamTick(); [PreserveSig] int PlaceMarker(); [PreserveSig] int NotifyEndOfSegment(); [PreserveSig] int Flush();
            [PreserveSig] int FinalizeWriting();
        }
    }
}
