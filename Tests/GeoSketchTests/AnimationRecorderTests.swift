import Foundation
import Testing
import AVFoundation
import GeoKernel
@testable import GeoSketch

/// 录 MP4
@MainActor struct AnimationRecorderTests {
    @Test func recordsAnMP4OfTheRightLength() async throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = pointOnCircle(c, 0) [anim]
        s = segment(O, P)
        """))
        s.view = ViewState(center: .zero, scale: 50)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        var o = AnimationRecorder.Options()
        o.fps = 20; o.seconds = 1.5; o.scale = 1
        let r = try await AnimationRecorder.record(s, size: CGSize(width: 321, height: 240), to: url, options: o)
        #expect(r.frames == 30 && r.pixels == CGSize(width: 322, height: 240))
        let asset = AVURLAsset(url: url)
        let d = try await asset.load(.duration)
        #expect(abs(d.seconds - 1.5) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 322, height: 240))
    }

    /// 播放一遍的时长：半径 2（屏幕上 100 点）的圆，中速每秒约 100 点，一圈约 2π 秒
    @Test func naturalDurationIsOneTurn() throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = pointOnCircle(c, 0) [anim]
        """))
        s.view = ViewState(center: .zero, scale: 50)
        let t = AnimationRecorder.naturalDuration(s, size: CGSize(width: 400, height: 300), options: AnimationRecorder.Options())
        #expect(abs(t - 2 * .pi) < 0.2)
        // 没有加进控制台的：所有能动的都算
        #expect(AnimationRecorder.defaultObjects(Sketch(objects: try ConstructionScript.parse("k = slider(0, 0, 1, 0, 0, 0)"))).count == 1)
    }
}

/// 刻度间距的精确写法
@MainActor struct AxisStepTests {
    @Test func labels() throws {
        // 只有数值时也认得出常见的
        let h = try #require(AxisStep.of(.pi / 2, ""))
        #expect([1, 2, 3, -4].map(h.latex) == ["\\frac{\\pi}{2}", "\\pi", "\\frac{3\\pi}{2}", "-2\\pi"])
        #expect(h.text == "π/2")
        #expect(AxisStep.of(3 * .pi / 4, "")?.script == "3*pi/4")
        #expect(AxisStep.of(M_E, "")?.latex(3) == "3e")
        #expect(AxisStep.of(1.0 / 7, "")?.latex(-7) == "-1")
        #expect(AxisStep.of(2.0.squareRoot(), "")?.text == "\\sqrt{2}")
        #expect(AxisStep.of(113.0 / 335, "113/335")?.latex(5) == "\\frac{113}{67}")
        // 写得完的小数、碰巧接近的数都照常写
        for v in [1, 0.5, 0.25, 0.125, 0.03125, 2, 3.14, 3.1416, 2.718, 0.3333, 1.4142] { #expect(AxisStep.of(v, "") == nil) }
    }

    @Test(arguments: ["tickStep=pi/2", "piTicks=true"]) func scriptUsesPi(_ kw: String) throws {
        let objs = try ConstructionScript.parse("ax = axes(\(kw))")
        guard case .axes(let spec) = objs[0].definition else { Issue.record(); return }
        #expect(spec.tickStep == .pi / 2 && spec.yTickStep == 0)
        #expect(ConstructionScript.export(objs).contains("tickStep=pi/2"))
        let vp = Viewport(ViewState(center: Vec2(3, 0), scale: 50), size: CGSize(width: 800, height: 400))
        let plan = try #require(AxesPlan.make(spec, style: objs[0].style, viewport: vp))
        #expect(plan.texts.contains { $0.latex == "\\frac{3\\pi}{2}" })
        #expect(plan.texts.filter { $0.latex == "2" }.count <= 1)   // 横轴不再标 1、2、3（纵轴照旧可能有一个）
    }

    /// tickStep=1 两根轴都用；导出再读回来不变
    @Test func scriptRoundTrip() throws {
        for (kw, x, y) in [("tickStep=1", 1.0, 1.0), ("tickStep=1, yTickStep=0", 1, 0), ("tickStep=e, yTickStep=1/3", M_E, 1.0 / 3), ("yTickStep=sqrt(2)/2", 0, 2.0.squareRoot() / 2), ("tickStep=3*pi/4", 3 * .pi / 4, 0)] {
            let objs = try ConstructionScript.parse("ax = axes(\(kw))")
            for o in [objs[0], try ConstructionScript.parse(ConstructionScript.export(objs))[0]] {
                guard case .axes(let s) = o.definition else { Issue.record(); return }
                #expect(abs(s.tickStep - x) < 1e-12 && abs(s.yTickStep - y) < 1e-12, "\(kw)")
            }
        }
    }
}

/// 话里夹的公式：切分规则
struct MathMarkupTests {
    @Test func split() {
        #expect(MathMarkup.split("设 $x^2$，则\\(y\\)。") == [.text("设 "), .math("x^2", display: false), .text("，则"), .math("y", display: false), .text("。")])
        #expect(MathMarkup.split("得$$\\frac{1}{2}$$好") == [.text("得"), .math("\\frac{1}{2}", display: true), .text("好")])
        for s in ["一支 $5，两支 $9", "$ x $", "还没写完 $x^2", "`$x$` 是代码"] { #expect(MathMarkup.split(s) == [.text(s)]) }
        #expect(MathMarkup.split("\\$5") == [.text("$5")])
        #expect(MathMarkup.plain("$x$ 轴") == "x 轴")
    }
}

/// 对话里播放视频用 AVPlayerView：AVKit 必须链接进来，否则显示视频时直接崩溃
struct AVKitLinkTests {
    @Test func avPlayerViewIsAvailable() {
        #expect(NSClassFromString("AVPlayerView") != nil)
    }
}
