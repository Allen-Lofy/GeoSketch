using System;

namespace GeoSketch
{
    /// 窗口最上面一行里归系统管的几块：上边几像素拉大小，右边三个按钮。其余是网页画的顶栏（web/site/tabs.js）。只算数，在 Mac 上也能测
    static class Caption
    {
        /// 按 96 dpi 算：一个按钮宽、网页顶栏高、上边让出来拉大小的一条。前两个要和 style.css 里 .desk 的一致
        public const double Button = 46, Header = 42, Edge = 4;
        /// 系统的编号
        public const int Top = 12, TopLeft = 13, TopRight = 14, Min = 8, Max = 9, Close = 20;

        /// 窗口上边：不在这一条里是 0。最大化时没有
        public static int EdgeAt(int x, int y, int width, double scale, bool maximized)
        {
            if (maximized || y < 0 || y >= Px(Edge, scale)) return 0;
            int corner = Px(10, scale);
            return x < corner ? TopLeft : x >= width - corner ? TopRight : Top;
        }
        /// 三个按钮并排，各占 width 的三分之一；最右边一列像素也算“关闭”，最大化后把鼠标甩到角上就能关
        public static int ButtonAt(int x, int width) => x < width / 3 ? Min : x < width * 2 / 3 ? Max : Close;
        public static bool IsButton(int code) => code == Min || code == Max || code == Close;
        public static int Px(double v, double scale) => (int)Math.Round(v * scale);
    }
}
