import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

struct FeedbackTests {
    @Test func bodyContainsOnlyWhatWasChosen() {
        var f = Feedback.Form(text: "拖动后交点跳了\n第二行", contact: "", version: true, system: false, script: true, screenshot: false)
        let b = Feedback.body(f, version: "0.3.5", system: "macOS", script: "A = (0, 0)", screenshotNote: "粘贴")
        #expect(b.contains("拖动后交点跳了") && b.contains("0.3.5") && !b.contains("macOS") && b.contains("A = (0, 0)") && !b.contains("截图"))
        #expect(Feedback.title(f) == "拖动后交点跳了")
        f.text = ""
        #expect(Feedback.title(f) == "问题反馈")
    }

    @Test func urlIsEncodedAndShortEnough() throws {
        let long = (0..<3000).map { "P\($0) = (\($0), 0)" }.joined(separator: "\n")
        let f = Feedback.Form(text: "很长的图 & 特殊字符 #?", contact: "a@b.c", version: true, system: true, script: true, screenshot: true)
        let url = try #require(Feedback.url(f, version: "0.3.5", system: "macOS 15", script: long, screenshotNote: "粘贴"))
        let s = url.absoluteString
        #expect(s.hasPrefix(Feedback.newIssue + "?title="))
        #expect(s.count < Feedback.maxEncoded + 600)
        let body = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value)
        #expect(body.contains("很长的图 & 特殊字符 #?") && body.contains("太长，只放了前"))
    }
}
