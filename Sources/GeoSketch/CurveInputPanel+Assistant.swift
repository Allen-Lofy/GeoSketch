import SwiftUI
import AppKit
import GeoKernel

extension CurveInputPanel {
    // MARK: 可视化模式右侧助手栏（常用预设、缺少参数、函数性质）

    private var presetMode: CurvePresetMode? {
        switch mode {
        case .graph: return .graph
        case .parametric: return .parametric
        case .polar: return .polar
        case .implicit: return .implicit
        case .conic, .piecewise, .sequence: return nil
        }
    }

    var currentExpressions: [String] {
        switch mode {
        case .graph: return [graphExpr, minText, maxText]
        case .parametric: return [xExpr, yExpr, minText, maxText]
        case .polar: return [rExpr, minText, maxText]
        case .implicit: return implicitExpr.split(separator: "=").map(String.init)
        case .conic: return conicKind == .parabola ? [aText, hText, kText] : [aText, bText, hText, kText]
        case .piecewise: return pieces.flatMap { [$0.expr, $0.lo, $0.hi] } + period.expressions
        case .sequence:
            var list = [seqMode == .explicit ? seqExplicitExpr : seqRecursiveExpr, seqCount]
            if seqMode == .recursive { list.append(seqFirst) }
            if seqShowLimit { list += [seqLimit, seqEps] }
            return list
        }
    }

    private var independentVariables: Set<String> {
        switch mode {
        case .graph, .piecewise: return ["x"]
        case .parametric: return ["t"]
        case .polar: return ["theta", "θ", "t"]
        case .implicit: return implicitPolar ? ["r", "theta", "θ"] : ["x", "y"]
        case .conic: return []
        case .sequence: return seqMode == .explicit ? ["n"] : ["n", "a"]
        }
    }

    var missingParams: [String] {
        let existingVars = Set(variables.keys)
        let existingObjs = Set(editor.sketch.objects.map(\.name))
        if mode == .sequence {
            return currentSequenceSpec.missingParameters(
                name: currentSequenceName,
                existingVariables: existingVars,
                existingObjectNames: existingObjs
            )
        }
        if mode == .implicit { return implicitMissing }
        return CurveAssistant.missingParameters(
            expressions: currentExpressions,
            independentVariables: independentVariables,
            existingVariables: existingVars,
            existingObjectNames: existingObjs
        )
    }

    /// 隐函数里还没有滑块的字母
    var implicitMissing: [String] {
        ImplicitGeom.freeVariables(implicitExpr, polar: implicitPolar, known: Set(variables.keys)).subtracting(variables.keys).sorted()
    }

    /// 换坐标：还是示例时跟着换成另一种坐标的示例
    func setImplicitPolar(_ polar: Bool) {
        guard polar != implicitPolar else { return }
        if implicitExpr == (implicitPolar ? CurveInputExamples.implicitPolar : CurveInputExamples.implicit) {
            implicitExpr = polar ? CurveInputExamples.implicitPolar : CurveInputExamples.implicit
        }
        implicitPolar = polar
    }

    var variablesKey: String {
        variables.keys.sorted().map { "\($0)=\(variables[$0] ?? 0)" }.joined(separator: ";")
    }

    private var visibleXRange: ClosedRange<Double> {
        let vp = editor.viewport
        let lo = min(vp.worldMin.x, vp.worldMax.x)
        let hi = max(vp.worldMin.x, vp.worldMax.x)
        return hi > lo ? lo...hi : -10...10
    }

    var propertiesKey: String {
        // 拖动时先不算（要取上万个点），松手再算；这时显示的旧数值变淡
        if editor.isDragging, cachedProps != nil { return cachedPropsKey }
        guard visual, mode == .graph, error == nil else { return "" }
        let r = visibleXRange
        let loStr = String(format: "%.2f", r.lowerBound)
        let hiStr = String(format: "%.2f", r.upperBound)
        return [expr, minText, maxText, variablesKey, loStr, hiStr].joined(separator: "\u{1}")
    }

    func refreshProperties() {
        let key = propertiesKey
        guard !key.isEmpty else {
            cachedPropsKey = ""
            cachedProps = nil
            return
        }
        guard key != cachedPropsKey else { return }
        cachedPropsKey = key
        cachedProps = CurveAssistant.properties(
            expr: graphExpr,
            xMin: number(minText) ?? nil,
            xMax: number(maxText) ?? nil,
            visibleX: visibleXRange,
            variables: variables,
            limit: 3
        )
    }

    private func applyPreset(_ preset: CurvePreset) {
        candidates = [:]
        switch preset.mode {
        case .graph:
            expr = preset.primary
            minText = preset.minText
            maxText = preset.maxText
        case .parametric:
            xExpr = preset.primary
            yExpr = preset.secondary ?? "0"
            minText = preset.minText
            maxText = preset.maxText
        case .polar:
            rExpr = preset.primary
            minText = preset.minText
            maxText = preset.maxText
        case .implicit:
            implicitPolar = preset.isPolar
            implicitExpr = preset.primary
        }
        push()
        refreshProperties()
    }

    func createSliders(_ names: [String]) {
        let created = editor.insertParameterSliders(names, expressions: currentExpressions)
        if !created.isEmpty {
            push()
            refreshProperties()
        }
    }

    var assistantSidebar: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 9) {
                if mode == .sequence { sequenceSidebar }
                if let pMode = presetMode {
                    presetsSection(CurvePreset.presets(for: pMode).filter { pMode != .implicit || $0.isPolar == implicitPolar })
                }
                if !missingParams.isEmpty {
                    parametersSection(missingParams)
                }
                if mode == .graph, error == nil, let props = cachedProps {
                    propertiesSection(props).opacity(editor.isDragging ? 0.4 : 1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func sequencePreviewSection(_ seq: SequenceGeom) -> some View {
        let sums = seq.showPartialSums && seq.plotStyle != .cobweb
        let items = seq.previewItems(limit: sums ? 4 : 6, decimals: 4)
        let sym = SequenceSpec.baseSymbol(currentSequenceName)
        return VStack(alignment: .leading, spacing: 4) {
            Text("前几项")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            if items.isEmpty {
                Text("暂无有效项").font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: sums ? 2 : 3), alignment: .leading, spacing: 3) {
                    ForEach(items, id: \.n) { item in
                        Text("\(sym)\(subscriptDigits(item.n)) = \(item.value)")
                        if sums { Text("S\(subscriptDigits(item.n)) = \(item.sum)").foregroundStyle(.secondary) }
                    }
                }
                .font(.caption)
                .monospacedDigit()
            }
            if let band = seq.limitBand {
                Text(band.n0.map { "极限带：N₀ = \($0)" } ?? "前 N 项里还没有全部落进带子")
                    .font(.caption)
                    .foregroundStyle(band.n0 == nil ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = seq.truncationNotice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func presetsSection(_ presets: [CurvePreset]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("常用")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(presets) { preset in
                    Button {
                        applyPreset(preset)
                    } label: {
                        VStack(spacing: 2) {
                            CurvePresetThumbnail(preset: preset)
                                .frame(width: 40, height: 28)
                            Text(preset.name)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MathKeypad.KeyStyle())
                    .focusable(false)
                    .help("\(preset.name)：\(preset.displayExpression)")
                }
            }
        }
    }

    private func parametersSection(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("参数")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if names.count > 1 {
                    Button("全部创建") {
                        createSliders(names)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .focusable(false)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 5)], alignment: .leading, spacing: 5) {
                ForEach(names, id: \.self) { name in
                    Button {
                        createSliders([name])
                    } label: {
                        Text("创建滑块 \(name)")
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MathKeypad.KeyStyle())
                    .focusable(false)
                    .help("在画板左上角新建滑块 \(name)（范围 -5～5，初值 1；选中它可以在属性里改范围和步长）")
                }
            }
        }
    }

    private func propertiesSection(_ props: CurveProperties) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("性质")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                propertyRow("零点", props.zerosText)
                propertyRow("极值", props.extremaText)
                propertyRow("y 轴交点", props.yInterceptText)
            }
            .font(.caption)
            .monospacedDigit()
        }
    }

    private func propertyRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(value)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 预设曲线缩略图

/// 在固定范围内采样并绘制单个预设的小缩略图（40×28pt）
private struct CurvePresetThumbnail: View {
    let preset: CurvePreset

    @MainActor
    private static var polylineCache: [String: [[Vec2]]] = [:]

    private var polylines: [[Vec2]] {
        if let cached = Self.polylineCache[preset.id] { return cached }
        let sampled = preset.samplePolylines(samples: preset.mode == .graph ? 64 : 110)
        Self.polylineCache[preset.id] = sampled
        return sampled
    }

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 3, dy: 2.5)
            let mapping = coordinateMapping(in: rect)
            ZStack {
                // 淡色坐标轴参考线
                Path { path in
                    if let x0 = mapping.mapX(0), x0 >= rect.minX, x0 <= rect.maxX {
                        path.move(to: CGPoint(x: x0, y: rect.minY))
                        path.addLine(to: CGPoint(x: x0, y: rect.maxY))
                    }
                    if let y0 = mapping.mapY(0), y0 >= rect.minY, y0 <= rect.maxY {
                        path.move(to: CGPoint(x: rect.minX, y: y0))
                        path.addLine(to: CGPoint(x: rect.maxX, y: y0))
                    }
                }
                .stroke(Color.secondary.opacity(0.24), lineWidth: 0.7)

                // 曲线本体
                Path { path in
                    for line in polylines where line.count >= 2 {
                        var started = false
                        for pt in line {
                            guard let x = mapping.mapX(pt.x), let y = mapping.mapY(pt.y) else { continue }
                            let p = CGPoint(x: x, y: y)
                            if !started {
                                path.move(to: p)
                                started = true
                            } else {
                                path.addLine(to: p)
                            }
                        }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
            }
            .clipped()
        }
    }

    private struct Mapping {
        let mapX: (Double) -> CGFloat?
        let mapY: (Double) -> CGFloat?
    }

    private func coordinateMapping(in rect: CGRect) -> Mapping {
        guard rect.width > 1, rect.height > 1 else {
            return Mapping(mapX: { _ in nil }, mapY: { _ in nil })
        }
        if preset.mode == .graph, let yLo = preset.yMin, let yHi = preset.yMax, yHi > yLo {
            let xLo = preset.sampleMin, xHi = preset.sampleMax
            let xSpan = max(1e-9, xHi - xLo)
            let ySpan = yHi - yLo
            return Mapping(
                mapX: { x in rect.minX + CGFloat((x - xLo) / xSpan) * rect.width },
                mapY: { y in rect.maxY - CGFloat((y - yLo) / ySpan) * rect.height }
            )
        }
        let all = polylines.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else {
            return Mapping(mapX: { _ in nil }, mapY: { _ in nil })
        }
        let w = max(1e-6, maxX - minX)
        let h = max(1e-6, maxY - minY)
        let scale = min(Double(rect.width) / w, Double(rect.height) / h)
        let cx = (minX + maxX) / 2
        let cy = (minY + maxY) / 2
        let midX = Double(rect.midX)
        let midY = Double(rect.midY)
        return Mapping(
            mapX: { x in CGFloat(midX + (x - cx) * scale) },
            mapY: { y in CGFloat(midY - (y - cy) * scale) }
        )
    }
}
