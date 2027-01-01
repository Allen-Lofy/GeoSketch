using System;
using System.Collections.Generic;
using System.IO;

namespace GeoSketch
{
    /// 没存过盘的新画板的名字：“图纸 1”“图纸 2”…，取没在用的最小正整数
    static class BoardNames
    {
        public const string Default = "未命名";
        public const string Prefix = "图纸 ";

        /// 从已占用的名字里找没在用的最小“图纸 N”
        public static string Free(IEnumerable<string> used)
        {
            var set = new HashSet<string>();
            if (used != null)
                foreach (var name in used)
                    if (!string.IsNullOrEmpty(name)) set.Add(name);
            for (var n = 1; ; n++)
            {
                var candidate = Prefix + n;
                if (!set.Contains(candidate)) return candidate;
            }
        }

        /// 这个未存盘文稿是否需要分配新编号（没有文件路径，且原名为空或“未命名”）
        public static bool NeedsName(string path, string name)
        {
            if (!string.IsNullOrEmpty(path)) return false;
            var trimmed = name?.Trim() ?? "";
            return trimmed == "" || trimmed == Default;
        }

        /// 打开或新建画板时的初始标题：已有文件或已有名字用原名，否则分配没在用的“图纸 N”
        public static string Pick(string path, string name, IEnumerable<string> used)
        {
            var trimmed = name?.Trim() ?? "";
            if (!string.IsNullOrEmpty(path))
                return trimmed != "" ? Path.GetFileNameWithoutExtension(trimmed) : Path.GetFileNameWithoutExtension(path);
            if (trimmed != "" && trimmed != Default)
                return StripKnownExt(trimmed);
            return Free(used);
        }

        static string StripKnownExt(string name)
        {
            var ext = Path.GetExtension(name);
            return ext.Equals(".geosketch", StringComparison.OrdinalIgnoreCase)
                || ext.Equals(".json", StringComparison.OrdinalIgnoreCase)
                || ext.Equals(".ggb", StringComparison.OrdinalIgnoreCase)
                ? Path.GetFileNameWithoutExtension(name) : name;
        }
    }
}
