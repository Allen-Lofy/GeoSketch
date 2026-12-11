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

/// 横轴按 π 标刻度、滑块显示自己的标注
@MainActor struct PiTicksTests {
    @Test func labels() {
        let h = Double.pi / 2
        #expect(AxesLayout.piLabel(1, step: h) == "\\frac{\\pi}{2}")
        #expect(AxesLayout.piLabel(2, step: h) == "\\pi")
        #expect(AxesLayout.piLabel(3, step: h) == "\\frac{3\\pi}{2}")
        #expect(AxesLayout.piLabel(-4, step: h) == "-2\\pi")
        #expect(AxesLayout.piLabel(3, step: .pi) == "3\\pi")
        #expect(AxesLayout.piStep(scale: 50) == h)         // π/2 ≈ 78 点
        #expect(AxesLayout.piStep(scale: 10) == 2 * .pi)   // 太挤就放宽
    }

    @Test func axesPlanUsesPiAndScriptKeepsIt() throws {
        let objs = try ConstructionScript.parse("ax = axes(piTicks=true)")
        guard case .axes(let spec) = objs[0].definition else { Issue.record(); return }
        #expect(spec.xPiTicks)
        #expect(ConstructionScript.export(objs).contains("piTicks=true"))
        let vp = Viewport(ViewState(center: Vec2(3, 0), scale: 50), size: CGSize(width: 800, height: 400))
        let plan = try #require(AxesPlan.make(spec, style: objs[0].style, viewport: vp))
        #expect(plan.texts.contains { $0.latex == "\\frac{3\\pi}{2}" })
        #expect(plan.texts.filter { $0.latex == "2" }.count <= 1)   // 横轴不再标 1、2、3（纵轴照旧可能有一个）
    }
}

/// 对话里播放视频用 AVPlayerView：AVKit 必须链接进来，否则显示视频时直接崩溃
struct AVKitLinkTests {
    @Test func avPlayerViewIsAvailable() {
        #expect(NSClassFromString("AVPlayerView") != nil)
    }
}
