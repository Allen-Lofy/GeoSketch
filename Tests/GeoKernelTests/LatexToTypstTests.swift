import Testing
@testable import GeoKernel

struct LatexToTypstTests {
    private func t(_ s: String) -> String { LatexToTypst.convert(s).typst }

    @Test func common() {
        #expect(t("A") == "A")
        #expect(t("AB") == "A B")
        #expect(t("A_1") == "A_1")
        #expect(t("A'") == "A'")
        #expect(t("x^2+y^2=r^2") == "x^2+y^2=r^2")
        #expect(t("\\frac{1}{2}") == "frac(1, 2)")
        #expect(t("\\sqrt{3}") == "sqrt(3)")
        #expect(t("\\sqrt[3]{x}") == "root(3, x)")
        #expect(t("60^\\circ") == "60^degree")
        #expect(t("\\angle ABC") == "angle A B C")
        #expect(t("S_{\\triangle ABC}") == "S_(triangle A B C)")
        #expect(t("\\overline{AB}") == "overline(A B)")
        #expect(t("\\overrightarrow{AB}") == "arrow(A B)")
        #expect(t("y=\\sin x") == "y=sin x")
        #expect(t("\\alpha+\\beta") == "alpha+beta")
        #expect(t("a/b") == "a\\/b")
        #expect(t("x_{n+1}") == "x_(n+1)")
        #expect(t("\\left(\\frac{a}{b}\\right)") == "(frac(a, b))")
        #expect(t("\\text{中点}") == "\"中点\"")
        #expect(t("|AB|=2\\sqrt{2}") == "|A B|=2 sqrt(2)")
    }

    @Test func unknownCommandsAreReported() {
        let r = LatexToTypst.convert("\\mycmd{x}+\\foo")
        #expect(r.unknown == ["mycmd", "foo"])
    }
}
