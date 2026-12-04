import SwiftUI
import AppKit
import GeoKernel

// 自己的取色器。系统取色面板的“光谱”页在拖出右边界时会返回纯白（图像调板取到了图片外面），
// 而且每次回写都会丢掉灰色的色相；这里所有坐标都夹在范围内，色相单独记住。

/// 一行“标题 + 色块”，点色块弹出取色器
struct ColorField: View {
    let title: String
    @Binding var color: RGBA
    let allowsAlpha: Bool
    @State private var open = false

    init(_ title: String, color: Binding<RGBA>, allowsAlpha: Bool = true) {
        self.title = title; _color = color; self.allowsAlpha = allowsAlpha
    }

    var body: some View {
        LabeledContent(title) {
            Button { open = true } label: {
                Swatch(color: color).frame(width: 40, height: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .popover(isPresented: $open, arrowEdge: .leading) { ColorEditor(color: $color, allowsAlpha: allowsAlpha) }
        }
    }
}

/// 色块；半透明时下面垫棋盘格
struct Swatch: View {
    let color: RGBA
    var radius: CGFloat = 4

    var body: some View {
        ZStack {
            if color.a < 1 {
                Canvas { ctx, size in
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                    let n = 5.0
                    for i in 0...Int(size.width / n) {
                        for j in 0...Int(size.height / n) where (i + j) % 2 == 0 {
                            ctx.fill(Path(CGRect(x: Double(i) * n, y: Double(j) * n, width: n, height: n)), with: .color(Color(white: 0.75)))
                        }
                    }
                }
            }
            Color(nsColor: color.nsColor)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.primary.opacity(0.3)))
    }
}

struct ColorEditor: View {
    @Binding var color: RGBA
    var allowsAlpha = true
    @State private var hsv = HSV(h: 0, s: 0, v: 0)
    @State private var hex = ""
    @FocusState private var hexFocused: Bool
    /// 保留屏幕取色器，否则取色途中会被释放
    @State private var sampler = NSColorSampler()

    static let presets = NamedColors.presets

    static let named = NamedColors.all

    var body: some View {
        VStack(spacing: 10) {
            // 饱和度（横）× 亮度（竖）
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Color(nsColor: HSV(h: hsv.h, s: 1, v: 1).rgba(alpha: 1).nsColor)
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                    knob.position(x: hsv.s * g.size.width, y: (1 - hsv.v) * g.size.height)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                    hsv.s = Self.fraction(e.location.x, g.size.width)
                    hsv.v = 1 - Self.fraction(e.location.y, g.size.height)
                    commit()
                })
            }
            .frame(height: 140)
            .accessibilityLabel("饱和度和亮度")

            strip(LinearGradient(colors: (0...6).map { Color(nsColor: HSV(h: Double($0) / 6, s: 1, v: 1).rgba(alpha: 1).nsColor) },
                                 startPoint: .leading, endPoint: .trailing), value: hsv.h) { hsv.h = $0; commit() }
                .accessibilityLabel("色相")
            if allowsAlpha {
                HStack(spacing: 8) {
                    strip(LinearGradient(colors: [Color(nsColor: color.nsColor).opacity(0), Color(nsColor: RGBA(color.r, color.g, color.b).nsColor)],
                                         startPoint: .leading, endPoint: .trailing), value: color.a) { color.a = $0 }
                        .accessibilityLabel("不透明度")
                    Text("\(Int((color.a * 100).rounded()))%").monospacedDigit().font(.caption).frame(width: 36, alignment: .trailing)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 6), count: 8), spacing: 6) {
                ForEach(Self.presets.indices, id: \.self) { i in
                    let c = Self.presets[i]
                    Button { pick(RGBA(c.r, c.g, c.b, color.a)) } label: {
                        Swatch(color: c).frame(width: 22, height: 18)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Text("#").foregroundStyle(.secondary)
                TextField("", text: $hex)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 78)
                    .focused($hexFocused)
                    .onSubmit(applyHex)
                    .onChange(of: hex) { _, _ in if hexFocused { applyHex() } }
                Spacer()
                Button {
                    sampler.show { c in if let c { var r = RGBA(c); if !allowsAlpha { r.a = 1 }; pick(r) } }
                } label: {
                    Image(systemName: "eyedropper")
                }
                .help("从屏幕上取色")
                Swatch(color: color).frame(width: 34, height: 22)
            }
        }
        .padding(12)
        .frame(width: 244)
        .onAppear { sync() }
        .onChange(of: color) { _, _ in sync() }
        .onChange(of: hexFocused) { _, _ in sync() }
    }

    /// 拖动位置换成 0…1，拖出边界时停在边界上
    static func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? min(1, max(0, Double(x / width))) : 0
    }

    private var knob: some View {
        Circle().strokeBorder(.white, lineWidth: 2).background(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 3))
            .frame(width: 14, height: 14)
            .allowsHitTesting(false)
    }

    private func strip(_ fill: LinearGradient, value: Double, set: @escaping (Double) -> Void) -> some View {
        GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.8))
                RoundedRectangle(cornerRadius: 7).fill(fill)
                knob.position(x: 7 + value * (g.size.width - 14), y: g.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                set(Self.fraction(e.location.x - 7, g.size.width - 14))
            })
        }
        .frame(height: 14)
    }

    private func commit() { color = hsv.rgba(alpha: color.a) }

    private func pick(_ c: RGBA) {
        hexFocused = false
        color = c
    }

    /// 外面的颜色变了（撤销、点色块、换选中的对象）：更新滑块。自己刚写出去的颜色不用动
    private func sync() {
        let mine = hsv.rgba(alpha: color.a)
        if abs(mine.r - color.r) + abs(mine.g - color.g) + abs(mine.b - color.b) > 1e-6 { hsv = HSV(color, keep: hsv) }
        if !hexFocused { hex = color.hex }
    }

    private func applyHex() {
        if let c = RGBA(hex: hex, alpha: color.a), c.hex != color.hex { color = c }
    }
}
