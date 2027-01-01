import SwiftUI
import GeoKernel

struct PictureEditorSheet: View {
    let owner: EditorModel
    let session: PictureSession
    @ObservedObject private var editor: EditorModel
    @ObservedObject private var status: StatusModel

    init(owner: EditorModel, session: PictureSession) {
        self.owner = owner
        self.session = session
        editor = session.editor
        status = session.editor.status
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("编辑图片").font(.headline)
                Spacer()
                Button { session.changeHistory(redo: false) } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("撤销").help("撤销").disabled(!session.undo.canUndo)
                    .keyboardShortcut("z", modifiers: .command)
                Button { session.changeHistory(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                    .accessibilityLabel("重做").help("重做").disabled(!session.undo.canRedo)
                    .keyboardShortcut("z", modifiers: [.shift, .command])
                Divider().frame(height: 18)
                Button("取消") { owner.closePictureEditor(save: false) }.keyboardShortcut(.cancelAction)
                Button("完成") { owner.closePictureEditor(save: true) }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PictureTool.available, id: \.self) { mode in
                        Button { editor.startPictureTool(mode) } label: {
                            Label(mode.rawValue, systemImage: mode.symbol)
                                .padding(.horizontal, 9).padding(.vertical, 7)
                                .foregroundStyle(editor.imageEdit == mode ? Color.accentColor : Color.primary)
                                .background(editor.imageEdit == mode ? Color.accentColor.opacity(0.13) : .clear,
                                            in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(editor.imageEdit == mode ? .isSelected : [])
                    }
                    Divider().frame(height: 18)
                    Button("恢复原图") { session.restore() }.disabled(editor.picture?.1.edited != true)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            if let mode = editor.imageEdit {
                HStack(spacing: 16) {
                    if mode.brush {
                        NumberField(title: "粗细", value: $editor.pictureDiameter, range: 1...90,
                                    step: 1, limits: 1...90, unit: "px", decimals: 0).frame(maxWidth: 255)
                    }
                    if mode != .crop && mode != .pick {
                        let ink = mode == .pen || mode == .marker
                        ColorField(ink ? "笔色" : editor.imagePaint == nil ? "自动底色" : "指定底色",
                                   color: $editor.pictureColor, allowsAlpha: false).fixedSize()
                        if !ink { Button("自动取色") { editor.imagePaint = nil } }
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 32).padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider()
            PictureSurface(session: session)
            Divider()
            Text(status.message ?? editor.imageEdit?.hint ?? "")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 11)
        }
        #if os(macOS)
        .frame(minWidth: 740, idealWidth: 880, minHeight: 480, idealHeight: 620)
        #else
        .presentationDetents([.large])
        #endif
        .interactiveDismissDisabled()
        .sheet(item: $editor.editRequest) { req in
            #if os(macOS)
            LabelEditorSheet(editor: editor, request: req)
            #else
            LabelEditorSheet(editor: editor, request: req).modifier(PadSheet())
            #endif
        }
    }
}

private struct PictureSurface: View {
    let session: PictureSession
    @State private var frame = 0
    @State private var pressed = false

    var body: some View {
        GeometryReader { proxy in
            let editor = session.editor
            let size = proxy.size
            let revision = frame
            Canvas { context, _ in
                _ = revision
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height)
                    c.scaleBy(x: 1, y: -1)
                    session.draw(in: c)
                }
            }
            .background(Color(white: 0.93))
            .contentShape(Rectangle())
            .onChange(of: size, initial: true) { _, value in session.resize(value); frame += 1 }
            .onChange(of: editor.editRequest?.id) { _, _ in pressed = false }
            .onReceive(editor.canvasChanged) { _ in frame += 1 }
            .onContinuousHover { phase in
                if case .active(let p) = phase { editor.mouseScreen = CGPoint(x: p.x, y: size.height - p.y) }
                else { editor.mouseScreen = nil }
                frame += 1
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                if !pressed {
                    pressed = true
                    let p = event.startLocation
                    _ = editor.pictureDown(CGPoint(x: p.x, y: size.height - p.y))
                }
                editor.pictureMove(CGPoint(x: event.location.x, y: size.height - event.location.y))
            }.onEnded { event in
                pressed = false
                editor.pictureUp(CGPoint(x: event.location.x, y: size.height - event.location.y))
                if editor.imageEdit == .crop { session.resize(size) }
            })
        }
    }
}

private extension PictureTool {
    var symbol: String {
        switch self {
        case .replace: return "textformat"
        case .words: return "text.viewfinder"
        case .pen: return "pencil.tip"
        case .marker: return "highlighter"
        case .erase: return "eraser"
        case .pick: return "eyedropper"
        case .crop: return "crop"
        }
    }
}
