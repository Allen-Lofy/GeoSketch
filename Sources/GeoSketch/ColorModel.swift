import Foundation
import GeoKernel

/// 色相 / 饱和度 / 亮度，都在 0…1
struct HSV: Equatable {
    var h: Double, s: Double, v: Double

    init(h: Double, s: Double, v: Double) { self.h = h; self.s = s; self.v = v }

    /// 灰色没有色相、黑色没有饱和度：沿用 keep 里的，避免拖动时滑块跳回 0
    init(_ c: RGBA, keep: HSV? = nil) {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
        v = mx
        s = mx > 0 ? d / mx : (keep?.s ?? 0)
        if d < 1e-9 {
            h = keep?.h ?? 0
        } else {
            var k: Double
            if mx == c.r { k = (c.g - c.b) / d } else if mx == c.g { k = (c.b - c.r) / d + 2 } else { k = (c.r - c.g) / d + 4 }
            k /= 6
            if k < 0 { k += 1 }
            // 0 和 1 是同一个红色：原来在最右端就留在最右端
            h = (k == 0 && keep?.h == 1) ? 1 : k
        }
    }

    func rgba(alpha: Double) -> RGBA {
        let h6 = (h >= 1 ? 0 : max(0, h)) * 6, i = Int(h6), f = h6 - Double(i)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch i {
        case 0: return RGBA(v, t, p, alpha)
        case 1: return RGBA(q, v, p, alpha)
        case 2: return RGBA(p, v, t, alpha)
        case 3: return RGBA(p, q, v, alpha)
        case 4: return RGBA(t, p, v, alpha)
        default: return RGBA(v, p, q, alpha)
        }
    }
}

extension RGBA {
    var hex: String {
        func byte(_ x: Double) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// 读 “#RRGGBB”“RRGGBB”“RGB”；透明度用 alpha
    init?(hex: String, alpha: Double = 1) {
        var t = hex.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, t.allSatisfy({ $0.isASCII && $0.isHexDigit }), let n = Int(t, radix: 16) else { return nil }
        self.init(Double(n >> 16 & 255) / 255, Double(n >> 8 & 255) / 255, Double(n & 255) / 255, alpha)
    }
}

/// 常用颜色
enum NamedColors {
    /// 取色器里的色块
    static let presets: [RGBA] = [
        .ink, .blue, .red, RGBA(0.15, 0.6, 0.3), RGBA(0.9, 0.45, 0.1), RGBA(0.55, 0.25, 0.75), .brown, .gray,
        RGBA(0, 0, 0), RGBA(0.4, 0.4, 0.4), RGBA(0.7, 0.7, 0.7), RGBA(1, 1, 1),
        RGBA(0.0, 0.55, 0.65), RGBA(0.95, 0.35, 0.55), RGBA(0.95, 0.75, 0.1), RGBA(0.45, 0.7, 0.95),
    ]
    /// 右键菜单里的颜色
    static let all: [(String, RGBA)] = [
        ("墨色", .ink), ("黑", RGBA(0, 0, 0)), ("灰", .gray), ("蓝", .blue), ("红", .red), ("绿", RGBA(0.15, 0.6, 0.3)),
        ("橙", RGBA(0.9, 0.45, 0.1)), ("紫", RGBA(0.55, 0.25, 0.75)), ("棕", .brown), ("青", RGBA(0.0, 0.55, 0.65)),
        ("粉", RGBA(0.95, 0.35, 0.55)), ("白", .white),
    ]
}
