import AppKit

/// SVGSurface 里和平台有关的几样（网页版在 web/Sources/GeoWeb/Platform.swift）
extension SVGSurface {
    static func rgba(_ c: CGColor) -> (Double, Double, Double, Double) {
        let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? c
        let v = (s.components ?? [0, 0, 0, 1]).map(Double.init)
        switch v.count {
        case 2: return (v[0], v[0], v[0], v[1])           // 灰度
        case 4...: return (v[0], v[1], v[2], v[3])
        default: return (0, 0, 0, 1)
        }
    }

    static func segments(of p: CGPath) -> [PathSegment] {
        var out: [PathSegment] = []
        p.applyWithBlock { e in
            let pts = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out.append(.move(pts[0]))
            case .addLineToPoint: out.append(.line(pts[0]))
            case .addQuadCurveToPoint: out.append(.quad(pts[0], pts[1]))
            case .addCurveToPoint: out.append(.curve(pts[0], pts[1], pts[2]))
            case .closeSubpath: out.append(.close)
            @unknown default: break
            }
        }
        return out
    }

    static func imageURL(_ image: CGImage) -> String? {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        return "data:image/png;base64," + data.base64EncodedString()
    }
}

extension DrawingSurface {
    /// 是 Core Graphics 的画布时返回它（CGContext 是 CF 类型，不能用 as? 判断）
    var cgContext: CGContext? {
        let o = self as AnyObject
        return CFGetTypeID(o) == CGContext.typeID ? unsafeBitCast(o, to: CGContext.self) : nil
    }
}
