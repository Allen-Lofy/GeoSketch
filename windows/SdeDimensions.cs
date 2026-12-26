using System;
using System.Collections.Generic;
using System.Linq;

namespace GeoSketch
{
    /// EE 的尺寸标注：横竖、角度、折线、序号、直径、半径、引线、接触关系、括号。
    /// 和 Sources/GeoSketch/WsdDimensions.swift 一一对应，改一边要同时改另一边。来源和规则见那个文件的开头。
    class SdeDimensions
    {
        public class Item
        {
            public string Text = "";
            /// 手动挪过的文字放在哪里，没挪过为 0；标到哪一点，角度标注是（角度，离圆心多远）
            public double[] Place, End;
            /// 角度标注：从起角顺时针到终角
            public bool IsForward;
            /// 从终点再往外标的，各在自己的一层；同一层接着往后标的
            public List<Item> Children = new List<Item>(), Next = new List<Item>();
            /// 标注线在哪一层：第一项是位置，其余相对第一项
            public double Level;
        }
        /// 文件里的内容。角度标注的 Angle、Radius 是起点的方向和离圆心多远
        public class Content { public double Angle, Radius; public List<Item> Items = new List<Item>(); public List<string> Texts = new List<string>(); }

        public class Stroke { public List<double[]> P; public bool Start, End; }
        /// 弧：圆心、半径、起角、顺时针转多少；椭圆：中心、横竖两个半径
        public class ArcOf { public double[] C; public double R, From, Sweep; }
        public class Round { public double[] C; public double Rx, Ry; }
        /// 文字的正中在 At；Side 不为 0 时在那个方向上避开一条线，At 是线上的点
        public class Label { public string Text; public double[] At, Side; }

        public readonly List<Stroke> Strokes = new List<Stroke>();
        public readonly List<ArcOf> Arcs = new List<ArcOf>();
        public readonly List<Round> Rounds = new List<Round>();
        /// 三次曲线；圆点；三倍粗的线
        public readonly List<List<double[]>> Curves = new List<List<double[]>>(), Bars = new List<List<double[]>>();
        public readonly List<double[]> Dots = new List<double[]>();
        public readonly List<Label> Labels = new List<Label>();

        public const int LineWidth = 40;
        // 画法里的固定数
        const double Size = 1481.7, Room = 1200, Gap = 0.4 * Size, Slack = 0.2 * Size, Stub = 0.25 * Size, Head = 780, Spacing = 1600, SideGap = 252, Overhang = 500;
        /// 文字中心离线多远
        public const double Away = 760;

        static double[] Pt(double x, double y) => new[] { x, y };
        static List<double[]> Line(params double[][] p) => new List<double[]>(p);
        static double Hypot(double x, double y) => Math.Sqrt(x * x + y * y);
        void Draw(List<double[]> p, bool start, bool end) => Strokes.Add(new Stroke { P = p, Start = start, End = end });

        /// 不会画的返回 null
        public static SdeDimensions Of(int kind, List<double[]> p, double[] n, Content d)
        {
            var m = new SdeDimensions();
            return m.Read(kind, p, n, d) ? m : null;
        }

        bool Read(int kind, List<double[]> p, double[] n, Content d)
        {
            switch (kind)
            {
                case 0x8001:
                    {
                        if (p.Count == 0 || d.Items.Count == 0) return false;
                        double first = d.Items[0].Level; var levels = Levels(d.Items, first);
                        Side(p[0], levels);
                        for (int i = 0; i < levels.Count; i++) Row(d.Items[i], p[0][0], levels[i], first);
                        return true;
                    }
                case 0x8002:
                    {
                        if (p.Count == 0 || d.Items.Count == 0) return false;
                        double first = d.Items[0].Level; var levels = Levels(d.Items, first).Select((v, i) => i == 0 ? v : Math.Max(v, 400)).ToList();
                        if (levels.Any(v => !(v > 1))) return false;
                        Spoke(p[0], d.Angle, d.Radius, levels);
                        for (int i = 0; i < levels.Count; i++) ArcRow(d.Items[i], p[0], d.Angle, levels[i], first);
                        return true;
                    }
                case 0x8003: case 0x8103:
                    {
                        // 文字写在折线的第几段上
                        int k = n.Length > 0 ? (int)n[0] : 0;
                        if (k + 1 >= p.Count || d.Texts.Count == 0) return false;
                        double[] a = p[k], b = p[k + 1];
                        if (!(Hypot(b[0] - a[0], b[1] - a[1]) > 0)) return false;
                        Above(d.Texts[0], Pt((a[0] + b[0]) / 2, (a[1] + b[1]) / 2), Math.Atan2(b[1] - a[1], b[0] - a[0]));
                        Draw(p, true, true);
                        return true;
                    }
                case 0x8004: Number(p, d, n.Length > 0 ? (int)n[0] : 0); return true;
                case 0x8006: case 0x8007: RoundOf(d, n, kind == 0x8006); return true;
                case 0x8008: case 0x8009: Leader(p, d); return true;
                case 0x800a: case 0x800d: Relation(d, n, kind == 0x800d); return true;
                case 0x800b: Brace(p, d, n); return true;
                default: return false;
            }
        }

        /// 文字多宽，按五号字估
        public static double Width(string text) => text.Sum(c => c >= 0x2e80 ? Size : c == '.' || c == ',' ? 370 : c == 0xb0 ? 590 : 740);

        static bool IsFlipped(double angle)
        {
            double d = angle * 180 / Math.PI % 360, v = d < 0 ? d + 360 : d;
            return v >= 90 - 1e-3 && v < 270 - 1e-3;
        }

        void Write(string text, double[] at, double sx = 0, double sy = 0)
        {
            if (text.Length > 0) Labels.Add(new Label { Text = text, At = at, Side = Pt(sx, sy) });
        }
        /// 沿着 angle 方向写在线的上面；倒过来的一侧换到另一边
        void Above(string text, double[] at, double angle)
        {
            double k = IsFlipped(angle) ? 1 : -1;
            Write(text, at, -Math.Sin(angle) * k, Math.Cos(angle) * k);
        }

        /// 各层的位置：第一项以外的按间隔取整，从第一项数起
        static List<double> Levels(List<Item> items, double b) => items.Select((v, i) => i == 0 ? b : LevelOf(v.Level, b)).ToList();
        static double LevelOf(double value, double b)
        {
            double steps = Math.Round(Math.Abs(value) / Spacing, MidpointRounding.AwayFromZero) * Spacing;
            return value < 0 ? b - steps : b + steps;
        }

        /// 界线从标注的点外一点画到最远一层标注线外一点；点就在标注线旁边时两头都画出去
        static double[] SpanOf(double point, List<double> levels)
        {
            double low = levels.Min() - Overhang, high = levels.Max() + Overhang;
            if (point > high) high = point - SideGap; else if (point < low) low = point + SideGap;
            return Pt(low, high);
        }
        void Side(double[] p, List<double> levels)
        {
            var v = SpanOf(p[1], levels);
            Draw(Line(Pt(p[0], v[0]), Pt(p[0], v[1])), false, false);
        }
        void Spoke(double[] c, double angle, double r, List<double> levels)
        {
            var v = SpanOf(r, levels);
            Draw(Line(Polar(c, angle, Math.Max(v[0], 0)), Polar(c, angle, v[1])), false, false);
        }

        /// 放不下时，箭头和文字哪个移到外面去
        static void Overflow(double text, double arrows, double room, out bool isTextOut, out bool isArrowOut)
        {
            isTextOut = isArrowOut = false;
            if (!(text + arrows > room)) return;
            if (text > room || arrows > room) { isTextOut = text > room; isArrowOut = arrows > room; return; }
            if (arrows >= text) isTextOut = true; else isArrowOut = true;
        }

        // ---------- 横竖标注 ----------
        void Row(Item item, double x0, double y, double b)
        {
            var chain = new List<Item> { item };
            chain.AddRange(item.Next);
            double x = x0;
            for (int i = 0; i < chain.Count; i++)
            {
                var one = chain[i]; var levels = one.Children.Select(c => LevelOf(c.Level, b)).ToList();
                Side(one.End, new List<double> { y }.Concat(levels).ToList());
                Span(one, x, y, i == 0, i == chain.Count - 1);
                for (int k = 0; k < levels.Count; k++) Row(one.Children[k], one.End[0], levels[k], b);
                x = one.End[0];
            }
        }

        void Span(Item item, double x0, double y, bool isFirst, bool isLast)
        {
            double x1 = item.End[0], way = x1 < x0 ? -1 : 1, text = Width(item.Text), mid = (x0 + x1) / 2, tail = Room + Gap; bool isAbove = y < item.End[1], isTextOut, isArrowOut;
            Overflow(text, 2 * Room, Math.Abs(x1 - x0) - Slack, out isTextOut, out isArrowOut);
            if (isTextOut && !isFirst && !isLast)
            {
                // 接在中间的一段两边都没有空位，文字用引线拉出去
                var at = item.Place[0] != 0 || item.Place[1] != 0 ? item.Place : Pt(mid + text / 2 + Size, y + (isAbove ? -1.5 : 1.5) * Size);
                double near = at[0] < mid ? 1 : -1, edge = at[0] + near * text / 2;
                Draw(Line(Pt(mid, y), Pt(edge + near * Size / 2, at[1]), Pt(edge, at[1])), false, false);
                Write(item.Text, at);
            }
            else if (isTextOut)
            {
                double far = text / 2 + Gap + (isArrowOut ? Room : 0);
                Write(item.Text, Pt(isLast ? x1 + way * far : x0 - way * far, y), 0, -1);
                if (isArrowOut) tail += text;
            }
            else Write(item.Text, Pt(mid, y), 0, -1);
            Draw(Line(Pt(x0, y), Pt(x1, y)), !isArrowOut, !isArrowOut);
            if (!isArrowOut) return;
            // 接着标的地方两边的箭头会挤在一起，换成圆点
            Action<double, double, bool, bool> end = (x, w, isFree, isLong) =>
            {
                if (isFree) Draw(Line(Pt(x, y), Pt(x + w * (isLong ? tail : Room + Gap), y)), true, false); else Dots.Add(Pt(x, y));
            };
            end(x0, -way, isFirst, isTextOut && isFirst && !isLast);
            end(x1, way, isLast, isTextOut && isLast);
        }

        // ---------- 角度标注 ----------
        static double[] Polar(double[] c, double a, double r) => Pt(c[0] + r * Math.Sin(a), c[1] - r * Math.Cos(a));

        void ArcRow(Item item, double[] c, double start, double r, double b)
        {
            var chain = new List<Item> { item };
            chain.AddRange(item.Next);
            double a = start;
            for (int i = 0; i < chain.Count; i++)
            {
                var one = chain[i]; var levels = one.Children.Select(v => Math.Max(LevelOf(v.Level, b), 400)).ToList();
                Spoke(c, one.End[0], one.End[1], new List<double> { r }.Concat(levels).ToList());
                ArcSpan(one, c, a, r, i == 0, i == chain.Count - 1);
                for (int k = 0; k < levels.Count; k++) ArcRow(one.Children[k], c, one.End[0], levels[k], b);
                a = one.End[0];
            }
        }

        void ArcSpan(Item item, double[] c, double a0, double r, bool isFirst, bool isLast)
        {
            // 总是顺时针从 low 画到 high
            double a1 = item.End[0], text = Width(item.Text), low = item.IsForward ? a0 : a1, high = item.IsForward ? a1 : a0;
            if (!(Math.Abs(low) < 1000) || !(Math.Abs(high) < 1000)) return;
            while (low > high) low -= 2 * Math.PI;
            double chord = 2 * Math.Asin(Math.Min(text / 2 / r, 1)), turn = item.IsForward ? 1 : -1, center = (low + high) / 2; bool isTextOut, isArrowOut;
            Overflow(chord + 0.6 * Room / r, 2 * Room / r, high - low, out isTextOut, out isArrowOut);
            // 弧的一头沿切线往外多远
            Func<double, double, double, double[]> beyond = (a, way, d) => { var q = Polar(c, a, r); return Pt(q[0] + way * d * Math.Cos(a), q[1] + way * d * Math.Sin(a)); };
            if (isTextOut && (isFirst || isLast))
            {
                double a = isLast ? a1 : a0, way = isLast ? turn : -turn, reach = isArrowOut ? Room * 4 / 3 : Room / 2;
                if (!isArrowOut) Draw(Line(Polar(c, a, r), beyond(a, way, reach)), false, false);
                Write(item.Text, beyond(a, way, reach + text / 2 + 40));
            }
            else if (isTextOut) Write(item.Text, Polar(c, center, r + 1.5 * Size));
            else
            {
                // 竖着写容易倒过来的那一侧，文字放到弧的里面
                double k = IsFlipped(center) && center >= 0 ? -1 : 1;
                Write(item.Text, Polar(c, center, r), Math.Sin(center) * k, -Math.Cos(center) * k);
            }
            if (high > low) Arcs.Add(new ArcOf { C = c, R = r, From = low, Sweep = high - low });
            Action<double, double, bool> end = (a, way, isFree) =>
            {
                if (!isArrowOut) Draw(Line(Polar(c, a, r), Polar(c, a - way * Head / r, r)), true, false);
                else if (isFree) Draw(Line(Polar(c, a, r), beyond(a, way, Room * 4 / 3)), true, false);
                else Dots.Add(Polar(c, a, r));
            };
            end(a0, -turn, isFirst);
            end(a1, turn, isLast);
        }

        // ---------- 直径和半径 ----------

        /// n：圆心、半径、文字离圆心多远、方向
        void RoundOf(Content d, double[] n, bool isDiameter)
        {
            if (n.Length != 5 || d.Texts.Count == 0) return;
            double r = n[2], reach = n[3], a = n[4], width = Width(d.Texts[0]), need = Room + Stub;
            // 沿着线离圆心多远
            Func<double, double[]> at = x => Pt(n[0] + x * Math.Cos(a), n[1] + x * Math.Sin(a));
            // 文字在圆外时线接着画出去；放不下箭头时箭头从外面指进来
            bool isOut = reach >= r, isTight = isOut ? need > r : r - reach < need;
            double tail = isOut ? (isTight ? Math.Max(reach, r + need) : reach) + width : r + need, near = isDiameter ? -r : isOut ? 0 : Math.Min(reach - width, 0);
            if (isTight)
            {
                Draw(Line(at(tail), at(r)), false, true);
                Draw(Line(at(r), at(near)), false, false);
                if (isDiameter) Draw(Line(at(-r - need), at(-r)), false, true);
            }
            else
            {
                Draw(Line(at(near), at(r)), isDiameter, true);
                if (isOut) Draw(Line(at(r), at(tail)), false, false);
            }
            Above(d.Texts[0], at((isOut ? tail : reach) - width / 2), a);
        }

        // ---------- 引线、序号、括号 ----------

        /// 尖、拐点、末端。拐点以后横着或竖着写，线不够长就加长
        void Leader(List<double[]> p, Content d)
        {
            if (p.Count < 3) { if (p.Count == 2) Draw(p, true, false); return; }
            double[] elbow = p[p.Count - 2], end = p[p.Count - 1]; double dx = end[0] - elbow[0], dy = end[1] - elbow[1];
            var u = Math.Abs(dx) >= Math.Abs(dy) ? Pt(dx < 0 ? -1 : 1, 0) : Pt(0, dy < 0 ? -1 : 1);
            double length = Math.Max(Math.Abs(dx), Math.Abs(dy)), k = u[0] < 0 || u[1] > 0 ? 1 : -1, reach = d.Texts.Count == 0 ? length : 0;
            for (int i = 0; i < Math.Min(d.Texts.Count, 2); i++)
            {
                double room = Width(d.Texts[i]) + Stub, x = Math.Max(room / 2 + Stub, length - room / 2), side = i == 0 ? k : -k;
                Write(d.Texts[i], Pt(elbow[0] + u[0] * x, elbow[1] + u[1] * x), -u[1] * side, u[0] * side);
                reach = Math.Max(reach, x + room / 2);
            }
            var path = p.Take(p.Count - 1).ToList();
            path.Add(Pt(elbow[0] + u[0] * reach, elbow[1] + u[1] * reach));
            Draw(path, true, false);
        }

        /// 序号：0 短横线、1 长横线，2 大圆圈、3 小圆圈
        void Number(List<double[]> p, Content d, int kind)
        {
            if (p.Count < 2 || d.Texts.Count == 0) return;
            string text = d.Texts[0]; double[] elbow = p[p.Count - 1], before = p[p.Count - 2];
            double h = Size, width = Width(text), way = elbow[0] < before[0] ? -1 : 1;
            if ((kind & 2) == 0)
            {
                Write(text, Pt(elbow[0] + way * (Stub + width / 2), elbow[1]), 0, -1);
                var line = p.ToList();
                line.Add(Pt(elbow[0] + way * (width + ((kind & 1) == 0 ? h / 12 : h / 2)), elbow[1]));
                Draw(line, true, false);
                return;
            }
            double tall = (kind & 1) == 0 ? Math.Max(0.811 * h, width / 2 + h / 16) : h / 2, length = Hypot(before[0] - elbow[0], before[1] - elbow[1]);
            Write(text, elbow);
            Rounds.Add(new Round { C = elbow, Rx = Math.Max(tall, width / 2 + h / 16), Ry = tall });
            if (!(length > tall)) return;
            double v = tall / length;
            var path = p.Take(p.Count - 1).ToList();
            path.Add(Pt(elbow[0] + (before[0] - elbow[0]) * v, elbow[1] + (before[1] - elbow[1]) * v));
            Draw(path, true, false);
        }

        /// 圆圈里写着接触关系，下面一条线指着接触的地方。n：方向、指着的点
        void Relation(Content d, double[] n, bool hasBar)
        {
            if (n.Length != 3 || d.Texts.Count == 0) return;
            double r = Math.Max(0.706 * Size, Hypot(Width(d.Texts[0]) / 2, 0.572 * Size));
            Func<double, double, double[]> at = (x, y) => Pt(n[1] + x * Math.Cos(n[0]) - y * Math.Sin(n[0]), n[2] + x * Math.Sin(n[0]) + y * Math.Cos(n[0]));
            Write(d.Texts[0], at(0, -2.8 * r));
            Rounds.Add(new Round { C = at(0, -2.8 * r), Rx = r, Ry = r });
            Draw(Line(at(0, hasBar ? -0.4 * r : 0), at(0, -1.8 * r)), !hasBar, false);
            if (hasBar) Bars.Add(Line(at(-r, -0.4 * r), at(r, -0.4 * r)));
        }

        /// 花括号朝 n[0] 那一侧凸出去
        void Brace(List<double[]> p, Content d, double[] n)
        {
            if (p.Count < 2 || n.Length != 2) return;
            var a = p[0]; double length = p[1][0] - a[0], h = n[0], mid = a[0] + length / 2, sign = h < 0 ? -1 : 1;
            if (length == 0) return;
            // 离点五分之二，肩五分之二，尖五分之一；太窄时肩和尖一起变窄
            double shoulder = Math.Abs(h) * 0.4, point = Math.Abs(h) * 0.2;
            if (Math.Abs(length) < Math.Abs(h)) shoulder = point = 0;
            else if (Math.Abs(length) < 2 * Math.Abs(h)) { double k = Math.Abs(length) / (2 * Math.Abs(h)); shoulder *= k; point *= k; }
            double near = a[1] + 0.4 * h, far = near + 0.4 * h, across = length < 0 ? -1 : 1;
            Action<double, double> half = (x0, way) =>
            {
                double k = shoulder * 0.5523, x1 = x0 + way * shoulder, y0 = far - sign * shoulder;
                var q = Line(Pt(x0, near));
                Action<double[]> flat = b => { var s = q[q.Count - 1]; for (int i = 1; i <= 3; i++) { double v = i / 3.0; q.Add(Pt(s[0] + (b[0] - s[0]) * v, s[1] + (b[1] - s[1]) * v)); } };
                flat(Pt(x0, y0));
                q.Add(Pt(x0, y0 + sign * k)); q.Add(Pt(x1 - way * k, far)); q.Add(Pt(x1, far));
                flat(Pt(mid - way * point, far));
                flat(Pt(mid, a[1] + h));
                Curves.Add(q);
            };
            half(a[0], across);
            half(p[1][0], -across);
            if (d.Texts.Count > 0) Write(d.Texts[0], Pt(mid, a[1] + h), 0, sign);
        }
    }
}
