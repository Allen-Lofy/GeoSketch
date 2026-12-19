import Foundation

/// 曲线输入的符号键：显示文字、插入的模板（# 是光标 / 选中文字的位置）、说明
enum MathKeys {
    static let integralExample = #"\int_{0}^{x}t\,\mathrm{d}t"#
    typealias Key = (label: String, template: String, help: String)

    static func rows(_ variable: String) -> [[Key]] {
        [
            [(variable, variable == "θ" ? #"\theta "# : variable, "变量"), ("π", #"\pi "#, #"\pi"#), ("e", "e", "自然常数"),
             ("( )", "(#)", "括号（先选中一段再点会把它括起来）"), ("|x|", "|#|", "绝对值")],
            [("x²", "^{2}", "平方（选中一段再点：整体平方）"), ("xⁿ", "^{#}", "乘方"), ("√", #"\sqrt{#}"#, #"\sqrt{x}"#),
             ("∛", #"\sqrt[3]{#}"#, #"\sqrt[3]{x}，其他次数改方括号里的数"#), ("a/b", #"\frac{#}{}"#, #"\frac{a}{b}（选中一段再点：它作分子）"#)],
            [("sin", #"\sin(#)"#, ""), ("cos", #"\cos(#)"#, ""), ("tan", #"\tan(#)"#, ""),
             ("ln", #"\ln(#)"#, "自然对数"), ("eˣ", "e^{#}", "e 的幂")],
            [("arcsin", #"\arcsin(#)"#, ""), ("arccos", #"\arccos(#)"#, ""), ("arctan", #"\arctan(#)"#, ""),
             ("logₐ", #"\log_{#}()"#, #"\log_{a}(x)；不写底数 \log x 是以 10 为底"#), ("·", #"\cdot "#, "乘号")],
            [("⌊x⌋", #"\lfloor #\rfloor "#, "向下取整（不超过 x 的最大整数）"), ("⌈x⌉", #"\lceil #\rceil "#, "向上取整"),
             ("{x}", #"\{#\}"#, "小数部分 x − ⌊x⌋"), ("sgn", #"\operatorname{sgn}(#)"#, "符号函数"),
             ("mod", #" \bmod "#, #"取模：x \bmod 3"#)],
        ]
    }
}

/// 曲线面板里的示例（Mac、网页共用）
enum CurveInputExamples {
    static let implicit = "x^{2}+y^{2}=4"
    static let implicitPolar = #"r^{2}=4\cos(2\theta)"#
}

/// 标注编辑器里的常用片段
enum LabelSnippets {
    static let all: [(String, String)] = [
        ("∠", "\\angle "), ("△", "\\triangle "), ("°", "^\\circ"), ("⊥", "\\perp "),
        ("∥", "\\parallel "), ("≅", "\\cong "), ("∽", "\\sim "), ("AB̄", "\\overline{AB}"),
        ("AB⃗", "\\vec{AB}"), ("a/b", "\\frac{a}{b}"), ("√", "\\sqrt{x}"), ("x²", "^{2}"),
        ("xᵢ", "_{1}"), ("α", "\\alpha"), ("β", "\\beta"), ("θ", "\\theta"),
        ("π", "\\pi"), ("±", "\\pm "), ("≤", "\\le "), ("文字", "\\text{文字}"),
        ("长度值", "{{len(A,B)}}"), ("角度值", "{{angle(A,B,C)}}^\\circ"), ("面积值", "{{area(poly1)}}"),
        ("坐标", "({{x(A)}},{{y(A)}})"), ("空间长度", "{{len3d(A,C_1)}}"), ("滑块值", "{{a}}"),
    ]
}
