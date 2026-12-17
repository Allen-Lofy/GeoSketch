import Testing
import GeoKernel

struct LatexMacrosTests {
    @Test func definitionsAndArguments() {
        let macros = LatexMacros(#"""
            \newcommand{\R}{\mathbb{R}}
            \newcommand{\vv}[1]{\overrightarrow{#1}}
            \def\RR{\R^2}
            \DeclareMathOperator{\sgn}{sgn}
            \newcommand{\pair}[2]{\{#1,#2\}} % 参数可以嵌套
            """#)
        #expect(macros.unrecognizedLines.isEmpty)
        #expect(macros.definitions.count == 5)
        #expect(macros.expand(#"\vv{A_{1}B} \in \RR"#) == #"\overrightarrow{A_{1}B} \in \mathbb{R}^2"#)
        #expect(macros.expand(#"\pair{\sgn(x)}{\vv\R}"#) == #"\{\operatorname{sgn}(x),\overrightarrow{\mathbb{R}}\}"#)
        #expect(macros.expand(#"\Rightarrow \\R \vv"#) == #"\Rightarrow \\R \vv"#)
        #expect(macros.mathLive["vv"]?.args == 1)
        #expect(macros.mathLive["vv"]?.def == #"\overrightarrow{#1}"#)
        #expect(macros.mathLive["R"]?.expand == false)
    }

    @Test func adjacentControlWords() {
        let macros = LatexMacros(#"\def\prefix#1{\alpha#1}"#)
        #expect(macros.expand(#"\prefix{x}+\prefix{\beta}y"#) == #"\alpha x+\alpha\beta y"#)
    }

    @Test func malformedAndUnsupported() {
        let macros = LatexMacros(#"""
            % 注释

            \newcommand{\bad}[1][x]{#1}
            \def\good{\{a\}}
            \newcommand{\bad}{#1}
            \def\bad{{
            \usepackage{amsmath}
            """#)
        #expect(macros.unrecognizedLines == [3, 5, 6, 7])
        #expect(macros.expand(#"\good"#) == #"\{a\}"#)
    }

    @Test func recursiveDefinitions() {
        let macros = LatexMacros(#"""
            \def\a{\b}
            \def\b{\a}
            \def\loop{\loop}
            \def\grow{\grow\grow\grow}
            \def\ok{x}
            """#)
        for command in [#"\a"#, #"\loop"#, #"\grow"#] {
            #expect(macros.expand(command) == command)
        }
        #expect(Set(macros.mathLive.keys) == ["ok"])
    }
}
