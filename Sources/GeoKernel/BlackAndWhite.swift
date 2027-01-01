import Foundation

// 导出成黑白：黑白打印机印不出彩色，会用网点拼成灰，线条就发虚。先换成纯黑再导出，画板上还是彩色。

extension Style {
    fileprivate mutating func blacken() {
        color = RGBA(0, 0, 0, color.a)
        pointOutline = RGBA(0, 0, 0, pointOutline.a)
    }
}

extension Sketch {
    public var inBlack: Sketch {
        var s = self
        for i in s.objects.indices {
            s.objects[i].label.color = nil
            switch s.objects[i].definition {
            case .image(var spec):
                guard let scene = spec.space else { continue }
                spec.space = scene.inBlack
                s.objects[i].definition = .image(spec)
            case .grid(let g) where !g.hasAxes: continue                 // 网格本来就该淡
            case .ink(let k) where k.highlighter: continue
            default: s.objects[i].style.blacken()
            }
        }
        return s
    }
}

extension SpaceScene {
    public var inBlack: SpaceScene {
        var s = self
        for i in s.objects.indices {
            s.objects[i].label.color = nil
            if case .surface = s.objects[i].definition { continue }      // 曲面靠颜色深浅显出起伏
            s.objects[i].style.blacken()
        }
        return s
    }
}
