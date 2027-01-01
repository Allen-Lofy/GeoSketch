import Foundation

// 宽松解码：缺失的字段使用默认值，保证以后加字段时旧文件 / 旧模板仍能打开。

extension GeoObject {
    enum CodingKeys: String, CodingKey { case id, name, definition, style, label, hidden, locked, animation, showWhen, imageOwner, polygonInfo, typed }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = plainPrimes(try c.decode(String.self, forKey: .name))
        definition = try c.decode(Definition.self, forKey: .definition)
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? Style.default(for: definition)
        label = try c.decodeIfPresent(LabelSpec.self, forKey: .label) ?? LabelSpec()
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        animation = try? c.decodeIfPresent(AnimationSpec.self, forKey: .animation)
        polygonInfo = try? c.decodeIfPresent(PolygonInfo.self, forKey: .polygonInfo)
        imageOwner = try? c.decodeIfPresent(UUID.self, forKey: .imageOwner)
        typed = try? c.decodeIfPresent(String.self, forKey: .typed)
        showWhen = try? c.decodeIfPresent(ShowCondition.self, forKey: .showWhen)
        // 旧文件中的立体顶点：标注改为自动避让
        if case .solidVertex = definition,
           let lc = try? c.nestedContainer(keyedBy: LabelSpec.CodingKeys.self, forKey: .label), !lc.contains(.auto) {
            label.auto = true
        }
    }
}

extension Style {
    enum CodingKeys: String, CodingKey { case color, lineWidth, dash, pointSize, fillOpacity, marks, showDot, hollow, pointOutline, arrowSize, pattern, rightAngle }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(RGBA.self, forKey: .color)?.printable ?? .ink
        lineWidth = try c.decodeIfPresent(Double.self, forKey: .lineWidth) ?? 1.5
        dash = try c.decodeIfPresent(DashStyle.self, forKey: .dash) ?? .solid
        pointSize = try c.decodeIfPresent(Double.self, forKey: .pointSize) ?? 4
        fillOpacity = try c.decodeIfPresent(Double.self, forKey: .fillOpacity) ?? 0
        marks = try c.decodeIfPresent(Int.self, forKey: .marks) ?? 0
        showDot = try c.decodeIfPresent(Bool.self, forKey: .showDot) ?? true
        hollow = try c.decodeIfPresent(Bool.self, forKey: .hollow) ?? hollow
        pointOutline = try c.decodeIfPresent(RGBA.self, forKey: .pointOutline)?.printable ?? pointOutline
        arrowSize = try c.decodeIfPresent(Double.self, forKey: .arrowSize) ?? 1
        pattern = (try? c.decodeIfPresent(FillPattern.self, forKey: .pattern)) ?? .solid
        rightAngle = try? c.decodeIfPresent(Bool.self, forKey: .rightAngle)
    }
}

extension LabelSpec {
    enum CodingKeys: String, CodingKey { case text, visible, offset, fontSize, color, auto }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        offset = try c.decodeIfPresent(Vec2.self, forKey: .offset) ?? Vec2(6, 6)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 16
        color = try c.decodeIfPresent(RGBA.self, forKey: .color)?.printable
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
    }
}

extension AxesSpec {
    enum CodingKeys: String, CodingKey {
        case showGrid, showTicks, showNumbers, showArrows, tickStep, xLabel, yLabel, showOrigin, showXAxis, showYAxis
        case xFinite, yFinite, xMin, xMax, yMin, yMax, polar
        case yTickStep, tickText, yTickText, ownSteps, originLabel, originStyle, xLabelStyle, yLabelStyle, textScale
    }
    /// 旧文件里“横轴按 π 标刻度”的开关：现在就是间距 π/2
    private enum LegacyKeys: String, CodingKey { case xPiTicks }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        showGrid = try c.decodeIfPresent(Bool.self, forKey: .showGrid) ?? showGrid
        showTicks = try c.decodeIfPresent(Bool.self, forKey: .showTicks) ?? showTicks
        showNumbers = try c.decodeIfPresent(Bool.self, forKey: .showNumbers) ?? showNumbers
        showArrows = try c.decodeIfPresent(Bool.self, forKey: .showArrows) ?? showArrows
        tickStep = try c.decodeIfPresent(Double.self, forKey: .tickStep) ?? tickStep
        xLabel = try c.decodeIfPresent(String.self, forKey: .xLabel) ?? xLabel
        yLabel = try c.decodeIfPresent(String.self, forKey: .yLabel) ?? yLabel
        showOrigin = try c.decodeIfPresent(Bool.self, forKey: .showOrigin) ?? showOrigin
        showXAxis = try c.decodeIfPresent(Bool.self, forKey: .showXAxis) ?? showXAxis
        showYAxis = try c.decodeIfPresent(Bool.self, forKey: .showYAxis) ?? showYAxis
        xFinite = try c.decodeIfPresent(Bool.self, forKey: .xFinite) ?? xFinite
        yFinite = try c.decodeIfPresent(Bool.self, forKey: .yFinite) ?? yFinite
        xMin = try c.decodeIfPresent(Double.self, forKey: .xMin) ?? xMin
        xMax = try c.decodeIfPresent(Double.self, forKey: .xMax) ?? xMax
        yMin = try c.decodeIfPresent(Double.self, forKey: .yMin) ?? yMin
        yMax = try c.decodeIfPresent(Double.self, forKey: .yMax) ?? yMax
        polar = try c.decodeIfPresent(Bool.self, forKey: .polar) ?? polar
        yTickStep = try c.decodeIfPresent(Double.self, forKey: .yTickStep) ?? 0
        tickText = try c.decodeIfPresent(String.self, forKey: .tickText) ?? ""
        yTickText = try c.decodeIfPresent(String.self, forKey: .yTickText) ?? ""
        if !c.contains(.ownSteps) {
            if yTickStep == 0 { implyY() }
            if !polar, try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(Bool.self, forKey: .xPiTicks) == true { tickStep = .pi / 2 }
        }
        originLabel = try c.decodeIfPresent(String.self, forKey: .originLabel) ?? originLabel
        originStyle = try c.decodeIfPresent(AxisTextStyle.self, forKey: .originStyle) ?? originStyle
        xLabelStyle = try c.decodeIfPresent(AxisTextStyle.self, forKey: .xLabelStyle) ?? xLabelStyle
        yLabelStyle = try c.decodeIfPresent(AxisTextStyle.self, forKey: .yLabelStyle) ?? yLabelStyle
        textScale = try c.decodeIfPresent(Double.self, forKey: .textScale) ?? 1
    }
}

extension Sketch {
    enum CodingKeys: String, CodingKey { case formatVersion, objects, view, background, templateID, space, problem, look }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(space == nil ? formatVersion : 2, forKey: .formatVersion)
        try c.encode(objects, forKey: .objects)
        try c.encode(view, forKey: .view)
        try c.encode(background, forKey: .background)
        try c.encodeIfPresent(templateID, forKey: .templateID)
        try c.encodeIfPresent(space, forKey: .space)
        try c.encodeIfPresent(problem, forKey: .problem)
        try c.encodeIfPresent(look, forKey: .look)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        objects = try c.decodeIfPresent([GeoObject].self, forKey: .objects) ?? []
        view = try c.decodeIfPresent(ViewState.self, forKey: .view) ?? ViewState()
        let bg = try c.decodeIfPresent(RGBA.self, forKey: .background) ?? .white
        background = bg.a < 1 ? .white : bg
        templateID = try c.decodeIfPresent(UUID.self, forKey: .templateID)
        space = try c.decodeIfPresent(SpaceBoard.self, forKey: .space)
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
        look = try? c.decodeIfPresent(BoardStyle.self, forKey: .look)
        if space != nil { formatVersion = 2 }
    }
}

/// 报错时说出原因，而不是系统的“The operation couldn’t be completed”
extension LocalizedError where Self: CustomStringConvertible {
    public var errorDescription: String? { description }
}
