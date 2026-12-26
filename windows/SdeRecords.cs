using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace GeoSketch
{
    /// EduEditor 文件（.wsd、剪贴板）里的图形记录 → 简单图形。和 Sources/GeoSketch/WsdRecords.swift 一一对应，改一边要同时改另一边。
    /// 格式的说明在那个文件的开头。
    class SdeRecords
    {
        /// 先做内层再做外层
        public class Matrix
        {
            public double A = 1, B, C, D = 1, X, Y;
            public double[] Map(double x, double y) => new[] { A * x + C * y + X, B * x + D * y + Y };
            public Matrix After(Matrix i) => new Matrix
            {
                A = A * i.A + C * i.B, B = B * i.A + D * i.B, C = A * i.C + C * i.D, D = B * i.C + D * i.D,
                X = A * i.X + C * i.Y + X, Y = B * i.X + D * i.Y + Y
            };
            public double Area => A * D - B * C;
            public double Scale => Math.Sqrt(Math.Abs(Area));
        }

        /// 描边：颜色（B、G、R、A）、线宽、线型，两端有没有箭头
        public class Stroke { public byte[] Col; public int Lw, Lt; public bool Start, End; }

        /// 坐标轴。Steps 是一格几个数学单位（Formulas 是它们的式子，小数为空），Unit 是横轴一个数学单位有多长
        public class Axes
        {
            public double[] X = new double[3], Y = new double[3], Steps = new double[2];
            public string[] Formulas = { "", "" }, Names = { "", "", "" };
            public double Unit;
            public bool Grid, Ticks, Numbers, IsFrame;
            public Stroke Line;
        }

        /// Kind：dot、lines、circle、ellipse、arc、curve、text、half、axes。P 是用到的点
        /// half 是椭圆的一半：中心、t = 0 和 t = π/2 时离中心多远，t 从 0 到 π
        public class Item
        {
            public string Kind, Text;
            public List<double[]> P = new List<double[]>();
            public List<List<double[]>> Chains;
            public double R;
            /// lines：每组只有一条线段；circle：写成圆而不是椭圆；arc：扇形；text：刻度上的数字，不会是旁边点的名字
            public bool Flag;
            public Axes Axes;
            public Stroke Line;
        }

        class Segment
        {
            public int Kind, Flag;
            public Matrix M = new Matrix();
            public List<double[]> P = new List<double[]>();
            public double[] N = new double[0];
            public string Text = "";
            public Axes Axes;
            public SdeDimensions.Content Dimension;
        }

        readonly byte[] b;
        int p;
        /// 2.0.0.46 以前的文件，光线的标志少一位
        readonly bool isOld;
        /// 读到了文件外面
        bool bad;
        public readonly List<Item> Items = new List<Item>();

        public SdeRecords(byte[] data, int at)
        {
            b = data; p = at;
            // 版本：文件里在 WSTUDIO 后面，剪贴板里在第一个字节后面
            int v = b.Length <= 12 ? -1 : b[1] == 0x57 && b[2] == 0x53 ? 8 : b[0] == 4 ? 1 : -1;
            isOld = v >= 0 && (b[v + 3] < 2 || b[v + 3] == 2 && b[v + 2] == 0 && b[v + 1] == 0 && b[v] < 0x2e);
        }

        /// 这里是不是一条记录的开头
        static bool IsStart(byte[] b, int k)
        {
            if (k + 10 > b.Length || b[k + 6] != 0xff || b[k + 7] != 0xff) return false;
            // 刻度文字、火柴人和尺寸标注的标志短，最高的字节是 0
            if (b[k + 5] == 0)
                return b[k] == 0x09 && b[k + 1] == 0x31 && b[k + 9] == 0x60 && (b[k + 8] == 0x0a || b[k + 8] == 0x0b || b[k + 8] == 0x0e) || b[k] == 0 && b[k + 1] == 0x3e && (b[k + 9] & 0xfe) == 0x80;
            if (b[k + 5] != 4) return false;
            switch (b[k] | b[k + 1] << 8)
            {
                case 0x330f: case 0x3109: case 0x320b: case 0x3a03: case 0x3908: case 0x3008: return true;
                default: return false;
            }
        }

        public static int Start(byte[] b, int from, int to)
        {
            int end = Math.Min(to, b.Length - 10);
            for (int k = Math.Max(from, 0); k < end; k++) if (IsStart(b, k)) return k;
            return -1;
        }

        /// 从 p 起一条接一条地读。遇到不认识的跳到下一条
        public void Read()
        {
            // 前面四个字节是记录的个数。读够了就停：文档里可能还有别的图
            int left = p >= 4 ? BitConverter.ToInt32(b, p - 4) : 0;
            if (left < 1 || left > 20000) left = 20000;
            while (left > 0 && Step(new Matrix(), 0)) left--;
        }

        /// 读一条，不认识就停在下一条的开头；后面没有了返回 false
        bool Step(Matrix t, int depth)
        {
            int at = p, count = Items.Count;
            if (Record(t, depth)) return true;
            if (Items.Count > 20000) { Items.RemoveRange(count, Items.Count - count); return false; }
            // 认得开头、内容读不了的，从它的开头往后找；组合里的已经读过，从停下的地方找
            int from = IsStart(b, at) ? (b[at + 1] == 0x30 ? Math.Max(p, at + 8) : at + 8) : at;
            int next = Start(b, from, b.Length);
            if (next < 0) return false;
            p = next; bad = false;
            return true;
        }

        // ---------- 基本的数 ----------
        void Skip(int n) { if (n < 0 || p + n > b.Length) { bad = true; p = b.Length; } else p += n; }
        int U8() { if (p >= b.Length) { bad = true; return 0; } return b[p++]; }
        int U16() { int a = U8(); return a | U8() << 8; }
        uint U32() { uint a = (uint)U16(); return a | (uint)U16() << 16; }
        int I32() => unchecked((int)U32());
        double F32()
        {
            float v = BitConverter.ToSingle(BitConverter.GetBytes(U32()), 0);
            if (float.IsNaN(v) || float.IsInfinity(v)) { bad = true; return 0; }
            return v;
        }
        double[] Pt() { double x = I32(); return new[] { x, (double)I32() }; }
        string Str(int n)
        {
            if (n < 0 || p + 2 * n > b.Length) { bad = true; return ""; }
            var s = new StringBuilder(n);
            for (int i = 0; i < n; i++) s.Append((char)U16());
            return s.ToString();
        }
        Matrix ReadMatrix()
        {
            int bits = U8();
            var m = new Matrix();
            if ((bits & 1) != 0) m.A = F32();
            if ((bits & 2) != 0) m.B = F32();
            if ((bits & 4) != 0) m.C = F32();
            if ((bits & 8) != 0) m.D = F32();
            if ((bits & 0x10) != 0) m.X = F32();
            if ((bits & 0x20) != 0) m.Y = F32();
            return m;
        }

        // ---------- 记录 ----------
        bool Record(Matrix t, int depth)
        {
            if (!IsStart(b, p) || depth >= 20 || Items.Count > 20000) return false;
            int kind = U16(); uint flags = U32();
            Skip(2);
            if (kind == 0x330f)
            {
                var s = ReadStroke();
                if ((flags & 0x30) != 0) { s.Start = (U16() & 0xff) != 0; s.End = (U16() & 0xff) != 0; }
                var groups = Path();
                if (groups == null) return false;
                Draw(groups, (flags & 0x1000) != 0, s, t, true);
            }
            else if (kind == 0x3e00)
            {
                var g = Seg(false);
                if (g == null) return false;
                Draw(new List<List<Segment>> { new List<Segment> { g } }, false, new Stroke { Col = new byte[] { 0, 0, 0, 0xff }, Lw = SdeDimensions.LineWidth }, t);
            }
            else if (kind == 0x3008)
            {
                if (U16() != 0xb001) return false;
                // 移动、旋转记在外框上；最后的矩阵 EE 不用
                var inner = t.After(ReadMatrix());
                Skip(8 * U16());
                Skip(5 + 8 + 12);
                if ((flags & 0x7000) != 0) Skip(24);
                int count = U16();
                if (bad) return false;
                for (int i = 0; i < count; i++) if (!Step(inner, depth + 1)) return false;
                ReadMatrix();
                Skip(2);
            }
            else
            {
                var g = Seg(false);
                if (g == null) return false;
                var s = ReadStroke();
                if ((kind == 0x320b || kind == 0x3a03) && (flags & 0x30) != 0) { s.Start = (U16() & 0xff) != 0; s.End = (U16() & 0xff) != 0; }
                if (kind == 0x3908)
                {
                    uint bits = U32();
                    if ((bits & 0x20000000) != 0) Skip(2);
                    if ((bits & 0x80000000) != 0) Skip(0x28);
                }
                if (bad) return false;
                Draw(new List<List<Segment>> { new List<Segment> { g } }, false, s, t);
            }
            return !bad;
        }

        Stroke ReadStroke()
        {
            var col = new[] { (byte)U8(), (byte)U8(), (byte)U8(), (byte)U8() };
            // 最后一个字节为 0 的是配色方案里的第几种，方案不在图形里，按黑色画
            if (col[3] == 0 && col[1] != 0) col = new byte[] { 0, 0, 0, 0xff };
            uint dash = U32();
            return new Stroke { Col = col, Lt = (int)(dash & 0xff), Lw = I32() };
        }

        /// 路径里的线段，一组连成一条。EE 另存时的几种写法：1 只有一组，2 只有一段，8 各段共用一个矩阵（写在最后）；0x10 有填充
        List<List<Segment>> Path()
        {
            int bits = U8(), count = (bits & 3) != 0 ? 1 : U16();
            var groups = new List<List<Segment>>();
            for (int i = 0; i < count; i++)
            {
                int n = (bits & 2) != 0 ? 1 : I32();
                if (bad || n < 0 || n > 20000) return null;
                var group = new List<Segment>();
                for (int k = 0; k < n; k++)
                {
                    var s = Seg((bits & 8) != 0);
                    if (s == null) return null;
                    group.Add(s);
                }
                groups.Add(group);
            }
            if ((bits & 8) != 0)
            {
                var m = ReadMatrix();
                foreach (var g in groups) foreach (var s in g) s.M = m;
            }
            if ((bits & 0x10) != 0)
            {
                int kind = U8();
                Skip(1);
                if (kind == 1) Skip(4);
                else if (kind == 2) Skip(10);
                else if (kind == 0x14) { ReadMatrix(); Skip(11); }
                else return null;                          // 渐变、图片填充
            }
            if ((bits & 0x20) != 0) Skip(14);
            return U8() == 0x64 && !bad ? groups : null;
        }

        Segment Seg(bool isShared)
        {
            var s = new Segment { Kind = U16() };
            Action points = () =>
            {
                if (!isShared) s.M = ReadMatrix();
                int n = U16();
                if (p + 8 * n > b.Length) { bad = true; return; }
                for (int i = 0; i < n; i++) s.P.Add(Pt());
            };
            switch (s.Kind)
            {
                case 0x4285: case 0x4701: case 0x4702: case 0x4703: case 0x4704: case 0x4708: case 0x4a8a: case 0x6001: case 0x7001: case 0x7002: points(); break;
                case 0x5001: case 0x5002: case 0x5003: case 0x6007: case 0x6009:
                    // 刻度的高（文字刻度是字体）、一小格、标志；文字刻度再加原点处的数、一大格增加多少
                    points(); s.N = new double[] { U16(), U16() }; s.Flag = U8(); break;
                case 0x600a: case 0x600b:
                    {
                        points();
                        int font = U16(), step = U16();
                        s.Flag = U8();
                        s.N = new double[] { font, step, I32(), I32() };
                        break;
                    }
                case 0x5004: points(); s.Flag = U8() | (isOld ? 0x80 : 0); break;
                case 0x600e:
                    // 四肢直的还是弯的、身高，13 个关节的角度和长度
                    points();
                    s.N = new double[28];
                    s.N[0] = U32(); s.N[1] = I32();
                    for (int i = 0; i < 13; i++) s.N[2 + i] = F32();
                    for (int i = 0; i < 13; i++) s.N[15 + i] = U16();
                    break;
                case 0x8001: case 0x8002: case 0x8003: case 0x8004: case 0x8006: case 0x8007: case 0x8008: case 0x8009:
                case 0x800a: case 0x800b: case 0x800c: case 0x800d: case 0x800f: case 0x8103:
                    points();
                    Skip(2);
                    s.Dimension = ReadDimension(s.Kind);
                    if (s.Dimension == null) return null;
                    switch (s.Kind)
                    {
                        case 0x8003: case 0x8103: s.N = new double[] { U16() }; break;
                        case 0x800f: Skip(2); break;
                        case 0x8004: s.N = new double[] { U8() }; break;
                        case 0x8006: case 0x8007: s.N = new[] { I32(), I32(), I32(), I32(), F32() }; break;
                        case 0x8008: Skip(4); break;
                        case 0x800a: case 0x800d: s.N = new[] { F32(), I32(), I32() }; break;
                        case 0x800b: s.N = new[] { I32(), F32() }; break;
                        case 0x800c: Skip(6); break;
                    }
                    break;
                case 0x410b: case 0x410c: points(); s.N = new double[] { I32(), I32(), U8() }; break;
                case 0x410d: points(); s.N = new double[] { I32(), I32() }; break;
                case 0x4c0e: case 0x480f: points(); s.N = new double[] { U16() }; s.Flag = U8(); break;
                case 0x6005: points(); s.N = new double[] { U16() }; break;
                case 0x6010: points(); s.Flag = U8(); s.N = new double[] { U16() }; break;
                case 0x6002: points(); Skip(5); s.Flag = U16(); break;
                case 0x4281: points(); Skip(5); break;
                case 0x4283: points(); Skip(16); break;
                // 墙的厚、圆角的半径、分段线的高；导管是圆角的半径和粗
                case 0x4488: case 0x4705: case 0x6004: points(); s.N = new double[] { I32() }; break;
                case 0x4489: points(); s.N = new double[] { I32(), I32() }; break;
                case 0x4284: points(); s.N = new[] { F32(), F32(), F32(), F32() }; break;
                case 0x4282: case 0x42c1: case 0x4306: case 0x4307: case 0x5005: case 0x6003:
                    points();
                    s.Flag = I32();
                    s.N = new[] { F32(), F32(), F32() };
                    s.P.Add(Pt());
                    // 条数或间隔，里圈的半径
                    if (s.Kind == 0x5005) s.N = new[] { s.N[0], s.N[1], s.N[2], U8(), F32() };
                    if (s.Kind == 0x6003) s.N = new[] { s.N[0], s.N[1], s.N[2], I32(), F32() };
                    break;
                case 0x4286: case 0x4087:
                    if (!isShared) s.M = ReadMatrix();
                    s.Flag = U8();
                    s.P.Add(Pt());
                    s.N = s.Kind == 0x4087 ? new[] { F32(), I32(), F32(), I32() } : new[] { F32(), I32() };
                    break;
                case 0x600d:
                    {
                        // 正文、上标、下标的字数
                        points();
                        Skip(4);
                        int n = U8() + U8() + U8();
                        Skip(10);
                        s.Text = Str(n);
                        break;
                    }
                case 0xa002:
                    s.Flag = U8();
                    Skip(4);
                    s.P.Add(Pt());
                    s.N = new[] { F32(), F32() };
                    if (!isShared) s.M = ReadMatrix();
                    s.Text = Box();
                    if (s.Text == null) return null;
                    break;
                case 0xa010: case 0xa100:
                    points();
                    Skip(5);
                    if (U16() != 0) return null;
                    Skip(11);
                    break;
                case 0x5006:
                    points();
                    s.Axes = ReadAxes();
                    if (s.Axes == null) return null;
                    break;
                default: return null;
            }
            return bad ? null : s;
        }

        /// 标注的文字：横竖标注和角度标注是一棵树，其余的只有几段文字
        SdeDimensions.Content ReadDimension(int kind)
        {
            var d = new SdeDimensions.Content(); bool isArc = kind == 0x8002;
            if (kind == 0x8001 || isArc)
            {
                d.Angle = F32();
                if (isArc) d.Radius = I32();
                for (int n = U8(); n > 0; n--) { var one = ReadItem(isArc, true, 0); if (one == null) return null; d.Items.Add(one); }
            }
            else for (int n = U8(); n > 0; n--) { var text = Box(); if (text == null) return null; d.Texts.Add(text); }
            return bad ? null : d;
        }

        /// 一项标注。各层的第一项（isMain）后面还有层高和接着往后标的几项
        SdeDimensions.Item ReadItem(bool isArc, bool isMain, int depth)
        {
            if (depth >= 20) return null;
            var one = new SdeDimensions.Item { Text = Box() };
            if (one.Text == null) return null;
            one.Place = Pt();
            one.End = isArc ? new[] { F32(), I32() } : Pt();
            int count = U8();
            if (isArc) one.IsForward = (U8() & 1) != 0;
            for (; count > 0; count--) { var child = ReadItem(isArc, true, depth + 1); if (child == null) return null; one.Children.Add(child); }
            if (isMain)
            {
                one.Level = I32();
                for (int n = U8(); n > 0; n--) { var next = ReadItem(isArc, false, depth + 1); if (next == null) return null; one.Next.Add(next); }
            }
            return bad ? null : one;
        }

        Axes ReadAxes()
        {
            var a = new Axes();
            for (int i = 0; i < 2; i++)
            {
                int flags = U16(); double step = U16();
                Skip(4);
                uint inc = U32(); bool isPi = (flags >> 1 & 7) == 1, isFraction = inc >> 31 == 1;
                // 一格是几：小数，或者写成分数
                long n = isFraction ? inc >> 16 & 0x7fff : inc, d = isFraction ? Math.Max(inc & 0xffff, 1) : 10000;
                if (n == 0) { n = 1; d = 1; }
                long g = n, r = d;
                while (r != 0) { long x = g % r; g = r; r = x; }
                n /= g; d /= g;
                double ratio = (double)n / d, pi = isPi ? Math.PI : 1; string top = isPi ? (n == 1 ? "\\pi" : n + "\\pi") : n.ToString();
                a.Steps[i] = ratio * pi;
                a.Formulas[i] = !isPi && (!isFraction || d == 1) ? "" : d == 1 ? top : "\\frac{" + top + "}{" + d + "}";
                if (i > 0) continue;
                // 间距小于 400 的以 0.25 毫米为单位，π 和分数另外乘上，小数不乘
                a.Unit = (step >= 400 ? step : (step == 0 ? 4000 : step * 100) * pi * (isFraction ? ratio : 1)) / (ratio * pi);
                a.Grid = (flags >> 6 & 3) != 0; a.Ticks = (flags >> 8 & 3) != 0; a.Numbers = (flags >> 4 & 3) != 0;
            }
            Skip(9 * U8());
            Skip(4);
            a.IsFrame = U16() == 39;
            Skip(8 + 6 + 3 + 12 + 4 + 1 + 8 + 2 + 24);
            int bits = U8();
            for (int i = 0; i < 3; i++)
                if ((bits >> i & 1) != 0 && (a.Names[i] = Box()) == null) return null;
            return !bad && a.Unit > 0 && !double.IsInfinity(a.Unit) ? a : null;
        }

        /// 公式框里的字；里面有分式之类时返回 null
        string Box()
        {
            Skip(2);
            int lines = I32();
            if (bad || lines < 0 || lines > 20) return null;
            var sb = new StringBuilder();
            for (int l = 0; l < lines; l++)
            {
                Skip(2);
                int n = I32();
                if (n < 0 || n > 1000) return null;
                string line = Str(n);
                if (bad || line.Any(c => c < 0x20)) return null;
                // 每段同字体的字：个数、字体
                for (int left = n; left > 0;)
                {
                    int run = U16();
                    Skip(2);
                    if (bad || run == 0) return null;
                    left -= run;
                }
                sb.Append(line);
                Skip(2);
            }
            Skip(4);
            return bad ? null : sb.ToString();
        }

        // ---------- 画法 ----------
        static bool Near(double[] a, double[] c) => Math.Abs(a[0] - c[0]) <= 2 && Math.Abs(a[1] - c[1]) <= 2;

        void Add(string kind, Stroke s, params double[][] pts) => Items.Add(new Item { Kind = kind, Line = s, P = pts.ToList() });

        void Draw(List<List<Segment>> groups, bool isClosed, Stroke s, Matrix outer, bool isPath = false)
        {
            var chains = new List<List<double[]>>();
            bool isGrid = isClosed;
            foreach (var group in groups)
            {
                var chain = new List<double[]>(); double[] first = null, last = null; int count = 0;
                if (group.Count != 1 || group[0].Kind != 0x4701 || group[0].P.Count != 2) isGrid = false;
                Action flush = () => { if (chain.Count > 1) chains.Add(chain); chain = new List<double[]>(); };
                foreach (var g in group)
                {
                    var t = outer.After(g.M);
                    if (g.Dimension != null)
                    {
                        var d = SdeDimensions.Of(g.Kind, g.P, g.N, g.Dimension);
                        if (d != null) Dimension(d, t, s);
                        continue;
                    }
                    if (g.Kind == 0x4705)
                    {
                        // 圆角线和别的线段一样接在前一段后面
                        var q = g.P.Select(v => t.Map(v[0], v[1])).ToList();
                        if (last != null && q.Count > 0) q[0] = last;
                        var bent = SdeMarks.Of(g.Kind, q, new[] { g.N[0] * t.Scale }, 0);
                        if (bent == null) continue;
                        flush();
                        Marks(bent, new Matrix(), s, false, true);
                        count += q.Count;
                        first = first ?? q[0];
                        last = q[q.Count - 1];
                        continue;
                    }
                    // 光线放在路径里时就是一条折线，箭头归整条路径管
                    var marks = isPath && g.Kind == 0x5004 ? null : SdeMarks.Of(g.Kind, g.P, g.N, g.Flag);
                    if (marks != null) { Marks(marks, t, s, g.Kind == 0x6002); continue; }
                    var line = Straight(g, t);
                    // 曲线、弧另外记下，这里只管它们的两端
                    var points = line ?? Bent(g, t, s, last);
                    if (points == null || points.Count == 0) continue;
                    count += points.Count;
                    if (line == null) flush();
                    else if (last != null && g.Kind != 0x4281 && g.Kind != 0x4283 && g.Kind != 0x4286 && g.Kind != 0x4087)
                    {
                        // 后一段的起点不算数，EE 直接从前一段的终点画过去
                        if (chain.Count == 0) chain.Add(last);
                        chain.AddRange(points.Skip(1));
                    }
                    else { flush(); chain = new List<double[]>(points); }
                    first = first ?? points[0];
                    last = points[points.Count - 1];
                }
                // 封闭的路径 EE 自动连上最后一条
                if (isClosed && count > 2 && !Near(first, last))
                {
                    if (chain.Count == 0) chain.Add(last);
                    chain.Add(first);
                }
                flush();
            }
            if (chains.Count > 0) Items.Add(new Item { Kind = "lines", Line = s, Chains = chains, Flag = isGrid });
        }

        /// 从 a 到 b 的圆弧，a、b、c 是变形以前的位置。画板上的弧逆时针从起点到终点，翻过面的再反过来
        void Arc(double[] c, double[] a, double[] b, bool isClockwise, Matrix t, Stroke s, bool isSector = false)
        {
            bool isSwapped = isClockwise != (t.Area < 0); double[] from = isSwapped ? b : a, to = isSwapped ? a : b;
            Add("arc", s, t.Map(c[0], c[1]), t.Map(from[0], from[1]), t.Map(to[0], to[1]));
            Items[Items.Count - 1].Flag = isSector;
        }

        /// 尺寸标注：线、弧、圆圈和文字
        void Dimension(SdeDimensions d, Matrix t, Stroke s)
        {
            Func<List<double[]>, List<double[]>> map = l => l.Select(q => t.Map(q[0], q[1])).ToList();
            foreach (var l in d.Strokes)
                Items.Add(new Item { Kind = "lines", Line = new Stroke { Col = s.Col, Lw = s.Lw, Lt = s.Lt, Start = l.Start, End = l.End }, Chains = new List<List<double[]>> { map(l.P) } });
            foreach (var a in d.Arcs)
            {
                Func<double, double[]> at = v => new[] { a.C[0] + a.R * Math.Sin(a.From + v), a.C[1] - a.R * Math.Cos(a.From + v) };
                if (a.Sweep > 2 * Math.PI - 1e-4) Ellipse(a.C[0], a.C[1], a.R, a.R, t, s, false); else Arc(a.C, at(0), at(a.Sweep), true, t, s);
            }
            foreach (var r in d.Rounds) Ellipse(r.C[0], r.C[1], r.Rx, r.Ry, t, s, false);
            foreach (var c in d.Curves) Items.Add(new Item { Kind = "curve", Line = s, P = Sampled(map(c)) });
            foreach (var v in d.Dots) Add("dot", s, t.Map(v[0], v[1]));
            foreach (var l in d.Bars) Items.Add(new Item { Kind = "lines", Line = new Stroke { Col = s.Col, Lw = 3 * s.Lw, Lt = s.Lt }, Chains = new List<List<double[]>> { map(l) } });
            foreach (var l in d.Labels)
            {
                // 画板上的字总是横着写：离斜的、竖的线按字的宽度让开
                var q = t.Map(l.At[0], l.At[1]); double x = t.A * l.Side[0] + t.C * l.Side[1], y = t.B * l.Side[0] + t.D * l.Side[1], k = Math.Sqrt(x * x + y * y);
                if (k > 0) { double away = Math.Abs(x) / k * (SdeDimensions.Width(l.Text) / 2 + 200) + Math.Abs(y) / k * SdeDimensions.Away; q = new[] { q[0] + x / k * away, q[1] + y / k * away }; }
                Items.Add(new Item { Kind = "text", Line = s, Text = l.Text, Flag = true, P = new List<double[]> { q } });
            }
        }

        /// 数轴、刻度、弹簧这类由许多线组成的。isLine：连成一条，两头的箭头要留着
        void Marks(SdeMarks m, Matrix t, Stroke s, bool isGrid, bool isLine = false)
        {
            var plain = new Stroke { Col = s.Col, Lw = s.Lw, Lt = s.Lt };
            Func<List<double[]>, List<double[]>> map = l => l.Select(q => t.Map(q[0], q[1])).ToList();
            foreach (var a in m.Arrows) Items.Add(new Item { Kind = "lines", Line = s, Chains = new List<List<double[]>> { map(a) } });
            if (m.Lines.Count > 0) Items.Add(new Item { Kind = "lines", Line = isLine ? s : plain, Chains = m.Lines.Select(map).ToList(), Flag = isGrid });
            foreach (var a in m.Arcs) Arc(a[0], a[1], a[2], true, t, plain);
            foreach (var c in m.Circles) Ellipse(c[0][0], c[0][1], c[1][0], c[1][0], t, plain, false);
            foreach (var c in m.Curves) Items.Add(new Item { Kind = "curve", Line = plain, P = Sampled(map(c)) });
            // 字的正中比对着的点偏右、偏下一点，靠边对齐的按小五号估宽度
            foreach (var l in m.Labels)
            {
                var q = t.Map(l.At[0], l.At[1]); double half = 300.0 * l.Text.Length;
                Items.Add(new Item { Kind = "text", Line = plain, Text = l.Text, Flag = true, P = new List<double[]> { new[] { q[0] + (l.Align == 0 ? 150 : l.Align == 1 ? half : 300 - half), q[1] + 300 } } });
            }
        }

        /// 三次曲线上取点
        static List<double[]> Sampled(List<double[]> c)
        {
            if (c.Count <= 3 || c.Count % 3 != 1) return c;
            var r = new List<double[]> { c[0] };
            for (int i = 0; i + 1 < c.Count; i += 3)
                for (int k = 1; k <= 12; k++)
                {
                    double v = k / 12.0, u = 1 - v, w0 = u * u * u, w1 = 3 * u * u * v, w2 = 3 * u * v * v, w3 = v * v * v;
                    r.Add(new[] { w0 * c[i][0] + w1 * c[i + 1][0] + w2 * c[i + 2][0] + w3 * c[i + 3][0], w0 * c[i][1] + w1 * c[i + 1][1] + w2 * c[i + 2][1] + w3 * c[i + 3][1] });
                }
            return r;
        }

        /// 由直线组成的线段经过的点
        static List<double[]> Straight(Segment g, Matrix t)
        {
            switch (g.Kind)
            {
                case 0x4701: case 0x4702: case 0x4704: case 0x5004: return g.P.Select(q => t.Map(q[0], q[1])).ToList();
                case 0x4281: case 0x4283:
                    {
                        if (g.P.Count < 2) return new List<double[]>();
                        double[] a = g.P[0], c = g.P[1];
                        return new List<double[]> { t.Map(a[0], a[1]), t.Map(c[0], a[1]), t.Map(c[0], c[1]), t.Map(a[0], c[1]), t.Map(a[0], a[1]) };
                    }
                case 0x4286:
                    {
                        // 个数里起点算了两次
                        int n = g.Flag - 1; var c = g.P[0]; var r = new List<double[]>();
                        if (n <= 2) return r;
                        for (int i = 0; i <= n; i++)
                        {
                            double a = g.N[0] + (double)(i % n) * 2 * Math.PI / n;
                            r.Add(t.Map(c[0] + g.N[1] * Math.Sin(a), c[1] - g.N[1] * Math.Cos(a)));
                        }
                        return r;
                    }
                case 0x4087:
                    {
                        // 角的个数是（记的数 − 1）÷ 2，里外交替
                        int n = (g.Flag - 1) / 2; var c = g.P[0]; var r = new List<double[]>();
                        if (n <= 1) return r;
                        for (int i = 0; i <= 2 * n; i++)
                        {
                            int k = i % (2 * n); double a = g.N[k % 2 * 2] + (double)(k / 2) * 2 * Math.PI / n, d = g.N[k % 2 * 2 + 1];
                            r.Add(t.Map(c[0] + d * Math.Sin(a), c[1] - d * Math.Cos(a)));
                        }
                        return r;
                    }
                case 0x4282: case 0x42c1: case 0x4306: case 0x4307:
                    return g.N[0] > 0 ? null : g.P.Take(g.P.Count - 1).Select(q => t.Map(q[0], q[1])).ToList();
                default: return null;
            }
        }

        /// 圆、弧、曲线、点、文字、坐标轴，直接记下；曲线和弧返回经过的点。from 是同组前一段的终点
        List<double[]> Bent(Segment g, Matrix t, Stroke s, double[] from)
        {
            var q = g.P;
            switch (g.Kind)
            {
                case 0x6001: foreach (var v in q) Add("dot", s, t.Map(v[0], v[1])); break;
                case 0x4284: Ellipse(g.N[1], g.N[2], g.N[0], g.N[0], t, s, true); break;
                case 0x4285:
                    if (q.Count > 1) Ellipse((q[0][0] + q[1][0]) / 2, (q[0][1] + q[1][1]) / 2, Math.Abs(q[1][0] - q[0][0]) / 2, Math.Abs(q[1][1] - q[0][1]) / 2, t, s, false);
                    break;
                case 0x4282: case 0x42c1: case 0x4306: case 0x4307:
                    {
                        var c = q[q.Count - 1]; double r = g.N[0];
                        Func<double, double[]> at = a => new[] { c[0] + r * Math.Sin(a), c[1] - r * Math.Cos(a) };
                        // 角度从正上方顺时针算；标志为 1 时从第一个顺时针画到第二个
                        Arc(c, at(g.N[1]), at(g.N[2]), (g.Flag & 1) != 0, t, s, g.Kind == 0x4282);
                        if (g.Kind == 0x4282) break;
                        return new[] { at(g.N[1]), at((g.N[1] + g.N[2]) / 2), at(g.N[2]) }.Select(v => t.Map(v[0], v[1])).ToList();
                    }
                case 0x6003:
                    {
                        // 同心圆：从外向里，每隔一段一个，画到里圈为止；没画满一格的也补一个。两头的半径哪个大都行
                        var c = q[q.Count - 1]; var n = g.N; bool isFull = Math.Abs(n[2] - n[1]) < 1e-4 || Math.Abs(n[2] - n[1]) > 2 * Math.PI - 1e-4;
                        double big = Math.Max(n[0], n[4]), small = Math.Max(Math.Min(n[0], n[4]), 0), step = Math.Max(n[3], big / 200), gap = big - small;
                        if (!(big > 0) || !(big < 1e9) || !(n[3] > 1)) break;
                        for (int i = 0; i < (int)(gap / step) + 1 + (gap % step > 10 && small > step ? 1 : 0); i++)
                        {
                            double r = big - i * step;
                            if (!(r > 0)) break;
                            if (isFull) { Ellipse(c[0], c[1], r, r, t, s, false); continue; }
                            Func<double, double[]> at = a => new[] { c[0] + r * Math.Sin(a), c[1] - r * Math.Cos(a) };
                            Arc(c, at(n[1]), at(n[2]), (g.Flag & 1) != 0, t, s);
                        }
                        break;
                    }
                case 0x480f:
                    {
                        // 物体表面：经过三点的弧，旁边填充的带子不要
                        if (q.Count < 3) break;
                        var c = SdeMarks.Center(q[0], q[1], q[2]);
                        double[] a = t.Map(q[0][0], q[0][1]), b = t.Map(q[2][0], q[2][1]);
                        if (c == null) { Items.Add(new Item { Kind = "lines", Line = s, Chains = new List<List<double[]>> { new List<double[]> { a, b } } }); break; }
                        Arc(c, q[0], q[2], (q[1][0] - q[0][0]) * (q[2][1] - q[0][1]) - (q[1][1] - q[0][1]) * (q[2][0] - q[0][0]) > 0, t, s);
                        break;
                    }
                case 0x4a8a:
                    {
                        // 半虚椭圆：上半边按图形的线型，下半边总是实线
                        if (q.Count < 2) break;
                        var c = t.Map((q[0][0] + q[1][0]) / 2, (q[0][1] + q[1][1]) / 2); double rx = Math.Abs(q[1][0] - q[0][0]) / 2, ry = Math.Abs(q[1][1] - q[0][1]) / 2;
                        Add("half", s, c, new[] { t.A * rx, t.B * rx }, new[] { -t.C * ry, -t.D * ry });
                        Add("half", new Stroke { Col = s.Col, Lw = s.Lw, Start = s.Start, End = s.End }, c, new[] { t.A * rx, t.B * rx }, new[] { t.C * ry, t.D * ry });
                        break;
                    }
                case 0x4703: case 0x4708:
                    {
                        var c = (g.Kind == 0x4708 ? Smooth(q) : q).Select(v => t.Map(v[0], v[1])).ToList();
                        if (from != null && c.Count > 0) c[0] = from;
                        if (c.Count <= 3 || c.Count % 3 != 1) return c;
                        var r = Sampled(c);
                        Items.Add(new Item { Kind = "curve", Line = s, P = r });
                        return r;
                    }
                case 0x600d:
                    if (q.Count > 0 && g.Text != "") { Add("text", s, t.Map(q[0][0], q[0][1])); Items[Items.Count - 1].Text = g.Text; }
                    break;
                case 0xa002:
                    {
                        if (g.Text == "") break;
                        // 对齐点换成文字的正中，字按五号估大小
                        int code = g.Flag & 0xf; var free = new[] { 0.5, 0, 1, 0 };
                        double[] pin = code == 0xf ? new[] { free[g.Flag >> 4 & 3], free[g.Flag >> 6 & 3] } : code < 9 ? new[] { code % 3 / 2.0, code / 3 / 2.0 } : new double[2], o = new double[2];
                        if (code == 4)
                            for (int i = 0; i < 2; i++)
                                switch (g.Flag >> (4 + 2 * i) & 3)
                                {
                                    case 1: pin[i] = g.N[i]; break;
                                    case 2: pin[i] = 1; o[i] = -g.N[i]; break;
                                    case 3: pin[i] = 0; o[i] = g.N[i]; break;
                                }
                        double width = 740.0 * g.Text.Length;
                        Add("text", s, t.Map(q[0][0] + o[0] + (0.5 - pin[0]) * width, q[0][1] + o[1] + (0.5 - pin[1]) * 1480));
                        Items[Items.Count - 1].Text = g.Text;
                        break;
                    }
                case 0x5006:
                    {
                        if (q.Count != 3) break;
                        var a = g.Axes;
                        for (int i = 0; i < 3; i++) { var v = t.Map(q[i][0], q[i][1]); a.X[i] = v[0]; a.Y[i] = v[1]; }
                        a.Unit *= t.Scale;
                        a.Line = s;
                        Items.Add(new Item { Kind = "axes", Line = s, Axes = a });
                        break;
                    }
            }
            return null;
        }

        void Ellipse(double cx, double cy, double rx, double ry, Matrix t, Stroke s, bool isRound)
        {
            // 变形以后仍是椭圆：两条共轭半径换成长、短半轴
            double ux = t.A * rx, uy = t.B * rx, vx = t.C * ry, vy = t.D * ry; var o = t.Map(cx, cy);
            double angle = 0.5 * Math.Atan2(2 * (ux * vx + uy * vy), ux * ux + uy * uy - vx * vx - vy * vy), i = Math.Cos(angle), j = Math.Sin(angle);
            double lx = ux * i + vx * j, ly = uy * i + vy * j, sx = vx * i - ux * j, sy = vy * i - uy * j;
            double m = Math.Sqrt(lx * lx + ly * ly), n = Math.Sqrt(sx * sx + sy * sy);
            if (!(m > 0)) return;
            if (m - n <= 2)
            {
                Add("circle", s, o);
                Items[Items.Count - 1].R = isRound && t.A == 1 && t.D == 1 ? rx : (m + n) / 2;
                Items[Items.Count - 1].Flag = isRound;
            }
            else
            {
                double f = Math.Sqrt(m * m - n * n) / m;
                Add("ellipse", s, new[] { o[0] - lx * f, o[1] - ly * f }, new[] { o[0] + lx * f, o[1] + ly * f }, new[] { o[0] + lx, o[1] + ly });
            }
        }

        /// 经过各点的平滑曲线，换成三次曲线的控制点
        static List<double[]> Smooth(List<double[]> q)
        {
            if (q.Count <= 2) return q;
            Func<double[], double[], double> length = (a, c) => Math.Sqrt((a[0] - c[0]) * (a[0] - c[0]) + (a[1] - c[1]) * (a[1] - c[1]));
            var r = new List<double[]> { q[0], q[0] };
            for (int i = 1; i + 1 < q.Count; i++)
            {
                double[] a = q[i - 1], m = q[i], c = q[i + 1]; double d1 = length(a, m), d2 = length(m, c), k = 0.5 / Math.Max(d1 + d2, 1);
                r.Add(new[] { m[0] - (c[0] - a[0]) * k * d1, m[1] - (c[1] - a[1]) * k * d1 });
                r.Add(m);
                r.Add(new[] { m[0] + (c[0] - a[0]) * k * d2, m[1] + (c[1] - a[1]) * k * d2 });
            }
            r.Add(q[q.Count - 1]); r.Add(q[q.Count - 1]);
            return r;
        }
    }
}
