using System;
using System.Text;

namespace GeoSketch
{
    /// [改动] 在导出的 EMF 里塞一段注释（EMR_COMMENT）保存图形数据：
    /// 把 EMF 文件再插回 GeoSketch 时能还原成可编辑对象（和 PNG / SVG 一样）。
    static class EmfComment
    {
        public const string Prefix = "GeoSketchEMF1:";
        const uint EMR_HEADER = 1, EMR_EOF = 14, EMR_COMMENT = 70;

        static uint U32(byte[] b, int i) { return (uint)(b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24)); }
        static void Put32(byte[] b, int i, uint v) { b[i] = (byte)v; b[i + 1] = (byte)(v >> 8); b[i + 2] = (byte)(v >> 16); b[i + 3] = (byte)(v >> 24); }

        /// 从 SVG 文本里取 <geosketch> 的 base64（导出 SVG 时写进去的那份）
        public static string GeoBase64FromSvg(string svg)
        {
            if (string.IsNullOrEmpty(svg)) return null;
            int i = svg.IndexOf("<geosketch", StringComparison.Ordinal);
            if (i < 0) return null;
            int gt = svg.IndexOf('>', i);
            if (gt < 0) return null;
            int close = svg.IndexOf("</geosketch>", gt, StringComparison.Ordinal);
            if (close < 0) return null;
            return svg.Substring(gt + 1, close - gt - 1).Trim();
        }

        /// 在 EMR_EOF 之前插入一条 EMR_COMMENT（GDI+ 的注释记录也是这样放的），并更新头部的 nBytes / nRecords
        public static byte[] Embed(byte[] emf, string geoBase64)
        {
            if (emf == null || geoBase64 == null || emf.Length < 88) return emf;
            if (U32(emf, 0) != EMR_HEADER) return emf;
            // 找 EMR_EOF（最后一个记录）
            int pos = 0, eofAt = -1, recs = 0;
            while (pos + 8 <= emf.Length)
            {
                uint type = U32(emf, pos), size = U32(emf, pos + 4);
                if (size < 8 || pos + size > emf.Length) break;
                recs++;
                if (type == EMR_EOF) { eofAt = pos; break; }
                pos += (int)size;
            }
            if (eofAt < 0) return emf;

            byte[] payload = Encoding.ASCII.GetBytes(Prefix + geoBase64 + "\0");
            int dataSize = (4 + payload.Length + 3) & ~3;   // 含 4 字节标识，4 字节对齐
            int nSize = 12 + dataSize;
            var rec = new byte[nSize];
            Put32(rec, 0, EMR_COMMENT);
            Put32(rec, 4, (uint)nSize);
            Put32(rec, 8, (uint)dataSize);
            Put32(rec, 12, 0x47454F31);                      // “GEO1”
            Buffer.BlockCopy(payload, 0, rec, 16, payload.Length);

            var outb = new byte[emf.Length + nSize];
            Buffer.BlockCopy(emf, 0, outb, 0, eofAt);
            Buffer.BlockCopy(rec, 0, outb, eofAt, nSize);
            Buffer.BlockCopy(emf, eofAt, outb, eofAt + nSize, emf.Length - eofAt);
            Put32(outb, 48, (uint)outb.Length);              // EMR_HEADER.nBytes
            Put32(outb, 52, (uint)(recs + 1));               // EMR_HEADER.nRecords
            return outb;
        }
    }
}
