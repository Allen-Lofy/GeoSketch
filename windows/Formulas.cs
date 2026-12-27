using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Xml;

namespace GeoSketch
{
    /// 公式：MathJax 排成 SVG，再拆成路径。和网页版 web/site/host.js 的 formula、flatten 同一个做法
    sealed class Formulas
    {
        public sealed class Part
        {
            public double[] M;
            public string D, Text;
            /// 文字的大小；线宽（0 是填充）
            public double Size, Stroke;
            /// \color、\colorbox 指定的颜色；null 用标注的颜色
            public string Color;
            public double[] ClipM, ClipBox;
        }
        public sealed class Formula { public int Id; public double Width, Above, Below; public string Error; public List<Part> Parts; }

        readonly Func<string, string> run;
        readonly List<Formula> all = new List<Formula>();
        readonly Dictionary<string, Formula> index = new Dictionary<string, Formula>();
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        public Formulas(Func<string, string> run) { this.run = run; }
        public void Clear() { all.Clear(); index.Clear(); }
        public List<Part> this[int id] => id >= 0 && id < all.Count ? all[id].Parts : new List<Part>();

        public Formula Get(string tex, bool display)
        {
            var key = (display ? "D" : "T") + tex;
            if (index.TryGetValue(key, out var f)) return f;
            string svg;
            try { svg = run("geoTex(" + Json.Serialize(tex) + "," + (display ? "true" : "false") + ")"); }
            catch (Kernel.Stopped e) { svg = "!" + e.Message; }
            try { f = svg.StartsWith("<") ? Read(svg) : new Formula { Error = svg.TrimStart('!') }; }
            catch (InsufficientExecutionStackException) { f = new Formula { Error = "公式套得太深" }; }
            if (f.Error == "") f.Error = "公式太复杂，排不出来";
            if (f.Error == null) { f.Id = all.Count; all.Add(f); }
            if (index.Count > 4000) index.Clear();
            return index[key] = f;
        }

        /// 导出 SVG 用：以 1/1000 em 为单位、y 向下。字段和网页版一样
        public object[] Parts(int id) => this[id].Select(p => (object)(p.Text != null
            ? new Dictionary<string, object> { ["t"] = p.Text, ["size"] = p.Size, ["m"] = p.M, ["c"] = p.Color }
            : new Dictionary<string, object> { ["d"] = p.D, ["m"] = p.M, ["s"] = p.Stroke, ["c"] = p.Color, ["k"] = p.ClipM == null ? null : new Dictionary<string, object> { ["m"] = p.ClipM, ["box"] = p.ClipBox } })).ToArray();

        static Formula Read(string svg)
        {
            var doc = new XmlDocument { XmlResolver = null, PreserveWhitespace = true };
            doc.LoadXml(svg);
            var root = doc.DocumentElement;
            if (root.SelectSingleNode("//*[@data-mml-node='merror']") is XmlElement bad) return new Formula { Error = bad.GetAttribute("data-mjx-error") is var why && why != "" ? why : "公式有错误" };
            var v = Numbers(root.GetAttribute("viewBox"));
            var f = new Formula { Width = v[2] / 1000, Above = -v[1] / 1000, Below = (v[3] + v[1]) / 1000, Parts = new List<Part>() };
            Walk(root, new[] { 1, 0, 0, 1, -v[0], 0 }, f.Parts, null, null, null, null);
            return f;
        }

        static void Walk(XmlElement e, double[] m, List<Part> to, double[] clipM, double[] clipBox, string fill, string stroke)
        {
            System.Runtime.CompilerServices.RuntimeHelpers.EnsureSufficientExecutionStack();
            foreach (XmlNode node in e.ChildNodes)
            {
                if (!(node is XmlElement c)) continue;
                double num(string k, double d = 0) => double.TryParse(Regex.Match(c.GetAttribute(k), @"^\s*[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?").Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var x) ? x : d;
                string own(string k, string d) { var x = c.GetAttribute(k); return x != "" && x != "currentColor" && x != "none" ? x : d; }
                var t = Mul(m, Transform(c.GetAttribute("transform")));
                string f = own("fill", fill), s = own("stroke", stroke);
                void add(string d, bool line) => to.Add(new Part { M = t, D = d, ClipM = clipM, ClipBox = clipBox, Stroke = line ? num("stroke-width", 70) : 0, Color = line ? s : f });
                var hollow = c.GetAttribute("fill") == "none";
                switch (c.LocalName.ToLowerInvariant())
                {
                    case "g": case "a": Walk(c, t, to, clipM, clipBox, f, s); break;
                    case "svg":
                        var v = Numbers(c.GetAttribute("viewBox"));
                        t = Mul(t, new[] { 1, 0, 0, 1, num("x"), num("y") });
                        if (v.Length == 4)
                        {
                            double w = num("width", v[2]), h = num("height", v[3]);
                            t = Mul(Mul(t, new[] { v[2] != 0 ? w / v[2] : 1, 0, 0, v[3] != 0 ? h / v[3] : 1, 0, 0 }), new[] { 1, 0, 0, 1, -v[0], -v[1] });
                            Walk(c, t, to, t, v, f, s);
                        }
                        else Walk(c, t, to, clipM, clipBox, f, s);
                        break;
                    case "path": if (c.GetAttribute("d") != "") add(c.GetAttribute("d"), hollow); break;
                    case "rect": add(FormattableString.Invariant($"M{num("x"):R} {num("y"):R}H{num("x") + num("width"):R}V{num("y") + num("height"):R}H{num("x"):R}Z"), hollow); break;
                    case "line": add(FormattableString.Invariant($"M{num("x1"):R} {num("y1"):R}L{num("x2"):R} {num("y2"):R}"), true); break;
                    case "text": to.Add(new Part { M = t, Text = c.InnerText, Size = num("font-size", 884), Color = f }); break;
                }
            }
        }

        public static double[] Numbers(string s) => Regex.Split(s.Trim(), @"[\s,]+").Where(x => x != "").Select(x => double.Parse(x, NumberStyles.Float, CultureInfo.InvariantCulture)).ToArray();
        /// 先作用 n，再作用 m
        public static double[] Mul(double[] m, double[] n) => new[] { m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1], m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3], m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5] };
        static double[] Transform(string s)
        {
            var m = new double[] { 1, 0, 0, 1, 0, 0 };
            foreach (Match k in Regex.Matches(s, @"(\w+)\(([^)]*)\)"))
            {
                var v = Numbers(k.Groups[2].Value);
                switch (k.Groups[1].Value)
                {
                    case "translate": m = Mul(m, new[] { 1, 0, 0, 1, v[0], v.Length > 1 ? v[1] : 0 }); break;
                    case "scale": m = Mul(m, new[] { v[0], 0, 0, v.Length > 1 ? v[1] : v[0], 0, 0 }); break;
                    case "matrix": m = Mul(m, v); break;
                    case "rotate": var a = v[0] * Math.PI / 180; m = Mul(m, new[] { Math.Cos(a), Math.Sin(a), -Math.Sin(a), Math.Cos(a), 0, 0 }); break;
                }
            }
            return m;
        }
    }
}
