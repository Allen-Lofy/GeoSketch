// 常量来自 wsd_pure_builder.py，不要改数值
namespace GeoSketch
{
    static class TikzWsdData
    {
        static byte[] header;

        /// WSTUDIO 固定元数据头（59984 字节），放在程序旁边的 wsd-header.bin。
        /// 不要写进代码：exe 里一大段 base64 容易被杀毒软件当成混淆过的程序（有用户遇到误报 MSIL.Obfuscator）
        public static byte[] FileHeader
        {
            get
            {
                if (header != null) return header;
                var path = System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory, "wsd-header.bin");
                if (!System.IO.File.Exists(path)) throw new System.IO.FileNotFoundException("程序文件夹里缺少 wsd-header.bin，请重新解压整个压缩包");
                return header = System.IO.File.ReadAllBytes(path);
            }
        }

        public const string BlockTailHex = "000000000000000052d200002969000000000000000100320010f50000000000ffff01000000000000010001000000b80b00000000000000900100009001000000fa000000000000140024000900000034089a0b3200320096009600c800c8002700000032003200fffeff04b70023006e00b70000000000";
        public const string PolylineProtoHex = "0f33cf100704ffff01ff000000000000500000000001000100000002470004004c45000069250000985a00008c5a00004c4500006925000064";
        public const string TextNormalProtoHex = "093107100004ffff0d600001004c450000692500004a00900101000084540000003fc214793d410001ff00000000000050000000";
    }
}
