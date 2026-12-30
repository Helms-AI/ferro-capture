import AppKit
import AVFoundation
import FerroCaptureAcp
import FerroCaptureKit
import SwiftUI

struct ImageStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    @State private var dragStartNorm: CGPoint?
    @State private var dragCurrentNorm: CGPoint?
    @State private var draggingAnnotationId: String?
    @State private var dragInitialOrigin: CGPoint?
    @State private var hasPushedDragUndo: Bool = false
    @State private var editingAnnotationId: String?
    @State private var annotationTextDraft: String = ""

    private var selectedTextAnnotation: VectorAnnotation? {
        guard let id = model.selectedAnnotationId else { return nil }
        return model.studioAnnotations.first { $0.id == id && $0.kind == .text }
    }

    private var pendingCropAnnotation: VectorAnnotation? {
        model.studioAnnotations.last { $0.kind == .crop }
    }

    private var activeCropDisplayRect: CGRect? {
        if let cropAnn = pendingCropAnnotation {
            return CGRect(
                x: min(cropAnn.x, cropAnn.x + cropAnn.width),
                y: min(cropAnn.y, cropAnn.y + cropAnn.height),
                width: abs(cropAnn.width),
                height: abs(cropAnn.height)
            )
        }
        return model.studioCropNormalized
    }

    private func beginTextEdit(for ann: VectorAnnotation) {
        model.selectedAnnotationId = ann.id
        editingAnnotationId = ann.id
        annotationTextDraft = ann.text
    }

    private func commitTextEdit(_ id: String) {
        let trimmed = annotationTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        model.updateAnnotationText(id: id, text: trimmed.isEmpty ? "Callout" : trimmed)
        editingAnnotationId = nil
    }

    private var activeVaultImage: NSImage? {
        guard let path = model.activeStudioImagePath,
              !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return NSImage(contentsOfFile: path)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sub-bar (44pt exact)
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    Text("Image")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: max(2, theme.radiusSm - 1)).fill(theme.elevated))
                    Button { model.navigate("studio_video") } label: {
                        Text("Video")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                FerroActionButton(title: "Open Image", height: 26, horizontalPadding: 8) {
                    model.chooseStudioImage()
                }

                if let path = model.activeStudioImagePath, !path.isEmpty {
                    HStack(spacing: 6) {
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 150, alignment: .leading)
                        Button {
                            model.activeStudioImagePath = nil
                            model.selectedAnnotationId = nil
                            model.studioCropNormalized = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.plain)
                        .help("Close image and return to preview card")
                    }
                } else {
                    Text("\(model.studioAnnotations.count) vector layers · non-destructive")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    FerroActionButton(title: "Undo", height: 26, horizontalPadding: 8) { model.undoAnnotation() }
                        .opacity(model.canUndo ? 1.0 : 0.5)
                    FerroActionButton(title: "Redo", height: 26, horizontalPadding: 8) { model.redoAnnotation() }
                        .opacity(model.canRedo ? 1.0 : 0.5)
                    if model.selectedAnnotationId != nil {
                        FerroActionButton(title: "Delete", height: 26, horizontalPadding: 8) {
                            editingAnnotationId = nil
                            model.deleteSelectedAnnotation()
                        }
                    }
                    FerroActionButton(title: "Demo Sanitize", height: 26, horizontalPadding: 8) { model.addStudioAnnotation(.demoSanitize) }
                    FerroActionButton(title: "AI Annotate", height: 26, horizontalPadding: 8) { model.runAiAnnotateStudio() }
                    FerroActionButton(title: "Auto-Redact Secrets", height: 26, horizontalPadding: 8) { model.autoRedactStudioSecrets() }
                    HStack(spacing: 1) {
                        Button { model.adjustStudioZoom(by: -25) } label: {
                            Text("−")
                                .font(theme.monoFont(11.5))
                                .foregroundStyle(model.studioZoomPercent <= 25 ? theme.textMuted.opacity(0.45) : theme.textSecondary)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.studioZoomPercent <= 25)
                        .help("Zoom out")

                        Button { model.setStudioZoom(100) } label: {
                            Text("\(model.studioZoomPercent)%")
                                .font(theme.monoFont(10.5))
                                .foregroundStyle(theme.textPrimary)
                                .frame(minWidth: 36, minHeight: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Reset zoom to 100%")

                        Button { model.adjustStudioZoom(by: 25) } label: {
                            Text("+")
                                .font(theme.monoFont(11.5))
                                .foregroundStyle(model.studioZoomPercent >= 200 ? theme.textMuted.opacity(0.45) : theme.textSecondary)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.studioZoomPercent >= 200)
                        .help("Zoom in")

                        Rectangle()
                            .fill(theme.borderSubtle)
                            .frame(width: 1, height: 12)
                            .padding(.horizontal, 2)

                        Button { model.setStudioZoom(100) } label: {
                            Text("Fit")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.horizontal, 5)
                                .frame(height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Fit canvas to viewport")
                    }
                    .padding(.horizontal, 2)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            HStack(spacing: 0) {
                // Left Vertical Tool Rail (44pt)
                VStack(spacing: 6) {
                    ForEach(StudioTool.allCases) { tool in
                        let active = model.activeStudioTool == tool
                        Button { model.selectStudioTool(tool) } label: {
                            Image(systemName: tool.symbol)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(active ? theme.accent : theme.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(active ? theme.accent.opacity(0.14) : .clear))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(active ? theme.accent : .clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(tool.label)
                        .accessibilityLabel(tool.label)
                    }
                    Spacer()
                }
                .padding(.vertical, 10)
                .frame(width: 44)
                .background(theme.surface)
                .overlay(alignment: .trailing) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }

                // Center Dot-Grid Canvas
                ZStack {
                    FerroDotGridCanvas()
                    beautifiedStudioCanvas
                        .padding(28)
                        .scaleEffect(CGFloat(model.studioZoomPercent) / 100.0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
                .clipped()
                .focusable()
                .onDeleteCommand {
                    guard editingAnnotationId == nil else { return }
                    model.deleteSelectedAnnotation()
                }
                .onKeyPress(.delete) {
                    guard editingAnnotationId == nil, model.selectedAnnotationId != nil else { return .ignored }
                    model.deleteSelectedAnnotation()
                    return .handled
                }
                .onChange(of: model.selectedAnnotationId) { _, newId in
                    guard let newId,
                          let ann = model.studioAnnotations.first(where: { $0.id == newId && $0.kind == .text }) else {
                        if editingAnnotationId != nil && editingAnnotationId != newId {
                            editingAnnotationId = nil
                        }
                        return
                    }
                    annotationTextDraft = ann.text
                }

                // Right Beautifier & Export Inspector (268pt)
                VStack(alignment: .leading, spacing: 13) {
                    Text("Beautifier & Export")
                        .font(theme.displayFont(13))
                        .foregroundStyle(theme.textPrimary)

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Backdrop").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        HStack(spacing: 6) {
                            ForEach(BackdropPreset.allCases) { preset in
                                Button { model.beautifier.backdrop = preset } label: {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(LinearGradient(colors: [Color(ferroHex: preset.startHex), Color(ferroHex: preset.endHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(height: 24)
                                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(model.beautifier.backdrop == preset ? theme.accent : theme.borderSubtle, lineWidth: model.beautifier.backdrop == preset ? 1.5 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    sliderField(label: "Padding", valueText: "\(Int(model.beautifier.padding)) px", value: $model.beautifier.padding, in: 12...72)
                    sliderField(label: "Corner Radius", valueText: "\(Int(model.beautifier.cornerRadius)) px", value: $model.beautifier.cornerRadius, in: 0...24)
                    sliderField(label: "Drop Shadow", valueText: "\(Int(model.studioDropShadow))%", value: $model.studioDropShadow, in: 0...100)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Aspect Ratio").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        FerroDropdown(
                            selection: $model.studioAspectRatio,
                            options: ["Auto · Source", "16 : 9 · Landscape", "4 : 3 · Docs", "1 : 1 · Square", "9 : 16 · Social"],
                            label: { $0 },
                            fullWidth: true
                        )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Format & Scale").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        HStack(spacing: 6) {
                            FerroDropdown(
                                selection: $model.studioExportFormat,
                                options: ["PNG", "WebP", "JPEG", "PDF"],
                                label: { $0 },
                                fullWidth: true
                            )
                            FerroDropdown(
                                selection: $model.studioExportScale,
                                options: ["1×", "2×"],
                                label: { $0 },
                                fullWidth: true
                            )
                        }
                    }

                    HStack {
                        Text("Window frame chrome").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroToggleSwitch(isOn: model.beautifier.windowChrome) { model.beautifier.windowChrome.toggle() }
                    }

                    if let textAnn = selectedTextAnnotation {
                        Rectangle().fill(theme.borderSubtle).frame(height: 1)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Callout Text").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            HStack(spacing: 6) {
                                TextField("Callout text…", text: $annotationTextDraft)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .frame(height: 26)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                                    .onSubmit { commitTextEdit(textAnn.id) }
                                FerroActionButton(title: "Apply", height: 26, horizontalPadding: 8) {
                                    commitTextEdit(textAnn.id)
                                }
                            }
                        }
                    }

                    if let cropRect = activeCropDisplayRect {
                        Rectangle().fill(theme.borderSubtle).frame(height: 1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Crop Region").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                Spacer()
                                Text("\(Int((cropRect.width * 100).rounded()))% × \(Int((cropRect.height * 100).rounded()))%")
                                    .font(theme.monoFont(10.5))
                                    .foregroundStyle(theme.textMuted)
                            }
                            HStack(spacing: 6) {
                                if pendingCropAnnotation != nil {
                                    FerroActionButton(title: "Apply Crop", height: 26, fullWidth: true) {
                                        model.applyActiveCropAnnotation()
                                    }
                                }
                                FerroActionButton(title: "Reset Crop", height: 26, fullWidth: true) {
                                    model.resetStudioCrop()
                                }
                            }
                        }
                    }

                    if !model.lastExportSummary.isEmpty {
                        Text(model.lastExportSummary)
                            .font(theme.monoFont(10.5))
                            .foregroundStyle(theme.success)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    VStack(spacing: 8) {
                        FerroActionButton(title: "Export & Copy", height: 32, isPrimary: true, fullWidth: true) {
                            model.exportImageStudio()
                        }
                        HStack(spacing: 6) {
                            FerroActionButton(title: "OneDrive", height: 28, fullWidth: true) {
                                model.uploadStudioToProvider(.oneDrive)
                            }
                            FerroActionButton(title: "Google Drive", height: 28, fullWidth: true) {
                                model.uploadStudioToProvider(.googleDrive)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(width: 268)
                .background(theme.surface)
                .overlay(alignment: .leading) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var beautifiedStudioCanvas: some View {
        let shadowAlpha = min(1.0, max(0.0, model.beautifier.dropShadow)) * 0.65
        let pad = CGFloat(model.beautifier.padding) * 0.85
        let loadedImg = activeVaultImage
        let targetAspect = StudioAspectRatio.from(displayLabel: model.studioAspectRatio).ratio
        let windowTitle: String = {
            if let path = model.activeStudioImagePath, !path.isEmpty {
                return URL(fileURLWithPath: path).lastPathComponent
            }
            return "Storage Credentials — Preview"
        }()

        let card = ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(
                    colors: [Color(ferroHex: model.beautifier.backdrop.startHex), Color(ferroHex: model.beautifier.backdrop.endHex)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .shadow(color: Color.black.opacity(shadowAlpha), radius: CGFloat(model.studioDropShadow) * 0.45, y: 14)

            VStack(spacing: 0) {
                if model.beautifier.windowChrome {
                    ZStack {
                        HStack(spacing: 6) {
                            Circle().fill(Color(ferroHex: "#ff5f57")).frame(width: 9, height: 9)
                            Circle().fill(Color(ferroHex: "#febc2e")).frame(width: 9, height: 9)
                            Circle().fill(Color(ferroHex: "#28c840")).frame(width: 9, height: 9)
                            Spacer()
                            Text(loadedImg != nil ? "Vault Capture" : "PKCE S256")
                                .font(theme.monoFont(10.5))
                                .foregroundStyle(Color(ferroHex: "#94a3b8"))
                        }
                        Text(windowTitle)
                            .font(theme.monoFont(11))
                            .foregroundStyle(Color(ferroHex: "#94a3b8"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 120)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Color(ferroHex: "#19202e"))
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                }

                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if let img = loadedImg {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .background(Color(ferroHex: "#0f141e"))
                        } else {
                            fallbackPreviewBody
                        }

                        // Interactive vector annotation layers
                        interactiveAnnotationOverlay(size: geo.size)

                        // Live drag-to-place ghost outline
                        if let start = dragStartNorm, let current = dragCurrentNorm,
                           let drawKind = activeDrawKind {
                            dragPreviewShape(kind: drawKind, start: start, end: current, size: geo.size)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(canvasDrawGesture(size: geo.size))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CGFloat(model.beautifier.cornerRadius)))
            .overlay(RoundedRectangle(cornerRadius: CGFloat(model.beautifier.cornerRadius)).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .padding(pad)
        }
        return Group {
            if let targetAspect, targetAspect > 0 {
                card.aspectRatio(CGFloat(targetAspect), contentMode: .fit)
            } else {
                card
            }
        }
        .frame(maxWidth: 680, maxHeight: 410)
    }

    private var activeDrawKind: AnnotationKind? {
        switch model.activeStudioTool {
        case .arrow: return .arrow
        case .step: return .stepBadge
        case .rect: return .rectangle
        case .text: return .text
        case .redact: return .blurRedact
        case .spotlight: return .spotlight
        case .crop: return .crop
        case .select, .pin: return nil
        }
    }

    private func canvasDrawGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let w = max(1, size.width)
                let h = max(1, size.height)
                let normStart = CGPoint(
                    x: min(1, max(0, value.startLocation.x / w)),
                    y: min(1, max(0, value.startLocation.y / h))
                )
                let normCurr = CGPoint(
                    x: min(1, max(0, value.location.x / w)),
                    y: min(1, max(0, value.location.y / h))
                )
                if dragStartNorm == nil {
                    dragStartNorm = normStart
                }
                dragCurrentNorm = normCurr
            }
            .onEnded { value in
                defer {
                    dragStartNorm = nil
                    dragCurrentNorm = nil
                }
                let w = max(1, size.width)
                let h = max(1, size.height)
                let p0 = CGPoint(
                    x: min(1, max(0, value.startLocation.x / w)),
                    y: min(1, max(0, value.startLocation.y / h))
                )
                let p1 = CGPoint(
                    x: min(1, max(0, value.location.x / w)),
                    y: min(1, max(0, value.location.y / h))
                )
                guard let kind = activeDrawKind else {
                    model.selectedAnnotationId = nil
                    return
                }
                let dist = hypot(value.translation.width, value.translation.height)
                if kind == .stepBadge {
                    let nextNum = model.studioAnnotations.filter { $0.kind == .stepBadge }.count + 1
                    model.placeStudioAnnotation(kind: .stepBadge, x: p0.x, y: p0.y, width: 0.05, height: 0.08, text: "\(nextNum)")
                    return
                }
                if kind == .text {
                    let boxW = dist > 12 ? max(0.14, abs(p1.x - p0.x)) : 0.20
                    let boxH = dist > 12 ? max(0.06, abs(p1.y - p0.y)) : 0.08
                    model.placeStudioAnnotation(kind: .text, x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: boxW, height: boxH, text: "Callout")
                    return
                }
                if kind == .arrow {
                    let dx = dist > 8 ? (p1.x - p0.x) : 0.18
                    let dy = dist > 8 ? (p1.y - p0.y) : -0.10
                    model.placeStudioAnnotation(kind: .arrow, x: p0.x, y: p0.y, width: dx, height: dy, text: "")
                    return
                }
                let rx = dist > 8 ? min(p0.x, p1.x) : min(0.75, p0.x)
                let ry = dist > 8 ? min(p0.y, p1.y) : min(0.84, p0.y)
                let rw = dist > 8 ? max(0.05, abs(p1.x - p0.x)) : 0.22
                let rh = dist > 8 ? max(0.05, abs(p1.y - p0.y)) : 0.10
                model.placeStudioAnnotation(kind: kind, x: rx, y: ry, width: rw, height: rh, text: "")
            }
    }

    @ViewBuilder
    private func interactiveAnnotationOverlay(size: CGSize) -> some View {
        // Non-destructive dim mask outside active crop region (pending .crop annotation or applied studioCropNormalized)
        if let cropRect = activeCropDisplayRect {
            let cx = CGFloat(cropRect.origin.x) * size.width
            let cy = CGFloat(cropRect.origin.y) * size.height
            let cw = max(12, CGFloat(cropRect.size.width) * size.width)
            let ch = max(12, CGFloat(cropRect.size.height) * size.height)
            Canvas { ctx, canvasSize in
                var outer = Path()
                outer.addRect(CGRect(origin: .zero, size: canvasSize))
                outer.addRect(CGRect(x: cx, y: cy, width: cw, height: ch))
                ctx.fill(outer, with: .color(Color.black.opacity(0.42)), style: FillStyle(eoFill: true))
                if pendingCropAnnotation == nil {
                    ctx.stroke(
                        Path(CGRect(x: cx, y: cy, width: cw, height: ch)),
                        with: .color(Color.white.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
        }

        ForEach(model.studioAnnotations) { ann in
            let isSelected = model.selectedAnnotationId == ann.id
            let x = CGFloat(ann.x) * size.width
            let y = CGFloat(ann.y) * size.height
            let w = max(22, CGFloat(abs(ann.width)) * size.width)
            let h = max(22, CGFloat(abs(ann.height)) * size.height)
            let accent = Color(ferroHex: ann.hexColor)

            Group {
                switch ann.kind {
                case .stepBadge:
                    stepBadgeCircle(ann.text.isEmpty ? "1" : ann.text)
                        .frame(width: 24, height: 24)
                case .arrow:
                    Canvas { ctx, canvasSize in
                        let startX: CGFloat = ann.width >= 0 ? 4 : canvasSize.width - 4
                        let startY: CGFloat = ann.height >= 0 ? 4 : canvasSize.height - 4
                        let endX: CGFloat = ann.width >= 0 ? canvasSize.width - 4 : 4
                        let endY: CGFloat = ann.height >= 0 ? canvasSize.height - 4 : 4
                        let start = CGPoint(x: startX, y: startY)
                        let end = CGPoint(x: endX, y: endY)
                        var path = Path()
                        path.move(to: start)
                        path.addLine(to: end)
                        ctx.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

                        let angle = atan2(end.y - start.y, end.x - start.x)
                        let headLen: CGFloat = 10
                        let headW: CGFloat = 5
                        var head = Path()
                        head.move(to: end)
                        head.addLine(to: CGPoint(x: end.x - headLen * cos(angle) + headW * sin(angle), y: end.y - headLen * sin(angle) - headW * cos(angle)))
                        head.addLine(to: CGPoint(x: end.x - headLen * cos(angle) - headW * sin(angle), y: end.y - headLen * sin(angle) + headW * cos(angle)))
                        head.closeSubpath()
                        ctx.fill(head, with: .color(accent))
                    }
                    .frame(width: w, height: h)
                case .rectangle:
                    RoundedRectangle(cornerRadius: 4)
                        .fill(accent.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(accent, lineWidth: 2.2))
                        .frame(width: w, height: h)
                case .blurRedact:
                    RoundedRectangle(cornerRadius: 3)
                        .fill(
                            LinearGradient(
                                colors: [Color(ferroHex: "#283244"), Color(ferroHex: "#4b5563"), Color(ferroHex: "#1f2937"), Color(ferroHex: "#475569")],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(ferroHex: "#fbbf24").opacity(0.85), lineWidth: 1))
                        .frame(width: w, height: h)
                case .spotlight:
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(accent, lineWidth: 2))
                        .frame(width: w, height: h)
                case .crop:
                    Rectangle()
                        .fill(Color.clear)
                        .overlay(Rectangle().strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                        .frame(width: w, height: h)
                case .demoSanitize:
                    HStack(spacing: 4) {
                        Text(ann.text.isEmpty ? "alex@example.dev" : ann.text)
                            .font(theme.monoFont(10))
                            .foregroundStyle(Color(ferroHex: "#34d399"))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: max(112, w), height: max(22, min(h, 28)))
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(ferroHex: "#172033").opacity(0.96)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(ferroHex: "#34d399").opacity(0.9), lineWidth: 1))
                case .text:
                    if editingAnnotationId == ann.id {
                        TextField("Callout…", text: $annotationTextDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 96, maxWidth: max(120, w), minHeight: 24, maxHeight: 24)
                            .background(RoundedRectangle(cornerRadius: 4).fill(accent))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
                            .onSubmit { commitTextEdit(ann.id) }
                            .onExitCommand { editingAnnotationId = nil }
                    } else {
                        Text(ann.text.isEmpty ? "Callout" : ann.text)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 4).fill(accent))
                    }
                }
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .padding(-3)
                }
            }
            .position(
                x: ann.kind == .arrow ? (x + CGFloat(ann.width) * size.width * 0.5) : (x + w * 0.5),
                y: ann.kind == .arrow ? (y + CGFloat(ann.height) * size.height * 0.5) : (y + h * 0.5)
            )
            .onTapGesture(count: 2) {
                if ann.kind == .text {
                    beginTextEdit(for: ann)
                } else {
                    model.selectedAnnotationId = ann.id
                }
            }
            .onTapGesture {
                model.selectedAnnotationId = ann.id
                if ann.kind == .text {
                    annotationTextDraft = ann.text
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        if draggingAnnotationId != ann.id {
                            draggingAnnotationId = ann.id
                            dragInitialOrigin = CGPoint(x: ann.x, y: ann.y)
                            model.selectedAnnotationId = ann.id
                            hasPushedDragUndo = false
                        }
                        if !hasPushedDragUndo {
                            model.beginAnnotationEdit()
                            hasPushedDragUndo = true
                        }
                        guard let origin = dragInitialOrigin,
                              let idx = model.studioAnnotations.firstIndex(where: { $0.id == ann.id }) else { return }
                        let nx = min(0.95, max(0.0, Double(origin.x) + Double(drag.translation.width / max(1, size.width))))
                        let ny = min(0.95, max(0.0, Double(origin.y) + Double(drag.translation.height / max(1, size.height))))
                        let current = model.studioAnnotations[idx]
                        model.studioAnnotations[idx] = VectorAnnotation(
                            id: current.id,
                            kind: current.kind,
                            x: nx,
                            y: ny,
                            width: current.width,
                            height: current.height,
                            text: current.text,
                            hexColor: current.hexColor
                        )
                    }
                    .onEnded { _ in
                        draggingAnnotationId = nil
                        dragInitialOrigin = nil
                        hasPushedDragUndo = false
                    }
            )
        }
    }

    private func dragPreviewShape(kind: AnnotationKind, start: CGPoint, end: CGPoint, size: CGSize) -> some View {
        let minX = min(start.x, end.x) * size.width
        let minY = min(start.y, end.y) * size.height
        let w = max(8, abs(end.x - start.x) * size.width)
        let h = max(8, abs(end.y - start.y) * size.height)
        return RoundedRectangle(cornerRadius: kind == .stepBadge ? 999 : 4)
            .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .frame(width: w, height: h)
            .position(x: minX + w * 0.5, y: minY + h * 0.5)
            .allowsHitTesting(false)
    }

    private var fallbackPreviewBody: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("OneDrive & R2 Upload Pipeline")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.leading, 34)
                    Spacer()
                    FerroStatusLabel(text: "Keychain protected", color: Color(ferroHex: "#34d399"))
                }
                .frame(height: 26)
                .padding(.top, 24)

                VStack(spacing: 14) {
                    previewKvRow("Endpoint", "https://r2.example.dev/captures", isMasked: false)
                        .frame(height: 22)
                    previewKvRow("Access Token", "sk-live-94827-••••", isMasked: true)
                        .padding(.trailing, 38)
                        .frame(height: 24)
                    previewKvRow("Default Folder", "/Apps/FerroCapture", isMasked: false)
                        .frame(height: 22)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(ferroHex: "#131926")))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(ferroHex: "#272e3f"), lineWidth: 1))
                .padding(.top, 18)

                HStack(spacing: 12) {
                    previewMetricTile(title: "Auto-Redact", value: "1 secret masked")
                    previewMetricTile(title: "Upload Target", value: "Local + OneDrive")
                }
                .padding(.top, 16)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(ferroHex: "#0f141e"))

            // Curved Vector Callout Arrow (matches mockup)
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: size.width * 0.44, y: size.height * 0.90))
                path.addQuadCurve(
                    to: CGPoint(x: size.width * 0.68, y: size.height * 0.80),
                    control: CGPoint(x: size.width * 0.56, y: size.height * 0.89)
                )
                context.stroke(path, with: .color(theme.accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

                var head = Path()
                let tip = CGPoint(x: size.width * 0.68, y: size.height * 0.80)
                head.move(to: tip)
                head.addLine(to: CGPoint(x: tip.x - 10, y: tip.y - 2))
                head.addLine(to: CGPoint(x: tip.x - 4, y: tip.y + 8))
                head.closeSubpath()
                context.fill(head, with: .color(theme.accent))
            }
            .allowsHitTesting(false)
        }
    }

    private func previewKvRow(_ key: String, _ value: String, isMasked: Bool) -> some View {
        HStack {
            Text(key)
                .font(theme.monoFont(11.5))
                .foregroundStyle(Color(ferroHex: "#94a3b8"))
            Spacer()
            Text(value)
                .font(theme.monoFont(11.5))
                .foregroundStyle(isMasked ? Color(ferroHex: "#475569") : Color(ferroHex: "#e2e8f0"))
        }
    }

    private func previewMetricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(Color(ferroHex: "#94a3b8"))
            Text(value).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(ferroHex: "#151c29")))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(ferroHex: "#272e3f"), lineWidth: 1))
    }

    private func stepBadgeCircle(_ text: String) -> some View {
        Text(text)
            .font(theme.monoFont(11))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(theme.accent))
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
    }

    private func sliderField(label: String, valueText: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                Spacer()
                Text(valueText).font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
            }
            FerroSlider(value: value, in: range)
        }
    }
}

// MARK: - Lightweight AVPlayerLayer Wrapper (Zero Native Chrome / Zero TimelineView)

private struct LiveVideoPlayerSurface: NSViewRepresentable {
    let url: URL
    let isPlaying: Bool
    let playbackRate: Float
    let seekFraction: Double
    let isScrubbing: Bool
    var onDurationLoaded: ((Double) -> Void)? = nil
    var onPlayheadChanged: ((Double) -> Void)? = nil
    var onPlaybackEnded: (() -> Void)? = nil

    private final class PlayerObserverBox: @unchecked Sendable {
        private let lock = NSLock()
        private var timeObserverToken: Any?
        private var timeObserverPlayer: AVPlayer?
        private var endObserver: NSObjectProtocol?

        func replace(
            timeObserverToken: Any?,
            timeObserverPlayer: AVPlayer?,
            endObserver: NSObjectProtocol?
        ) {
            let old = swap(
                timeObserverToken: timeObserverToken,
                timeObserverPlayer: timeObserverPlayer,
                endObserver: endObserver
            )
            Self.detach(old)
        }

        func removeAll() {
            let old = swap(timeObserverToken: nil, timeObserverPlayer: nil, endObserver: nil)
            Self.detach(old)
        }

        private func swap(
            timeObserverToken: Any?,
            timeObserverPlayer: AVPlayer?,
            endObserver: NSObjectProtocol?
        ) -> (Any?, AVPlayer?, NSObjectProtocol?) {
            lock.lock()
            defer { lock.unlock() }
            let previous = (self.timeObserverToken, self.timeObserverPlayer, self.endObserver)
            self.timeObserverToken = timeObserverToken
            self.timeObserverPlayer = timeObserverPlayer
            self.endObserver = endObserver
            return previous
        }

        private static func detach(_ tuple: (Any?, AVPlayer?, NSObjectProtocol?)) {
            if let token = tuple.0, let player = tuple.1 {
                player.removeTimeObserver(token)
            }
            if let endObs = tuple.2 {
                NotificationCenter.default.removeObserver(endObs)
            }
        }
    }

    final class PlayerHostView: NSView {
        let playerLayer = AVPlayerLayer()
        var player: AVPlayer?
        var loadedURL: URL?
        var lastSeekFraction: Double = -1
        var lastReportedFraction: Double = -1
        var currentDurationSec: Double = 0
        var isScrubbing: Bool = false
        var onPlayheadChanged: ((Double) -> Void)?
        var onPlaybackEnded: (() -> Void)?
        var durationTask: Task<Void, Never>?
        private let observerBox = PlayerObserverBox()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            playerLayer.backgroundColor = CGColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1.0)
            layer?.addSublayer(playerLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }

        func installObservers(on player: AVPlayer, item: AVPlayerItem) {
            let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
            let token = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, !self.isScrubbing, time.isNumeric else { return }
                    let dur: Double
                    if self.currentDurationSec > 0 {
                        dur = self.currentDurationSec
                    } else if let itemDur = self.player?.currentItem?.duration, itemDur.isNumeric, itemDur.seconds > 0 {
                        dur = itemDur.seconds
                    } else {
                        return
                    }
                    let frac = min(1.0, max(0.0, time.seconds / dur))
                    guard abs(frac - self.lastReportedFraction) > 0.002 else { return }
                    self.lastReportedFraction = frac
                    self.lastSeekFraction = frac
                    self.onPlayheadChanged?(frac)
                }
            }
            let endObs = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.player?.pause()
                    self.player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                    self.lastSeekFraction = 0
                    self.lastReportedFraction = 0
                    self.onPlaybackEnded?()
                }
            }
            observerBox.replace(
                timeObserverToken: token,
                timeObserverPlayer: player,
                endObserver: endObs
            )
        }

        func removeObservers() {
            observerBox.removeAll()
        }

        deinit {
            durationTask?.cancel()
            observerBox.removeAll()
        }
    }

    func makeNSView(context: Context) -> PlayerHostView {
        let view = PlayerHostView(frame: .zero)
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        view.player = player
        view.loadedURL = url
        view.isScrubbing = isScrubbing
        view.onPlayheadChanged = onPlayheadChanged
        view.onPlaybackEnded = onPlaybackEnded
        view.playerLayer.player = player
        view.installObservers(on: player, item: item)
        loadDuration(for: item, into: view)
        return view
    }

    func updateNSView(_ view: PlayerHostView, context: Context) {
        view.isScrubbing = isScrubbing
        view.onPlayheadChanged = onPlayheadChanged
        view.onPlaybackEnded = onPlaybackEnded

        if view.loadedURL != url {
            view.removeObservers()
            let item = AVPlayerItem(url: url)
            let player: AVPlayer
            if let existing = view.player {
                existing.replaceCurrentItem(with: item)
                player = existing
            } else {
                let created = AVPlayer(playerItem: item)
                view.player = created
                view.playerLayer.player = created
                player = created
            }
            view.loadedURL = url
            view.lastSeekFraction = -1
            view.lastReportedFraction = -1
            view.currentDurationSec = 0
            view.installObservers(on: player, item: item)
            loadDuration(for: item, into: view)
        }
        guard let player = view.player else { return }

        let seekThreshold = isScrubbing ? 0.002 : 0.015
        if abs(seekFraction - view.lastSeekFraction) > seekThreshold,
           let duration = player.currentItem?.duration,
           duration.isNumeric, duration.seconds > 0 {
            view.lastSeekFraction = seekFraction
            view.lastReportedFraction = seekFraction
            let target = CMTime(seconds: duration.seconds * max(0, min(1, seekFraction)), preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        if isPlaying && !isScrubbing {
            if player.timeControlStatus == .paused || abs(player.rate - playbackRate) > 0.01 {
                player.play()
                player.rate = playbackRate
            }
        } else if player.rate != 0 {
            player.pause()
        }
    }

    static func dismantleNSView(_ nsView: PlayerHostView, coordinator: ()) {
        nsView.durationTask?.cancel()
        nsView.player?.pause()
        nsView.removeObservers()
    }

    private func loadDuration(for item: AVPlayerItem, into view: PlayerHostView) {
        view.durationTask?.cancel()
        let asset = item.asset
        let callback = onDurationLoaded
        view.durationTask = Task { [weak view] in
            if let cm = try? await asset.load(.duration), cm.isNumeric, cm.seconds > 0 {
                await MainActor.run {
                    view?.currentDurationSec = cm.seconds
                    callback?(cm.seconds)
                }
            }
        }
    }
}

private struct LiveWaveformCanvas: View {
    let peaks: [Float]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let barW: CGFloat = 2.0
            let gap: CGFloat = 3.0
            let step = barW + gap
            let count = max(1, Int(size.width / step))
            let midY = size.height * 0.5
            guard !peaks.isEmpty else { return }
            for i in 0..<count {
                let peakIdx = min(peaks.count - 1, (i * peaks.count) / count)
                let amp = CGFloat(max(0.06, min(1.0, peaks[peakIdx])))
                let h = max(3.0, amp * (size.height - 4.0))
                let x = CGFloat(i) * step + 1
                let rect = CGRect(x: x, y: midY - h * 0.5, width: barW, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color.opacity(0.84)))
            }
        }
        .allowsHitTesting(false)
    }
}

struct VideoStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @State private var clipSplitFractions: [Double] = [0.46]
    @State private var loadedDurationSec: Double?
    @State private var isScrubbingTimeline: Bool = false

    private let fallbackDurationSec: Double = 96.0

    private var activeDurationSec: Double {
        if model.activeVideoURL != nil {
            if let d = loadedDurationSec, d > 0 { return d }
            let timelineTotal = model.clipTimeline.totalEffectiveDurationSec
            if timelineTotal > 0 { return timelineTotal }
        }
        return fallbackDurationSec
    }

    private var parsedPlaybackRate: Float {
        switch model.videoPlaybackSpeed {
        case "0.5×": return 0.5
        case "1.5×": return 1.5
        case "2.0×": return 2.0
        default: return 1.0
        }
    }

    private func formatStamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let hundredths = Int((clamped - floor(clamped)) * 100)
        return String(format: "%02d:%02d.%02d", mins, secs, hundredths)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sub-bar (44pt exact)
            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    Button { model.navigate("studio_image") } label: {
                        Text("Image")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    Text("Video")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: max(2, theme.radiusSm - 1)).fill(theme.elevated))
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                FerroActionButton(title: "Open Video", height: 26, horizontalPadding: 8) {
                    model.chooseStudioVideo()
                }

                if let clipURL = model.activeVideoURL {
                    HStack(spacing: 6) {
                        Text(clipURL.lastPathComponent)
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 180, alignment: .leading)
                        Button {
                            model.videoIsPlaying = false
                            model.videoPlayheadFraction = 0
                            model.videoReframeSummary = ""
                            model.videoReframeCropNormalized = nil
                            model.activeVideoURL = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("3840 × 2160 · 60fps · H.264")
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textMuted)
                }

                Spacer()

                HStack(spacing: 6) {
                    FerroActionButton(title: "Reframe 9:16", height: 26) { model.reframeVideoVertical() }
                    FerroActionButton(title: "Build SOP", height: 26) {
                        model.runOfflineAiHelper(mode: "sop")
                        model.navigate("ai_studio")
                    }
                    FerroActionButton(title: "Generate Captions", height: 26) { model.generateCaptions() }
                    FerroActionButton(title: "Remove Silence", height: 26) { model.removeSilence() }
                }
            }
            .padding(.horizontal, 24)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    // Dot-Grid Video Preview Canvas
                    ZStack {
                        FerroDotGridCanvas()
                        ZStack(alignment: .bottomTrailing) {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(LinearGradient(colors: [Color(ferroHex: "#1c2434"), Color(ferroHex: "#3a1922")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

                            VStack(spacing: 0) {
                                HStack {
                                    Text(model.activeVideoURL?.lastPathComponent ?? "FerroCapture — Live Walkthrough")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(Color(ferroHex: "#94a3b8"))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Text(model.isRecording ? "● Recording" : "Auto-Zoom 1.6×")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(model.isRecording ? theme.accent : Color(ferroHex: "#34d399"))
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }

                                if let url = model.activeVideoURL {
                                    LiveVideoPlayerSurface(
                                        url: url,
                                        isPlaying: model.videoIsPlaying,
                                        playbackRate: parsedPlaybackRate,
                                        seekFraction: model.videoPlayheadFraction,
                                        isScrubbing: isScrubbingTimeline,
                                        onDurationLoaded: { secs in
                                            loadedDurationSec = secs
                                        },
                                        onPlayheadChanged: { frac in
                                            guard !isScrubbingTimeline else { return }
                                            model.videoPlayheadFraction = frac
                                        },
                                        onPlaybackEnded: {
                                            model.videoIsPlaying = false
                                            model.videoPlayheadFraction = 0
                                        }
                                    )
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                } else {
                                    ZStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("Connect Google Drive (OAuth 2.0 PKCE)")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(.white)
                                            Text(model.videoReframeSummary.isEmpty ? "scope: drive.file · callback: 127.0.0.1" : model.videoReframeSummary)
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(Color(ferroHex: "#cbd5e1"))
                                        }
                                        .padding(14)
                                        .frame(maxWidth: 360, alignment: .leading)
                                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(ferroHex: "#1c212e").opacity(0.75)))
                                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                        .offset(x: -54, y: -12)

                                        Canvas { context, size in
                                            var curve = Path()
                                            curve.move(to: CGPoint(x: size.width * 0.22, y: size.height * 0.78))
                                            curve.addQuadCurve(
                                                to: CGPoint(x: size.width * 0.66, y: size.height * 0.56),
                                                control: CGPoint(x: size.width * 0.45, y: size.height * 0.80)
                                            )
                                            context.stroke(curve, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))

                                            let ripple = CGRect(x: size.width * 0.66 - 11, y: size.height * 0.56 - 11, width: 22, height: 22)
                                            context.fill(Path(ellipseIn: ripple), with: .color(theme.accent.opacity(0.24)))
                                            context.stroke(Path(ellipseIn: ripple), with: .color(theme.accent), lineWidth: 1.5)
                                        }
                                        .allowsHitTesting(false)
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                            .background(Color(ferroHex: "#10151f"))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                            .padding(24)

                            if model.activeVideoURL == nil && model.videoWebcamLayout != "Hidden" {
                                Circle()
                                    .fill(Color(ferroHex: "#1e293b"))
                                    .frame(width: 64, height: 64)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 2))
                                    .overlay(Image(systemName: "person.fill").font(.system(size: 26)).foregroundStyle(.white.opacity(0.75)))
                                    .padding(34)
                            }
                        }
                        .frame(maxWidth: 640, maxHeight: 330)
                        .padding(24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)

                    // 4-Track Non-Destructive Interactive Timeline
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            FerroActionButton(title: model.isRecording ? "■ Stop" : "● Record", height: 26) {
                                model.toggleRecordingState()
                            }
                            .accessibilityLabel(model.isRecording ? "Stop Recording" : "Start Recording")
                            FerroActionButton(title: model.videoIsPlaying ? "❚❚ Pause" : "▶ Play", height: 26) {
                                model.videoIsPlaying.toggle()
                            }
                            FerroActionButton(title: "Split", height: 26) {
                                let frac = max(0.05, min(0.95, model.videoPlayheadFraction))
                                if !clipSplitFractions.contains(where: { abs($0 - frac) < 0.03 }) {
                                    clipSplitFractions.append(frac)
                                    clipSplitFractions.sort()
                                }
                                model.splitTimelineClip()
                            }
                            FerroDropdown(
                                selection: $model.videoPlaybackSpeed,
                                options: ["0.5×", "1.0×", "1.5×", "2.0×"],
                                label: { "Speed \($0)" },
                                minWidth: 96,
                                height: 26
                            )
                            FerroActionButton(title: "Add Zoom", height: 26) {
                                model.addVideoZoomKeyframe()
                            }
                            Spacer()
                            Text("\(formatStamp(model.videoPlayheadFraction * activeDurationSec)) / \(formatStamp(activeDurationSec))")
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(theme.surface)
                        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

                        VStack(spacing: 0) {
                            timelineVideoRow
                            timelineZoomRow
                            timelineAudioRow(label: "System Audio", symbol: "speaker.wave.2", color: Color(ferroHex: "#60a5fa"), seed: 2)
                            timelineAudioRow(label: "Microphone", symbol: "mic", color: theme.success, seed: 5)
                        }
                        .overlay {
                            GeometryReader { geo in
                                let trackStart: CGFloat = 148
                                let avail = max(1, geo.size.width - trackStart - 16)
                                let x = trackStart + avail * CGFloat(model.videoPlayheadFraction)
                                ZStack(alignment: .topLeading) {
                                    // Transparent scrub hitbox over the lower track lanes (keeps Video Clip segments clickable)
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .frame(width: avail + 16, height: max(1, geo.size.height - 38))
                                        .offset(x: trackStart - 8, y: 38)
                                        .gesture(
                                            DragGesture(minimumDistance: 0)
                                                .onChanged { gesture in
                                                    isScrubbingTimeline = true
                                                    let rel = (gesture.location.x) / avail
                                                    model.videoPlayheadFraction = min(1.0, max(0.0, Double(rel)))
                                                }
                                                .onEnded { _ in
                                                    isScrubbingTimeline = false
                                                }
                                        )

                                    ZStack(alignment: .top) {
                                        Rectangle().fill(theme.accent).frame(width: 1.5, height: geo.size.height)
                                        Rectangle().fill(theme.accent).frame(width: 9, height: 6)
                                    }
                                    .offset(x: x)
                                    .allowsHitTesting(false)
                                }
                            }
                        }
                    }
                    .background(theme.canvas)
                    .overlay(alignment: .top) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                }

                // Right Auto-Polish & Export Inspector (268pt)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Auto-Polish & Export")
                        .font(theme.displayFont(13))
                        .foregroundStyle(theme.textPrimary)

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Auto-zoom on click").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroToggleSwitch(isOn: model.videoAutoZoom) { model.videoAutoZoom.toggle() }
                    }
                    HStack {
                        Text("Motion blur").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroToggleSwitch(isOn: model.videoMotionBlur) { model.videoMotionBlur.toggle() }
                    }
                    HStack {
                        Text("Click ripples & keys HUD").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroToggleSwitch(isOn: model.videoClickRipples) { model.videoClickRipples.toggle() }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Cursor Smoothing").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            Spacer()
                            Text("\(Int(model.videoCursorSmoothing * 100))%").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                        }
                        FerroSlider(value: $model.videoCursorSmoothing, in: 0...1)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Webcam Layout").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        FerroDropdown(
                            selection: $model.videoWebcamLayout,
                            options: ["Circle · Bottom Right", "Rounded · Bottom Left", "Hidden"],
                            label: { $0 },
                            fullWidth: true
                        )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Export Format").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        FerroDropdown(
                            selection: $model.videoExportFormat,
                            options: ["MP4 · H.264 Hardware", "MOV · HEVC 10-bit", "Smart GIF · Palette"],
                            label: { $0 },
                            fullWidth: true
                        )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Size Target").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        FerroDropdown(
                            selection: $model.videoSizeTarget,
                            options: ["GitHub ≤ 10 MB", "Discord ≤ 25 MB", "Original Quality"],
                            label: { $0 },
                            fullWidth: true
                        )
                    }

                    Spacer()

                    VStack(spacing: 8) {
                        FerroActionButton(
                            title: model.isRecording ? "Stop Recording" : "Export Video",
                            height: 32,
                            isPrimary: true,
                            fullWidth: true
                        ) {
                            if model.isRecording {
                                model.toggleRecordingState()
                            } else {
                                model.exportVideoStudio()
                            }
                        }
                        FerroActionButton(title: "Export Captions (.srt)", height: 28, fullWidth: true) {
                            model.exportCaptionsSrt()
                        }
                    }
                }
                .padding(16)
                .frame(width: 268)
                .background(theme.surface)
                .overlay(alignment: .leading) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var timelineVideoRow: some View {
        let liveSegments = model.activeVideoURL != nil ? model.clipTimeline.segments : []
        let boundaries = [0.0] + clipSplitFractions.sorted() + [1.0]
        let segmentCount = liveSegments.isEmpty ? max(1, boundaries.count - 1) : liveSegments.count

        return HStack(spacing: 12) {
            trackHeader("Video Clip", tag: "\(segmentCount)")
            GeometryReader { geo in
                let gap: CGFloat = 4
                let totalGap = gap * CGFloat(max(0, segmentCount - 1))
                let usable = max(1, geo.size.width - totalGap)
                if !liveSegments.isEmpty {
                    let totalDur = max(0.01, liveSegments.reduce(0.0) { $0 + $1.effectiveDurationSec })
                    HStack(spacing: gap) {
                        ForEach(Array(liveSegments.enumerated()), id: \.element.id) { idx, seg in
                            let segW = max(28, usable * CGFloat(seg.effectiveDurationSec / totalDur))
                            let rangeText = "\(formatShortSec(seg.startSec))–\(formatShortSec(seg.endSec))"
                            RoundedRectangle(cornerRadius: 4)
                                .fill(seg.isMuted ? theme.elevated.opacity(0.6) : Color(ferroHex: "#3e4e70").opacity(0.32))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(seg.isMuted ? theme.borderSubtle : Color(ferroHex: "#5d739e"), lineWidth: 1))
                                .overlay(alignment: .leading) {
                                    HStack(spacing: 4) {
                                        if seg.isMuted {
                                            Image(systemName: "speaker.slash")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(theme.textMuted)
                                        }
                                        Text("\(seg.label) (\(rangeText))")
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(seg.isMuted ? theme.textMuted : theme.textPrimary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                }
                                .frame(width: segW, height: 24)
                                .contentShape(RoundedRectangle(cornerRadius: 4))
                                .onTapGesture {
                                    model.toggleTimelineSegmentMute(id: seg.id)
                                }
                                .contextMenu {
                                    Button(seg.isMuted ? "Unmute Segment" : "Mute Segment") {
                                        model.toggleTimelineSegmentMute(id: seg.id)
                                    }
                                    Button("Delete Segment", role: .destructive) {
                                        model.removeTimelineSegment(id: seg.id)
                                    }
                                    .disabled(liveSegments.count <= 1)
                                }
                                .help("Click to toggle mute · Right-click for segment actions")
                        }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    HStack(spacing: gap) {
                        ForEach(0..<(boundaries.count - 1), id: \.self) { idx in
                            let startF = boundaries[idx]
                            let endF = boundaries[idx + 1]
                            let segW = max(24, usable * CGFloat(endF - startF))
                            let label = idx == 0 ? "Take 1 · Intro & HUD" : (idx == 1 ? "Take 2 · OAuth Flow" : "Clip \(idx + 1)")
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(ferroHex: "#3e4e70").opacity(0.32))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(ferroHex: "#5d739e"), lineWidth: 1))
                                .overlay(alignment: .leading) {
                                    Text(label)
                                        .font(theme.monoFont(10.5))
                                        .foregroundStyle(theme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .lineLimit(1)
                                }
                                .frame(width: segW, height: 24)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
    }

    private func formatShortSec(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var timelineZoomRow: some View {
        HStack(spacing: 12) {
            trackHeader("Auto-Zoom", tag: "\(model.videoZoomKeyframes.count)")
            HStack(spacing: 24) {
                ForEach(Array(model.videoZoomKeyframes.enumerated()), id: \.offset) { _, span in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(theme.accent.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.accent, lineWidth: 1))
                        .overlay(alignment: .leading) {
                            Text(span).font(theme.monoFont(10.5)).foregroundStyle(theme.textPrimary).padding(.horizontal, 8).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
    }

    private func timelineAudioRow(label: String, symbol: String, color: Color, seed: Int) -> some View {
        HStack(spacing: 12) {
            HStack {
                Text(label).font(.system(size: 11.5)).foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(theme.textMuted)
            }
            .frame(width: 124)
            if model.activeVideoURL != nil && !model.videoWaveformPeaks.isEmpty {
                LiveWaveformCanvas(peaks: model.videoWaveformPeaks, color: color)
                    .frame(height: 24)
            } else {
                FerroWaveformBar(color: color, seed: seed)
                    .frame(height: 24)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
    }

    private func trackHeader(_ label: String, tag: String) -> some View {
        HStack {
            Text(label).font(.system(size: 11.5)).foregroundStyle(theme.textSecondary)
            Spacer()
            Text(tag).font(theme.monoFont(10)).foregroundStyle(theme.textMuted)
        }
        .frame(width: 124)
    }
}

struct AiStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        VStack(spacing: 0) {
            // Sub-bar (44pt exact)
            HStack(spacing: 12) {
                FerroDropdown(
                    selection: $model.aiProviderLabel,
                    options: model.availableAiProviderLabels,
                    label: { $0 },
                    minWidth: 210,
                    height: 28
                )

                HStack(spacing: 2) {
                    segBtn("Read-Only", active: !model.aiProposeMode) { model.aiProposeMode = false }
                    segBtn("Propose", active: model.aiProposeMode) { model.aiProposeMode = true }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                Spacer()

                FerroStatusLabel(text: "Privacy Shield: 100% Offline", color: theme.success)
                Text("ACP · Claude · Codex · Ollama")
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 24)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            // Centered Thread
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Single-line Attached Context Strip (zero wrap at 1080px+)
                        HStack(spacing: 6) {
                            Text("Attached context:")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            ForEach(model.attachedAiContextLabels, id: \.self) { label in
                                contextChip(label)
                            }
                            Spacer(minLength: 6)
                            let avail = model.probedAiProviders.filter(\.isAvailable).count
                            if avail > 0 {
                                FerroCategoryTag(label: "\(avail) providers ready")
                            }
                        }

                        // Right-Aligned User Bubble
                        HStack {
                            Spacer()
                            Text(model.lastAiUserPrompt)
                                .font(.system(size: 12.5))
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .frame(maxWidth: 560, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.elevated))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
                        }

                        // Assistant Surface Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("▸ \(model.aiReasoningSummary)")
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.success)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                            Text(model.aiSummaryText)
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textPrimary)
                                .lineSpacing(3)

                            HStack(alignment: .top, spacing: 12) {
                                // Proposal 1: Demo Data Sanitizer
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("Proposal · Demo Data Sanitizer")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(theme.textPrimary)
                                        Spacer()
                                        FerroCategoryTag(label: "FERRO_PROPOSAL")
                                    }
                                    Text(verbatim: "- Acme BioLabs Inc → Northwind Demo Co\n- ryan@acme-ops.io → alex@example.dev\n- sk-live-94827… → [matched-bg blur]")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textSecondary)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                                    HStack(spacing: 8) {
                                        FerroActionButton(
                                            title: model.demoSanitizerApplied ? "Applied ✓" : "Approve & Apply",
                                            height: 28,
                                            isPrimary: !model.demoSanitizerApplied && model.pendingPipelineProposal == nil
                                        ) {
                                            model.approveDemoSanitizer()
                                        }
                                        FerroActionButton(title: "Preview Diff", height: 28) {
                                            model.runOfflineAiHelper(mode: "before_after")
                                        }
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.canvas.opacity(0.6)))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                                // Proposal 2: 5-Step SOP Guide
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("Proposal · 5-Step SOP Guide")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(theme.textPrimary)
                                        Spacer()
                                        FerroCategoryTag(label: "Markdown + PNG")
                                    }
                                    Text(verbatim: "1. Open Storage Providers (00:08)\n2. Click Sign In on OneDrive (00:22)\n3. Confirm PKCE browser prompt (00:44)\n4-5. Verify /Apps/FerroCapture & share")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textSecondary)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                                    HStack(spacing: 8) {
                                        FerroActionButton(title: "Export Markdown", height: 28) {
                                            model.exportSopMarkdown()
                                        }
                                        FerroActionButton(title: "Preview Guide", height: 28) {
                                            model.runOfflineAiHelper(mode: "sop")
                                        }
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.canvas.opacity(0.6)))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                            }

                            if let proposal = model.pendingPipelineProposal {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("Proposal · \(proposal.name)").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                                        Spacer()
                                        FerroCategoryTag(label: "FERRO_PROPOSAL")
                                    }
                                    Text(proposal.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "  →  "))
                                        .font(theme.monoFont(11.5))
                                        .foregroundStyle(theme.textSecondary)
                                    HStack(spacing: 8) {
                                        FerroActionButton(title: "Approve & Apply", height: 28, isPrimary: true) {
                                            model.approvePendingPipeline()
                                        }
                                        FerroActionButton(title: "Dismiss", height: 28) {
                                            model.pendingPipelineProposal = nil
                                        }
                                    }
                                }
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.canvas))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
                                .id("ai_proposal_anchor")
                            }
                        }
                        .padding(18)
                        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 980)
                    .frame(maxWidth: .infinity)
                }
                .clipped()
                .onChange(of: model.pendingPipelineProposal?.id) { _, newId in
                    guard newId != nil else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("ai_proposal_anchor", anchor: .bottom)
                    }
                }
            }

            // Bottom Docked Composer Footer (solid opaque dock, zero content peek/overlap)
            VStack(spacing: 0) {
                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        FerroActionButton(title: "Bug Report", height: 26) { model.runOfflineAiHelper(mode: "bug") }
                        FerroActionButton(title: "Design X-Ray", height: 26) { model.runOfflineAiHelper(mode: "xray") }
                        FerroActionButton(title: "Stacktrace Pack", height: 26) { model.runOfflineAiHelper(mode: "stack") }
                        FerroActionButton(title: "Before / After", height: 26) { model.runOfflineAiHelper(mode: "before_after") }
                        FerroActionButton(title: "Build Pipeline", height: 26) { model.buildSamplePipelineProposal() }
                        Spacer()
                        Text("0 bytes sent to cloud").font(theme.monoFont(10.5)).foregroundStyle(theme.textMuted)
                    }
                    HStack(spacing: 8) {
                        TextField("Ask AI about this capture…", text: $model.aiPrompt)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                        FerroActionButton(title: "Send", height: 32) {
                            model.submitAiPrompt()
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                .frame(maxWidth: 980)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)
            .background(theme.canvas)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func contextChip(_ label: String) -> some View {
        Text(label)
            .font(theme.monoFont(10.5))
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    private func segBtn(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: max(2, theme.radiusSm - 1)).fill(active ? theme.elevated : .clear))
        }
        .buttonStyle(.plain)
    }
}
