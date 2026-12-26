using System;
using System.Collections.Generic;

namespace GeoSketch
{
    /// EE 的数轴、刻度、弹簧这类图形：由几个点和几个参数算出一批线。
    /// 和 Sources/GeoSketch/WsdMarks.swift 一一对应，改一边要同时改另一边。规则见 docs/EduEditor格式.md。
    class SdeMarks
    {
        public class Label { public string Text; public double[] At; public int Align; }

        /// 折线；三次曲线（起点，然后每段三个点）；两端按图形的箭头画的线，从起点到终点
        public readonly List<List<double[]>> Lines = new List<List<double[]>>(), Curves = new List<List<double[]>>(), Arrows = new List<List<double[]>>();
        /// 圆弧：圆心、起点、终点，顺时针；圆：圆心，（半径）
        public readonly List<double[][]> Arcs = new List<double[][]>(), Circles = new List<double[][]>();
        /// 刻度文字：写什么、对着哪一点、0 居中 1 从这一点开始 2 到这一点为止
        public readonly List<Label> Labels = new List<Label>();

        static double[] Pt(double x, double y) => new[] { x, y };
        static List<double[]> Line(params double[][] p) => new List<double[]>(p);

        /// 不是这类图形、参数不对时返回 null
        public static SdeMarks Of(int kind, List<double[]> p, double[] n, int flag)
        {
            var m = new SdeMarks();
            return m.Read(kind, p, n, flag) ? m : null;
        }

        bool Read(int kind, List<double[]> p, double[] n, int flag)
        {
            double[] o;
            switch (kind)
            {
                case 0x5001: case 0x5002: case 0x5003:
                    {
                        // 第一个点是原点；后面两个是范围，横向从左到右，纵向从下到上（箭头在第二个点的高度）
                        if (p.Count <= (kind == 0x5001 ? 2 : 1) || n.Length != 2) return false;
                        o = p[0];
                        double left = p[1][0], right = kind == 0x5001 ? p[2][0] : p[1][1];
                        Arrows.Add(Line(Pt(left, o[1]), Pt(right, o[1])));
                        foreach (var t in Ticks(left, right, o[0], n[1], flag, 2000)) Lines.Add(Line(Pt(t[0], o[1] - Up(flag, n[0] * t[1])), Pt(t[0], o[1] + Down(flag, n[0] * t[1]))));
                        if (kind != 0x5001) return true;
                        Arrows.Add(Line(Pt(o[0], p[2][1]), Pt(o[0], p[1][1])));
                        foreach (var t in Ticks(p[1][1], p[2][1], o[1], n[1], flag, 2000)) Lines.Add(Line(Pt(o[0] - Down(flag, n[0] * t[1]), t[0]), Pt(o[0] + Up(flag, n[0] * t[1]), t[0])));
                        return true;
                    }
                case 0x6007:
                    if (p.Count < 2 || n.Length != 2) return false;
                    foreach (var t in Ticks(p[1][0], p[1][1], p[0][0], n[1], flag, 0)) Lines.Add(Line(Pt(t[0], p[0][1] - Up(flag, n[0] * t[1])), Pt(t[0], p[0][1] + Down(flag, n[0] * t[1]))));
                    return true;
                case 0x6009:
                    {
                        if (p.Count < 3 || n.Length != 2) return false;
                        var c = Center(p[0], p[1], p[2]);
                        if (c == null) { Lines.Add(Line(p[0], p[2])); return true; }
                        // 总是从一头顺时针数到另一头
                        double r = Length(p[0][0] - c[0], p[0][1] - c[1]);
                        Func<double[], double> angle = q => Math.Atan2(q[0] - c[0], c[1] - q[1]);
                        Func<double, double, double> turn = (a, b) => { double d = (b - a) % (2 * Math.PI); return d < 0 ? d + 2 * Math.PI : d; };
                        bool isForward = turn(angle(p[0]), angle(p[1])) <= turn(angle(p[0]), angle(p[2]));
                        double start = angle(isForward ? p[0] : p[2]), sweep = turn(start, angle(isForward ? p[2] : p[0]));
                        Func<double, double, double[]> at = (a, d) => Pt(c[0] + d * Math.Sin(start + a), c[1] - d * Math.Cos(start + a));
                        foreach (var t in Ticks(0, sweep * 180 / Math.PI, 0, n[1] / 10, flag, 0))
                        {
                            double a = t[0] * Math.PI / 180;
                            Lines.Add(Line(at(a, r - Down(flag, n[0] * t[1])), at(a, r + Up(flag, n[0] * t[1]))));
                        }
                        if ((flag & 3) == 0) Curves.Add(Arc(c, r, start, sweep));
                        return true;
                    }
                case 0x600a: case 0x600b:
                    {
                        if (p.Count < 2 || n.Length != 4 || !(n[1] > 0)) return false;
                        bool isUpright = kind == 0x600b; double origin = isUpright ? p[0][1] : p[0][0];
                        // 小数位数看一格增加多少，多出来的舍去
                        double places = n[3] % 100 == 0 ? 1 : n[3] % 10 == 0 ? 10 : 100;
                        foreach (var t in Ticks(p[1][0], p[1][1], origin, n[1], 1, 0))
                        {
                            double count = Math.Round((t[0] - origin) / (10 * n[1]), MidpointRounding.AwayFromZero) * (isUpright ? -1 : 1), value = Math.Truncate((n[2] + count * n[3]) / 100 * places) / places;
                            Labels.Add(new Label { Text = value.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture).Replace("-", "−"), At = isUpright ? Pt(p[0][0], t[0]) : Pt(t[0], p[0][1]), Align = flag & 3 });
                        }
                        return true;
                    }
                case 0x5004:
                    {
                        // 光线：每一段分成几小段。平常箭头只画在分出来的点上，一个也不分时画在拐点上；最高位为 1 时每一小段的末尾都画
                        if (p.Count < 2) return false;
                        int count = (flag & 0x7f) + 1; bool isEvery = (flag & 0x80) != 0; var q = Line(p[0]);
                        for (int k = 0; k + 1 < p.Count; k++)
                            for (int i = 1; i <= count; i++) { double v = (double)i / count; q.Add(Pt(p[k][0] + (p[k + 1][0] - p[k][0]) * v, p[k][1] + (p[k + 1][1] - p[k][1]) * v)); }
                        for (int i = 1; i < q.Count; i++)
                        {
                            bool has = isEvery || i < q.Count - 1 && (count == 1 || i % count != 0);
                            (has ? Arrows : Lines).Add(Line(q[i - 1], q[i]));
                        }
                        return true;
                    }
                case 0x5005:
                    {
                        // 发散体：从圆周指向圆心，画到里圈为止
                        if (p.Count < 1 || n.Length != 5) return false;
                        var c = p[p.Count - 1];
                        bool isFull = Math.Abs(n[1] - n[2]) < 1e-4; double sign = (flag & 1) != 0 ? 1 : -1; int count = (int)n[3];
                        double step = Turn(sign * (n[2] - n[1]), 1e-4) / (isFull ? Math.Max(count, 1) : Math.Max(count - 1, 1));
                        for (int i = 0; i < count; i++)
                        {
                            double a = n[1] + sign * i * step;
                            Arrows.Add(Line(Pt(c[0] + n[0] * Math.Sin(a), c[1] - n[0] * Math.Cos(a)), Pt(c[0] + n[4] * Math.Sin(a), c[1] - n[4] * Math.Cos(a))));
                        }
                        return true;
                    }
                case 0x410b: case 0x410c: case 0x410d: case 0x6005: return Spring(kind, p, n);
                case 0x4c0e:
                    if (p.Count < 2) return false;
                    Lines.Add(p);
                    return true;
                case 0x6010:
                    {
                        // 化学键：标志的低 5 位是哪一种，0x20 换一头画，0x40 是以这两点为一边的环；数是粗细
                        if (p.Count < 2 || n.Length < 1) return false;
                        bool isBack = (flag & 0x20) != 0; double[] a = isBack ? p[1] : p[0], b = isBack ? p[0] : p[1];
                        if ((flag & 0x40) != 0)
                        {
                            // 边数是低 4 位加 3，没有七边形
                            int sides = (flag & 0xf) == 4 ? 6 : (flag & 0xf) + 3; double turn = -2 * Math.PI / sides, sx = b[0] - a[0], sy = b[1] - a[1];
                            var ring = Line(a, b);
                            for (int i = 2; i < sides; i++)
                            {
                                double x = sx * Math.Cos(turn) - sy * Math.Sin(turn);
                                sy = sx * Math.Sin(turn) + sy * Math.Cos(turn); sx = x;
                                var end = ring[ring.Count - 1];
                                ring.Add(Pt(end[0] + sx, end[1] + sy));
                            }
                            ring.Add(a);
                            Lines.Add(ring);
                            return true;
                        }
                        double d = n[0], length = Length(b[0] - a[0], b[1] - a[1]);
                        if (!(length > 1) || !(d > 0)) return false;
                        double ux = (b[0] - a[0]) / length, uy = (b[1] - a[1]) / length;
                        // 沿着键走多远、向右手边偏几份
                        Func<double, double, double[]> at = (along, side) => Pt(a[0] + ux * along - uy * side * d, a[1] + uy * along + ux * side * d);
                        Action<double[]> parallel = sides => { foreach (double side in sides) Lines.Add(Line(at(0, side), at(length, side))); };
                        int count = (int)Math.Min(length / (8 * d), 1000);
                        int type = flag & 0x1f;
                        switch (type)
                        {
                            case 1: case 4: case 5: parallel(new double[] { -5, 5 }); break;
                            case 2: parallel(new double[] { -8, 0, 8 }); break;
                            case 3: parallel(new double[] { -12, -4, 4, 12 }); break;
                            case 7: Lines.Add(Line(at(0, -5), at(length, -5), at(length, 5), at(0, 5), at(0, -5))); break;
                            case 9: case 15:
                                // 虚楔形键：15 从窄到宽
                                for (int i = 0; i <= count; i++)
                                {
                                    double half = type == 9 ? 8 : 8.0 * (i + 1) / (count + 1);
                                    Lines.Add(Line(at(i * 8 * d, -half), at(i * 8 * d, half)));
                                }
                                break;
                            case 10:
                                {
                                    var wave = Line(at(0, 0));
                                    for (int i = 0; i < count; i++)
                                    {
                                        double x = i * 8 * d, side = i % 2 == 0 ? -5.34 : 5.34;
                                        wave.Add(at(x + 2.67 * d, side)); wave.Add(at(x + 5.33 * d, side)); wave.Add(at(x + 8 * d, 0));
                                    }
                                    Curves.Add(wave);
                                    break;
                                }
                            case 8:
                                Lines.Add(Line(at(0, -15), at(length, -15)));
                                Lines.Add(Line(at(0, -5), at(length, -5), at(length, 5), at(0, 5), at(0, -5)));
                                break;
                            case 11: case 16:
                                {
                                    // 中间一个向外开口的方框
                                    double far = length / 2 + (type == 11 ? 0 : 9.33 * d), near = far - 18.66 * d;
                                    Lines.Add(Line(at(0, 0), at(length, 0)));
                                    Lines.Add(Line(at(near, -28), at(far, -28), at(far, 28), at(near, 28)));
                                    break;
                                }
                            case 17: Lines.Add(Line(at(0, 0), at(length, 0))); Lines.Add(Line(at(5 * d, -10), at(length - 5 * d, -10))); break;
                            case 13: case 14: Lines.Add(Line(at(0, 0), at(length + 5 * d / 3, -5), at(length + 5 * d / 3, 5), at(0, 0))); break;
                            default: Lines.Add(Line(at(0, 0), at(length, 0))); break;
                        }
                        return true;
                    }
                case 0x6002:
                    {
                        if (p.Count < 2) return false;
                        double[] a = p[0], b = p[1]; int columns = Math.Max(flag & 0xff, 1), rows = Math.Max(flag >> 8, 1);
                        for (int i = 0; i <= columns; i++) { double x = a[0] + (b[0] - a[0]) * i / columns; Lines.Add(Line(Pt(x, a[1]), Pt(x, b[1]))); }
                        for (int i = 0; i <= rows; i++) { double y = a[1] + (b[1] - a[1]) * i / rows; Lines.Add(Line(Pt(a[0], y), Pt(b[0], y))); }
                        return true;
                    }
                case 0x6004:
                    {
                        // 分段线：第一点的高度上一条横线，每一点一条短竖线
                        if (p.Count < 2 || n.Length < 1) return false;
                        double y = p[0][1];
                        Lines.Add(Line(Pt(Math.Min(p[0][0], p[1][0]), y), Pt(Math.Max(p[0][0], p[1][0]), y)));
                        foreach (var q in p) Lines.Add(Line(Pt(q[0], y), Pt(q[0], y - n[0])));
                        return true;
                    }
                case 0x600e:
                    if (p.Count < 1 || n.Length != 28 || !(n[1] > 0)) return false;
                    Person(p[0], (int)((long)n[0] >> 24 & 3), n[1] / 2600, n);
                    return true;
                case 0x4705:
                    if (p.Count < 2 || n.Length < 1) return false;
                    Ribbon(p, n[0], 0);
                    return true;
                case 0x4489:
                    if (p.Count < 2 || n.Length != 2 || !(n[1] > 0)) return false;
                    Ribbon(p, n[0], n[1] / 2);
                    return true;
                case 0x4488:
                    {
                        if (p.Count < 2 || n.Length < 1 || !(n[0] > 0)) return false;
                        var q = Wall(p, n[0] / 2);
                        q.Add(q[0]);
                        Lines.Add(q);
                        return true;
                    }
                default: return false;
            }
        }

        /// 火柴人：从胯开始一节一节接上去，每一节的方向是一路上角度的和（从正上方顺时针）。n 从第 3 个起是 13 个角度、13 个长度
        void Person(double[] hip, int bits, double unit, double[] n)
        {
            // 腰、肩、头，两条手臂，两条腿，两只脚各接在哪一节后面
            int[] parents = { 0, 0, 1, 2, 2, 4, 2, 6, 0, 8, 0, 10, 9, 11 };
            var joints = Line(hip); var turns = new List<double> { 0 };
            for (int i = 1; i < 14; i++)
            {
                double turn = turns[parents[i]] + n[1 + i], d = n[14 + i] * unit; var from = joints[parents[i]];
                turns.Add(turn);
                joints.Add(Pt(from[0] + d * Math.Sin(turn), from[1] - d * Math.Cos(turn)));
            }
            Func<double[], double[], double, double[]> mix = (a, b, v) => Pt(a[0] + (b[0] - a[0]) * v, a[1] + (b[1] - a[1]) * v);
            // 脖子比肩高出一点，头从那里接起
            double[] waist = joints[1], shoulder = joints[2]; double torso = Math.Max(Length(shoulder[0] - waist[0], shoulder[1] - waist[1]), 1);
            double[] neck = mix(waist, shoulder, 1 + 100 * unit / torso), top = Pt(neck[0] + joints[3][0] - shoulder[0], neck[1] + joints[3][1] - shoulder[1]);
            Circles.Add(new[] { mix(neck, top, 0.5), new[] { n[17] * unit / 2 } });
            Curves.Add(Line(hip, waist, waist, neck));
            for (int i = 4; i <= 10; i += 2)
            {
                double[] a = joints[parents[i]], elbow = joints[i], b = joints[i + 1];
                if (bits == 0) Lines.Add(Line(a, elbow, b));
                else if (bits == 3) Curves.Add(Line(a, elbow, elbow, b));
                else
                {
                    // 靠近关节的一段弯过去：1 弯得少，2 弯得多
                    double v = bits == 1 ? 0.7 : 0.5; double[] from = mix(a, elbow, v), to = mix(b, elbow, v);
                    Lines.Add(Line(a, from)); Lines.Add(Line(to, b));
                    Curves.Add(Line(from, elbow, elbow, to));
                }
            }
            Lines.Add(Line(joints[9], joints[12])); Lines.Add(Line(joints[11], joints[13]));
        }

        class Corner { public double[] At, U, V; public double Turn; public double? R; }
        static double[] Unit(double[] a, double[] b) { double d = Math.Max(Length(b[0] - a[0], b[1] - a[1]), 1e-6); return Pt((b[0] - a[0]) / d, (b[1] - a[1]) / d); }
        static double[] Minus(double[] u) => Pt(-u[0], -u[1]);
        /// 沿着 u 走多远、向右手边偏多少
        static double[] Move(double[] a, double[] u, double along, double side) => Pt(a[0] + u[0] * along - u[1] * side, a[1] + u[1] * along + u[0] * side);
        static double Far(double[] a, double[] b) => Length(b[0] - a[0], b[1] - a[1]);

        /// 转角换成圆弧的折线；half 不为 0 时是两侧各偏这么多的一条带子（圆角线和导管）。
        /// 半径是夹角 90° 时的，别的角度按比例折算，导管折算的是内侧
        void Ribbon(List<double[]> p, double radius, double half)
        {
            var last = p[p.Count - 1]; bool isRound = half == 0 && p.Count > 3 && p[0][0] == last[0] && p[0][1] == last[1]; double inner = Math.Max(radius - half, 0);
            var corners = new List<Corner>(); var from = p[0];
            for (int i = 1; i < (isRound ? p.Count : Math.Max(p.Count - 1, 1)); i++)
            {
                double[] c = p[i], next = p[i + 1 < p.Count ? i + 1 : 1], u = Unit(from, c), v = Unit(c, next);
                double turn = Math.Atan2(u[0] * v[1] - u[1] * v[0], u[0] * v[0] + u[1] * v[1]), r = half + inner * (Math.PI - Math.Abs(turn)) / (Math.PI / 2), reach = r * Math.Tan(Math.Abs(turn) / 2);
                if (!(Far(from, c) > 0) || !(Far(c, next) > 0)) continue;
                // 圆弧放不下时 EE 不弯：线直接略过这一点，带子在这里断成尖角
                if (Math.Abs(turn) < 1e-3 || reach > Far(from, c) || reach > Far(from, next))
                {
                    if (half > 0) { corners.Add(new Corner { At = c, U = u, V = v, Turn = turn }); from = c; }
                    continue;
                }
                corners.Add(new Corner { At = c, U = u, V = v, Turn = turn, R = r });
                from = Move(c, v, reach, 0);
            }
            double[] first = null, here = null;
            Action<double[]> to = q =>
            {
                if (first == null) first = q; else if (Far(here, q) > 1) Lines.Add(Line(here, q));
                here = q;
            };
            // 沿着折线走一遍，往左手边偏 half。回头走的时候 isBack，断开的地方仍按去的方向偏
            Action<double[], double[], double[], double[], IEnumerable<Corner>, bool> side = (a0, b0, start0, end0, list, isBack) =>
            {
                if (!isRound) to(Move(a0, start0, 0, -half));
                foreach (var c in list)
                {
                    if (c.R == null) { to(Move(c.At, isBack ? c.V : c.U, 0, -half)); continue; }
                    double r = c.R.Value, reach = r * Math.Tan(Math.Abs(c.Turn) / 2); double[] a = Move(c.At, c.U, -reach, -half), b = Move(c.At, c.V, reach, -half);
                    to(a);
                    var center = Move(c.At, c.U, -reach, c.Turn > 0 ? r : -r);
                    if (Far(a, b) > 1) Arcs.Add(c.Turn > 0 ? new[] { center, a, b } : new[] { center, b, a });
                    here = b;
                }
                if (!isRound) to(Move(b0, end0, 0, -half));
            };
            double[] start = Unit(p[0], p[1]), end = Unit(from, last);
            side(p[0], last, start, end, corners, false);
            if (half > 0)
            {
                var back = new List<Corner>();
                for (int i = corners.Count - 1; i >= 0; i--) back.Add(new Corner { At = corners[i].At, U = Minus(corners[i].V), V = Minus(corners[i].U), Turn = -corners[i].Turn, R = corners[i].R });
                side(last, p[0], Minus(Unit(p[p.Count - 2], last)), Minus(start), back, true);
            }
            if ((half > 0 || isRound) && first != null) to(first);
        }

        /// 墙的轮廓。每一段只算横的或竖的，转角往两个方向各让半个厚度，斜的墙两头也是平的；和前一段同方向的点略过
        static List<double[]> Wall(List<double[]> p, double half)
        {
            Func<double[], double[], double[]> way = (a, b) => Math.Abs(b[0] - a[0]) > Math.Abs(b[1] - a[1]) ? Pt(b[0] < a[0] ? -1 : 1, 0) : Pt(0, b[1] < a[1] ? -1 : 1);
            List<double[]> one = Line(), other = Line();
            // u 是走的方向，w 是往前（往后）让的方向
            Action<double[], double[], double[]> add = (c, u, w) =>
            {
                one.Add(Pt(c[0] + (u[1] + w[0]) * half, c[1] + (-u[0] + w[1]) * half));
                other.Add(Pt(c[0] + (-u[1] + w[0]) * half, c[1] + (u[0] + w[1]) * half));
            };
            var d = way(p[0], p[1]);
            add(p[0], d, Minus(d));
            for (int i = 1; i < p.Count - 1; i++)
            {
                var next = way(p[i], p[i + 1]);
                if (next[0] * d[0] + next[1] * d[1] != 0) continue;
                one.Add(Pt(p[i][0] + (d[1] + next[1]) * half, p[i][1] - (d[0] + next[0]) * half));
                other.Add(Pt(p[i][0] - (d[1] + next[1]) * half, p[i][1] + (d[0] + next[0]) * half));
                d = next;
            }
            add(p[p.Count - 1], d, d);
            other.Reverse();
            one.AddRange(other);
            return one;
        }

        /// 弹簧、线圈、物体表面：沿着一条线重复的
        bool Spring(int kind, List<double[]> p, double[] n)
        {
            if (p.Count < 2 || n.Length < 1) return false;
            double[] a = p[0], b = p[1]; double size = n[0], length = Length(b[0] - a[0], b[1] - a[1]);
            if (!(length > 1)) return false;
            double ux = (b[0] - a[0]) / length, uy = (b[1] - a[1]) / length;
            // 沿着线走多远、向右手边偏多少
            Func<double, double, double[]> at = (d, side) => Pt(a[0] + ux * d - uy * side, a[1] + uy * d + ux * side);
            if (kind == 0x6005)
            {
                if (!(size > 10)) return false;
                Lines.Add(Line(a, b));
                for (int i = 1; i * size <= length; i++) Lines.Add(Line(at(i * size, 0), at(i * size - size, size)));
                return true;
            }
            double lead = Math.Min(n[1], length / 2), span = length - 2 * lead;
            if (kind == 0x410b)
            {
                int count = 2 * (int)n[2]; double step = span / Math.Max(count, 1), side = lead > 0 ? 1 : -1;
                var line = lead > 0 ? Line(a, at(lead, 0)) : Line(a);
                for (int i = 0; i < count; i++) line.Add(at(lead + (i + 0.5) * step, (i % 2 == 0 ? side : -side) * size));
                if (lead > 0) line.Add(at(length - lead, 0));
                line.Add(b);
                Lines.Add(line);
                return true;
            }
            if (lead > 0) { Lines.Add(Line(a, at(lead, 0))); Lines.Add(Line(at(length - lead, 0), b)); }
            // 曲线两个控制点的高是给定高度的 1.37 倍
            var path = Line(at(lead, 0)); double x = lead;
            Action<double, double> hump = (width, y) => { path.Add(at(x, y)); path.Add(at(x + width, y)); path.Add(at(x + width, 0)); x += width; };
            if (kind == 0x410c)
            {
                int count = (int)n[2]; double back = span / (2 * count + 3);
                for (int i = 0; i <= count; i++)
                {
                    hump(3 * back, 1.37 * size);
                    if (i < count) hump(-back, -0.685 * size);
                }
            }
            else
            {
                if (!(size > 10)) return false;
                int count = Math.Max((int)(span / (2 * size)), 1);
                for (int i = 0; i < Math.Min(count, 1000); i++) hump(span / count, -1.37 * size);
            }
            Curves.Add(path);
            return true;
        }

        static double Length(double x, double y) => Math.Sqrt(x * x + y * y);
        /// 低两位：1 朝上（右、外），2 朝下（左、里），3 两边
        static double Up(int flag, double size) => (flag & 1) != 0 ? size : 0;
        static double Down(int flag, double size) => (flag & 2) != 0 ? size : 0;

        /// 从原点向两边数的刻度（位置、高是几分之几），离两头不到 room 的不画。step 是最细的一格，每 10 格一条大刻度。
        /// 样式是标志的第 2、3 位：0 只有大刻度，1 每 5 格一条高的，2 只加上中间那条，3 中间那条四分之三高
        static List<double[]> Ticks(double low, double high, double origin, double step, int flag, double room)
        {
            var r = new List<double[]>();
            if ((flag & 3) == 0 || !(step > 0.01) || !(Math.Max(high, origin) - Math.Min(low, origin) < step * 20000)) return r;
            int style = flag >> 2 & 3, every = style == 0 ? 10 : style == 2 ? 5 : 1; double slack = step * 1e-6;
            int first = (int)Math.Min(Math.Ceiling((low + room - origin - slack) / step / every), 0), last = (int)Math.Max(Math.Floor((high - room - origin + slack) / step / every), 0);
            for (int i = first; i <= last; i++)
            {
                int k = i * every;
                r.Add(Pt(origin + k * step, k % 10 == 0 ? 1 : k % 5 == 0 ? new[] { 1, 1, 0.5, 0.75 }[style] : 0.5));
            }
            return r;
        }

        /// 三点定的圆的圆心，三点在一条线上时返回 null
        public static double[] Center(double[] a, double[] b, double[] c)
        {
            double bx = b[0] - a[0], by = b[1] - a[1], cx = c[0] - a[0], cy = c[1] - a[1], d = 2 * (bx * cy - by * cx), m = bx * bx + by * by, n = cx * cx + cy * cy;
            return Math.Abs(d) < 1e-3 * (m + n) ? null : Pt(a[0] + (cy * m - by * n) / d, a[1] + (bx * n - cx * m) / d);
        }

        /// 转过的角度不到 least 时加上几整圈。坏文件里的角度可能大得离谱，当成一整圈
        static double Turn(double sweep, double least)
        {
            if (!(Math.Abs(sweep) < 1000)) return 2 * Math.PI;
            while (sweep <= least) sweep += 2 * Math.PI;
            return sweep;
        }

        /// 从 from 顺时针转 sweep，角度从正上方算起
        static List<double[]> Arc(double[] c, double r, double from, double sweep)
        {
            int count = Math.Max((int)Math.Ceiling(sweep / (Math.PI / 2)), 1); double step = sweep / count, k = 4.0 / 3 * Math.Tan(step / 4);
            Func<double, double, double[]> at = (a, d) => Pt(c[0] + r * (Math.Sin(a) + d * Math.Cos(a)), c[1] - r * (Math.Cos(a) - d * Math.Sin(a)));
            var p = Line(at(from, 0));
            for (int i = 0; i < count; i++) { double a = from + i * step; p.Add(at(a, k)); p.Add(at(a + step, -k)); p.Add(at(a + step, 0)); }
            return p;
        }
    }
}
