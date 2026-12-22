namespace GeoSketch
{
    /// [改动 2026-12-21] EE 原生「坐标轴和曲线」的**记录**（SDE Graphics 记录区里和 0f33 线段记录并列的一种：
    /// 0b 32 b7 00 07 04 ff ff ...）。这是 EE「函数曲线」对话框生成的那块（带刻度）。
    /// 来源：text_records_plus_native_ee.wsd 的 60038..60247（209 字节）。
    static class EeAxesNative
    {
        const string RecordHex =
            "0b32b7000704ffff06503000002f45000016c503000000000000000000dca1ffff14ecfffff46500001c0c0000000100000a" +
            "00000010270000000100000a000000102700000090015000280001ff000001ff00002800280028000000005badffffffcc99" +
            "ffdcdcdcff00000000010000803f0000803f4e000000c8c30000c843000000000000c8420000c8c300000000060800010000" +
            "000000010000007800010050000000ffff00000800010000000000010000007900010050000000ffff000001ff0000001100" +
            "005000000000040203";

        public static byte[] AxesRecord => TikzWsd.Hex(RecordHex);
    }
}
