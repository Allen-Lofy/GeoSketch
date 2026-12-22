using System;

namespace GeoSketch
{
    /// [改动 2026-12-21] EE 原生「坐标轴和曲线」的**记录**（SDE Graphics 记录区里和 0f33 线段记录并列的一种：
    /// 0b 32 b7 00 07 04 ff ff ...）。这是 EE「函数曲线」对话框生成的那块（带刻度）。
    /// 来源：text_records_plus_native_ee.wsd 的 60038..60247（209 字节）。
    static class EeAxesNative
    {
        public const string RecordB64 =
            "CzK3AAcE//8GUDAAAC9FAAAWxQMAAAAAAAAAAADcof//FOz///RlAAAcDAAAAAEAAAoAAAAQJwAAAAEAAAoAAAAQJwAAAJABUAAo" +
            "AAH/AAAB/wAAKAAoACgAAAAAW63////Mmf/c3Nz/AAAAAAEAAIA/AACAP04AAADIwwAAyEMAAAAAAADIQgAAyMMAAAAABggAAQAA" +
            "AAAAAQAAAHgAAQBQAAAA//8AAAgAAQAAAAAAAQAAAHkAAQBQAAAA//8AAAH/AAAAEQAAUAAAAAAEAgM=";

        public static byte[] AxesRecord => Convert.FromBase64String(RecordB64);
    }
}
