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
              !path.isEmpty else {
            return nil
        }
        if let cg = CaptureMemoryPool.shared.fetchDirectImage(key: path) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        guard FileManager.default.fileExists(atPath: path) else {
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
                        .font(theme.sansFont(12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: theme.radiusInner).fill(theme.elevated))
                    Button { model.navigate("studio_video") } label: {
                        Text("Video")
                            .font(theme.sansFont(12))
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
                    Text(model.studioAnnotations.isEmpty ? "No image loaded" : "\(model.studioAnnotations.count) vector layers · non-destructive")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    FerroActionButton(title: "Undo", height: 26, horizontalPadding: 8) { model.undoAnnotation() }
                        .disabled(!model.canUndo)
                        .opacity(model.canUndo ? 1.0 : 0.5)
                    FerroActionButton(title: "Redo", height: 26, horizontalPadding: 8) { model.redoAnnotation() }
                        .disabled(!model.canRedo)
                        .opacity(model.canRedo ? 1.0 : 0.5)
                    if model.selectedAnnotationId != nil {
                        FerroActionButton(title: "Delete", height: 26, horizontalPadding: 8) {
                            editingAnnotationId = nil
                            model.deleteSelectedAnnotation()
                        }
                    }
                    FerroActionButton(title: "Demo Sanitize", height: 26, horizontalPadding: 8) { model.runDemoSanitizeStudio() }
                        .disabled(!model.hasStudioImageLoaded)
                        .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
                    FerroActionButton(title: "AI Annotate", height: 26, horizontalPadding: 8) { model.runAiAnnotateStudio() }
                        .disabled(!model.hasStudioImageLoaded)
                        .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
                    FerroActionButton(
                        title: model.isRunningSmartRedact ? "Scanning…" : "Smart AI Redact",
                        height: 26,
                        horizontalPadding: 8
                    ) {
                        model.runSmartAiRedactStudio()
                    }
                    .disabled(!model.hasStudioImageLoaded || model.isRunningSmartRedact)
                    .opacity((model.hasStudioImageLoaded && !model.isRunningSmartRedact) ? 1.0 : 0.5)
                    FerroActionButton(title: "Auto-Redact Secrets", height: 26, horizontalPadding: 8) { model.autoRedactStudioSecrets() }
                        .disabled(!model.hasStudioImageLoaded)
                        .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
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
                                .font(theme.sansFont(10.5, weight: .medium))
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
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(active ? theme.accentSoft : .clear))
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
                .background(theme.rail)
                .overlay(alignment: .trailing) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }

                // Center Dot-Grid Canvas
                GeometryReader { viewport in
                    let available = CGSize(
                        width: max(160, viewport.size.width - 36),
                        height: max(160, viewport.size.height - 36)
                    )
                    ZStack {
                        FerroDotGridCanvas()
                        beautifiedStudioCanvas(availableSize: available)
                            .scaleEffect(CGFloat(model.studioZoomPercent) / 100.0)
                    }
                    .frame(width: viewport.size.width, height: viewport.size.height)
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
                    // The options scroll so that the export actions stay in view.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 13) {
                            Text("Beautifier & Export")
                                .font(theme.displayFont(13))
                                .foregroundStyle(theme.textPrimary)

                            Rectangle().fill(theme.borderSubtle).frame(height: 1)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Backdrop").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                HStack(spacing: 6) {
                                    ForEach(BackdropPreset.allCases) { preset in
                                        Button { model.beautifier.backdrop = preset } label: {
                                            RoundedRectangle(cornerRadius: theme.radiusSm)
                                                .fill(LinearGradient(colors: [Color(ferroHex: preset.startHex), Color(ferroHex: preset.endHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                                .frame(height: 24)
                                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(model.beautifier.backdrop == preset ? theme.accent : theme.borderSubtle, lineWidth: model.beautifier.backdrop == preset ? 1.5 : 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            sliderField(label: "Padding", valueText: "\(Int(model.beautifier.padding)) px", value: $model.beautifier.padding, in: 12...72)
                            sliderField(label: "Corner Radius", valueText: "\(Int(model.beautifier.cornerRadius)) px", value: $model.beautifier.cornerRadius, in: 0...24)
                            sliderField(label: "Drop Shadow", valueText: "\(Int(model.studioDropShadow))%", value: $model.studioDropShadow, in: 0...100)

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Aspect Ratio").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                FerroDropdown(
                                    selection: $model.studioAspectRatio,
                                    options: ["Auto · Source", "16 : 9 · Landscape", "4 : 3 · Docs", "1 : 1 · Square", "9 : 16 · Social"],
                                    label: { $0 },
                                    fullWidth: true
                                )
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Format & Scale").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                HStack(spacing: 6) {
                                    FerroDropdown(
                                        selection: $model.studioExportFormat,
                                        options: ["PNG", "PNG (Optimized)", "WebP (Lossless)", "HEIC (Small)", "JPEG", "PDF"],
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
                                Text("Window frame chrome").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary)
                                Spacer()
                                FerroToggleSwitch(isOn: model.beautifier.windowChrome) { model.beautifier.windowChrome.toggle() }
                            }

                            HStack {
                                Text("Smart redact faces").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                                Spacer()
                                FerroToggleSwitch(isOn: model.smartRedactIncludeFaces) { model.smartRedactIncludeFaces.toggle() }
                            }

                            if let selId = model.selectedAnnotationId,
                               let selAnn = model.studioAnnotations.first(where: { $0.id == selId }) {
                                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Layer Style").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                    HStack(spacing: 6) {
                                        ForEach(["#dc2626", "#f59e0b", "#10b981", "#3b82f6", "#e2e8f0"], id: \.self) { hex in
                                            Button {
                                                model.updateAnnotationStyle(id: selAnn.id, hexColor: hex, strokeColorHex: hex)
                                            } label: {
                                                Circle()
                                                    .fill(Color(ferroHex: hex))
                                                    .frame(width: 16, height: 16)
                                                    .overlay(Circle().strokeBorder(selAnn.hexColor == hex ? .white : .clear, lineWidth: 1.5))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        Spacer()
                                        Text(String(format: "%.1fpt", selAnn.strokeWidth ?? 2.2))
                                            .font(theme.monoFont(10))
                                            .foregroundStyle(theme.textMuted)
                                    }
                                    if selAnn.kind == .magnifyLoupe {
                                        HStack(spacing: theme.spaceXs) {
                                            Text("Zoom").font(theme.sansFont(11)).foregroundStyle(theme.textSecondary)
                                            Spacer()
                                            ForEach([1.5, 2.0, 3.0], id: \.self) { z in
                                                FerroActionButton(title: String(format: "%.1f×", z), height: 22, horizontalPadding: 6) {
                                                    model.updateAnnotationStyle(id: selAnn.id, magnifyZoom: z)
                                                }
                                            }
                                        }
                                    }
                                    if selAnn.kind == .text {
                                        HStack(spacing: theme.spaceXs) {
                                            Text("Font").font(theme.sansFont(11)).foregroundStyle(theme.textSecondary)
                                            Spacer()
                                            ForEach([12.0, 16.0, 20.0], id: \.self) { fs in
                                                FerroActionButton(title: "\(Int(fs))pt", height: 22, horizontalPadding: 6) {
                                                    model.updateAnnotationStyle(id: selAnn.id, fontSize: fs)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            if let textAnn = selectedTextAnnotation {
                                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Callout Text").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                    HStack(spacing: 6) {
                                        TextField("Callout text…", text: $annotationTextDraft)
                                            .textFieldStyle(.plain)
                                            .font(theme.sansFont(12))
                                            .foregroundStyle(theme.textPrimary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 26)
                                            .ferroField()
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
                                        Text("Crop Region").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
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
                        }
                    }

                    VStack(spacing: theme.spaceSm) {
                        if !model.hasStudioImageLoaded {
                            Text("Load or capture an image to export or upload")
                                .font(theme.sansFont(11))
                                .foregroundStyle(theme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        FerroActionButton(
                            title: "Export & Copy",
                            height: 32,
                            isPrimary: model.hasStudioImageLoaded,
                            fullWidth: true
                        ) {
                            model.exportImageStudio()
                        }
                        .disabled(!model.hasStudioImageLoaded)
                        .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
                        HStack(spacing: 6) {
                            FerroActionButton(title: "Google Drive", height: 28, fullWidth: true) {
                                model.uploadStudioToProvider(.googleDrive)
                            }
                            .disabled(!model.hasStudioImageLoaded)
                            .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
                            FerroActionButton(title: "Google Photos", height: 28, fullWidth: true) {
                                model.uploadStudioToProvider(.googlePhotos)
                            }
                            .disabled(!model.hasStudioImageLoaded)
                            .opacity(model.hasStudioImageLoaded ? 1.0 : 0.5)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, theme.spaceLg)
                .frame(width: 268)
                .background(theme.surface)
                .overlay(alignment: .leading) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func beautifiedStudioCanvas(availableSize: CGSize) -> some View {
        let shadowAlpha = min(1.0, max(0.0, model.beautifier.dropShadow)) * 0.65
        let pad = CGFloat(model.beautifier.padding) * 0.85
        let chromeHeight: CGFloat = model.beautifier.windowChrome ? 30 : 0
        let loadedImg = activeVaultImage
        let targetAspect = StudioAspectRatio.from(displayLabel: model.studioAspectRatio).ratio

        if model.isShowingVisualDiff {
            visualDiffCanvas(availableSize: availableSize)
        } else if let img = loadedImg {
            let fitted = StudioViewportSizing.fittedCardSize(
                mediaSize: img.size,
                availableSize: availableSize,
                padding: pad,
                chromeHeight: chromeHeight,
                forcedAspectRatio: targetAspect
            )
            let windowTitle = model.activeStudioImagePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            ZStack {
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
                            }
                            Text(windowTitle)
                                .font(theme.monoFont(11))
                                .foregroundStyle(Color(ferroHex: "#94a3b8"))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.horizontal, 120)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: chromeHeight)
                        .background(Color(ferroHex: "#19202e"))
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                    }

                    ZStack(alignment: .topLeading) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(width: fitted.mediaSize.width, height: fitted.mediaSize.height)
                            .background(Color(ferroHex: "#0f141e"))

                        // Interactive vector annotation layers
                        interactiveAnnotationOverlay(size: fitted.mediaSize)

                        // Live drag-to-place ghost outline
                        if let start = dragStartNorm, let current = dragCurrentNorm,
                           let drawKind = activeDrawKind {
                            dragPreviewShape(kind: drawKind, start: start, end: current, size: fitted.mediaSize)
                        }
                    }
                    .frame(width: fitted.mediaSize.width, height: fitted.mediaSize.height)
                    .contentShape(Rectangle())
                    .gesture(canvasDrawGesture(size: fitted.mediaSize))
                }
                .clipShape(RoundedRectangle(cornerRadius: CGFloat(model.beautifier.cornerRadius)))
                .overlay(RoundedRectangle(cornerRadius: CGFloat(model.beautifier.cornerRadius)).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .padding(pad)
            }
            .frame(width: fitted.cardSize.width, height: fitted.cardSize.height)
        } else {
            imageStudioEmptyState
        }
    }

    private var imageStudioEmptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(theme.textMuted)
            VStack(spacing: theme.spaceXs) {
                Text("No image loaded")
                    .font(theme.displayFont(16))
                    .foregroundStyle(theme.textPrimary)
                Text("Capture a region or open an image file to annotate, redact, and export.")
                    .font(theme.sansFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            HStack(spacing: theme.spaceSm) {
                FerroActionButton(title: "Capture Region", height: 30, isPrimary: true) {
                    model.triggerCapture(mode: "region")
                }
                FerroActionButton(title: "Open Image", height: 30) {
                    model.chooseStudioImage()
                }
                if let latest = model.latestVaultImageEntry {
                    FerroActionButton(title: "Load Latest Vault Item", height: 30) {
                        model.openEntryInStudio(latest)
                    }
                }
            }
        }
        .padding(32)
        .frame(maxWidth: 540)
        .background(RoundedRectangle(cornerRadius: theme.radiusLg).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusLg).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    private func visualDiffCanvas(availableSize: CGSize) -> some View {
        VStack(spacing: theme.spaceMd) {
            HStack(spacing: 10) {
                Text("Visual Diff")
                    .font(theme.displayFont(14))
                    .foregroundStyle(theme.textPrimary)
                if let res = model.visualDiffResult {
                    FerroStatusLabel(
                        text: String(format: "%.2f%% diff · %d px", res.diffPercent, res.changedPixelCount),
                        color: res.changedPixelCount == 0 ? theme.success : theme.warning
                    )
                }
                Spacer()
                FerroDropdown(
                    selection: Binding<VisualDiffMode>(
                        get: { model.visualDiffMode },
                        set: { model.visualDiffMode = $0; model.refreshVisualDiff() }
                    ),
                    options: VisualDiffMode.allCases,
                    label: { mode in
                        switch mode {
                        case .curtainSplit: return "Curtain Split"
                        case .sideBySide: return "Side by Side"
                        case .heatmapOverlay: return "Heatmap Overlay"
                        }
                    },
                    minWidth: 130,
                    height: 26
                )
                FerroActionButton(title: "Export Card", height: 26, horizontalPadding: 8) {
                    model.exportVisualDiffCard()
                }
                FerroActionButton(title: "Close", height: 26, horizontalPadding: 8) {
                    model.closeVisualDiff()
                }
            }
            .padding(.horizontal, 14)

            if let card = model.visualDiffComparisonImage {
                Image(decorative: card, scale: 1.0)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: availableSize.width - 20, maxHeight: availableSize.height - 96)
                    .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            } else {
                Text("Comparing captures…")
                    .font(theme.monoFont(12))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if model.visualDiffMode == .curtainSplit {
                HStack(spacing: 10) {
                    Text("Split")
                        .font(theme.sansFont(11, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                    FerroSlider(
                        value: Binding<Double>(
                            get: { model.visualDiffSplitFraction },
                            set: { model.visualDiffSplitFraction = $0; model.refreshVisualDiff() }
                        ),
                        in: 0.05...0.95
                    )
                    Text("\(Int((model.visualDiffSplitFraction * 100).rounded()))%")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.vertical, theme.spaceMd)
        .frame(maxWidth: availableSize.width, maxHeight: availableSize.height)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    private var activeDrawKind: AnnotationKind? {
        switch model.activeStudioTool {
        case .arrow: return .arrow
        case .step: return .stepBadge
        case .rect: return .rectangle
        case .text: return .text
        case .redact: return .blurRedact
        case .spotlight: return .spotlight
        case .loupe: return .magnifyLoupe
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

        // Snap alignment guide lines rendered while dragging layers
        ForEach(Array(model.activeSnapGuides.enumerated()), id: \.offset) { _, guide in
            if guide.axis == .vertical {
                Rectangle()
                    .fill(theme.accent.opacity(0.85))
                    .frame(width: 1, height: size.height)
                    .position(x: CGFloat(guide.position) * size.width, y: size.height * 0.5)
                    .allowsHitTesting(false)
            } else {
                Rectangle()
                    .fill(theme.accent.opacity(0.85))
                    .frame(width: size.width, height: 1)
                    .position(x: size.width * 0.5, y: CGFloat(guide.position) * size.height)
                    .allowsHitTesting(false)
            }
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
                case .magnifyLoupe:
                    let d = min(w, h)
                    let strokeColor = ann.strokeColorHex.map { Color(ferroHex: $0) } ?? accent
                    Circle()
                        .fill(Color.black.opacity(0.14))
                        .overlay(Circle().strokeBorder(strokeColor, lineWidth: CGFloat(ann.strokeWidth ?? 2.2)))
                        .frame(width: d, height: d)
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
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                            .padding(-3)
                        let handleCoords: [(String, CGFloat, CGFloat)] = [
                            ("tl", 0, 0),
                            ("tr", 1, 0),
                            ("bl", 0, 1),
                            ("br", 1, 1),
                        ]
                        ForEach(handleCoords, id: \.0) { _, cx, cy in
                            Circle()
                                .fill(Color.white)
                                .overlay(Circle().strokeBorder(theme.accent, lineWidth: 1.5))
                                .frame(width: 8, height: 8)
                                .offset(
                                    x: (cx - 0.5) * (w + 6),
                                    y: (cy - 0.5) * (h + 6)
                                )
                                .gesture(
                                    DragGesture(minimumDistance: 1)
                                        .onChanged { drag in
                                            let pt = CGPoint(x: ann.x + Double(cx) * abs(ann.width), y: ann.y + Double(cy) * abs(ann.height))
                                            let curRect = CGRect(x: ann.x, y: ann.y, width: abs(ann.width), height: abs(ann.height))
                                            let handle = CanvasHandleHitTest.hitTest(point: pt, in: curRect, tolerance: 0.08) ?? .bottomRight
                                            let dx = Double(drag.translation.width / max(1, size.width))
                                            let dy = Double(drag.translation.height / max(1, size.height))
                                            var next = curRect
                                            switch handle {
                                            case .topLeft:
                                                next.origin.x += CGFloat(dx)
                                                next.origin.y += CGFloat(dy)
                                                next.size.width -= CGFloat(dx)
                                                next.size.height -= CGFloat(dy)
                                            case .topRight:
                                                next.origin.y += CGFloat(dy)
                                                next.size.width += CGFloat(dx)
                                                next.size.height -= CGFloat(dy)
                                            case .bottomLeft:
                                                next.origin.x += CGFloat(dx)
                                                next.size.width -= CGFloat(dx)
                                                next.size.height += CGFloat(dy)
                                            case .bottomRight:
                                                next.size.width += CGFloat(dx)
                                                next.size.height += CGFloat(dy)
                                            }
                                            model.resizeAnnotation(id: ann.id, rect: next)
                                        }
                                )
                        }
                    }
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
                        let rawNx = min(0.95, max(0.0, Double(origin.x) + Double(drag.translation.width / max(1, size.width))))
                        let rawNy = min(0.95, max(0.0, Double(origin.y) + Double(drag.translation.height / max(1, size.height))))
                        let current = model.studioAnnotations[idx]
                        let siblings = model.studioAnnotations
                            .filter { $0.id != current.id }
                            .map { CGRect(x: $0.x, y: $0.y, width: abs($0.width), height: abs($0.height)) }
                        let snapped = CanvasSnapEngine.snap(
                            rect: CGRect(x: rawNx, y: rawNy, width: abs(current.width), height: abs(current.height)),
                            siblings: siblings
                        )
                        model.activeSnapGuides = snapped.guides
                        model.studioAnnotations[idx] = VectorAnnotation(
                            id: current.id,
                            kind: current.kind,
                            x: Double(snapped.rect.origin.x),
                            y: Double(snapped.rect.origin.y),
                            width: current.width,
                            height: current.height,
                            text: current.text,
                            hexColor: current.hexColor,
                            strokeColorHex: current.strokeColorHex,
                            strokeWidth: current.strokeWidth,
                            fontSize: current.fontSize,
                            magnifyZoom: current.magnifyZoom
                        )
                    }
                    .onEnded { _ in
                        draggingAnnotationId = nil
                        dragInitialOrigin = nil
                        hasPushedDragUndo = false
                        model.activeSnapGuides = []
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
                Text(label).font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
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
    var onNaturalSizeLoaded: ((CGSize) -> Void)? = nil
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

    private struct VideoTrackInfo: Sendable {
        let durationSec: Double?
        let naturalSize: CGSize?
    }

    private nonisolated static func probeVideoTrackInfo(url: URL) async -> VideoTrackInfo {
        let asset = AVURLAsset(url: url)
        let durationSec: Double?
        if let cm = try? await asset.load(.duration), cm.isNumeric, cm.seconds > 0 {
            durationSec = cm.seconds
        } else {
            durationSec = nil
        }
        var naturalSize: CGSize?
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let rawSize = try? await track.load(.naturalSize),
           let transform = try? await track.load(.preferredTransform) {
            let transformed = rawSize.applying(transform)
            let resolved = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            if resolved.width > 0 && resolved.height > 0 {
                naturalSize = resolved
            }
        }
        return VideoTrackInfo(durationSec: durationSec, naturalSize: naturalSize)
    }

    private func loadDuration(for item: AVPlayerItem, into view: PlayerHostView) {
        view.durationTask?.cancel()
        let videoURL = url
        let callback = onDurationLoaded
        let sizeCallback = onNaturalSizeLoaded
        view.durationTask = Task { [weak view] in
            let info = await Self.probeVideoTrackInfo(url: videoURL)
            await MainActor.run {
                if let secs = info.durationSec {
                    view?.currentDurationSec = secs
                    callback?(secs)
                }
                if let resolved = info.naturalSize {
                    sizeCallback?(resolved)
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
    @State private var loadedDurationSec: Double?
    @State private var loadedVideoSize: CGSize?
    @State private var isScrubbingTimeline: Bool = false

    private var activeDurationSec: Double {
        guard model.activeVideoURL != nil else { return 0 }
        if let d = loadedDurationSec, d > 0 { return d }
        let timelineTotal = model.clipTimeline.totalEffectiveDurationSec
        return max(0, timelineTotal)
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
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    Text("Video")
                        .font(theme.sansFont(12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: theme.radiusInner).fill(theme.elevated))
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
                            model.activeVideoMetadataSummary = ""
                            model.videoWaveformPeaks = []
                            model.videoSystemWaveformPeaks = []
                            model.videoMicWaveformPeaks = []
                            model.videoZoomKeyframes = []
                            model.clipTimeline = ClipTimeline(sourceDurationSec: 0, segments: [])
                            loadedDurationSec = nil
                            loadedVideoSize = nil
                            model.activeVideoURL = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.plain)
                        if !model.activeVideoMetadataSummary.isEmpty {
                            Text(model.activeVideoMetadataSummary)
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text("No video loaded")
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textMuted)
                }

                Spacer()

                HStack(spacing: 6) {
                    FerroActionButton(title: "Reframe 9:16", height: 26) { model.reframeVideoVertical() }
                        .disabled(model.activeVideoURL == nil)
                        .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
                    FerroActionButton(title: "SOP", height: 26, horizontalPadding: 8) {
                        model.generateWorkflowDoc(format: .sopGuide)
                    }
                    .disabled(model.isGeneratingWorkflowDoc)
                    FerroActionButton(title: "PR Doc", height: 26, horizontalPadding: 8) {
                        model.generateWorkflowDoc(format: .prWalkthrough)
                    }
                    .disabled(model.isGeneratingWorkflowDoc)
                    FerroActionButton(title: "Bug Ticket", height: 26, horizontalPadding: 8) {
                        model.generateWorkflowDoc(format: .bugTicket)
                    }
                    .disabled(model.isGeneratingWorkflowDoc)
                    FerroActionButton(title: "Captions", height: 26, horizontalPadding: 8) { model.generateCaptions() }
                        .disabled(model.activeVideoURL == nil)
                        .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
                    FerroActionButton(title: "Remove Silence", height: 26, horizontalPadding: 8) { model.removeSilence() }
                        .disabled(model.activeVideoURL == nil)
                        .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
                }
            }
            .padding(.horizontal, 24)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    // Dot-Grid Video Preview Canvas
                    GeometryReader { viewport in
                        let reframeAspect: Double? = model.videoReframeCropNormalized != nil ? (9.0 / 16.0) : nil
                        let fitted = StudioViewportSizing.fittedCardSize(
                            mediaSize: loadedVideoSize ?? CGSize(width: 16, height: 9),
                            availableSize: CGSize(
                                width: max(160, viewport.size.width - 32),
                                height: max(160, viewport.size.height - 32)
                            ),
                            padding: 14,
                            chromeHeight: 28,
                            forcedAspectRatio: reframeAspect
                        )
                        ZStack {
                            FerroDotGridCanvas()
                            if let url = model.activeVideoURL {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(LinearGradient(colors: [Color(ferroHex: "#1c2434"), Color(ferroHex: "#3a1922")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

                                    VStack(spacing: 0) {
                                        HStack {
                                            Text(url.lastPathComponent)
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(Color(ferroHex: "#94a3b8"))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            if model.isRecording {
                                                Text("● Recording")
                                                    .font(theme.monoFont(11))
                                                    .foregroundStyle(theme.accent)
                                            } else if !model.videoReframeSummary.isEmpty {
                                                Text(model.videoReframeSummary)
                                                    .font(theme.monoFont(10.5))
                                                    .foregroundStyle(Color(ferroHex: "#34d399"))
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .frame(height: 28)
                                        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }

                                        LiveVideoPlayerSurface(
                                            url: url,
                                            isPlaying: model.videoIsPlaying,
                                            playbackRate: parsedPlaybackRate,
                                            seekFraction: model.videoPlayheadFraction,
                                            isScrubbing: isScrubbingTimeline,
                                            onDurationLoaded: { secs in
                                                loadedDurationSec = secs
                                            },
                                            onNaturalSizeLoaded: { sz in
                                                loadedVideoSize = sz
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
                                        .frame(width: fitted.mediaSize.width, height: fitted.mediaSize.height)
                                        .contentShape(Rectangle())
                                        .onTapGesture(coordinateSpace: .local) { pt in
                                            guard fitted.mediaSize.width > 1, fitted.mediaSize.height > 1 else { return }
                                            model.addVideoZoomKeyframeAtPoint(
                                                normX: Double(pt.x / fitted.mediaSize.width),
                                                normY: Double(pt.y / fitted.mediaSize.height)
                                            )
                                        }
                                    }
                                    .background(Color(ferroHex: "#10151f"))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                                    .padding(14)
                                }
                                .frame(width: fitted.cardSize.width, height: fitted.cardSize.height)
                            } else {
                                videoStudioEmptyState
                            }
                        }
                        .frame(width: viewport.size.width, height: viewport.size.height)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
                    .onChange(of: model.activeVideoURL) { _, _ in
                        loadedDurationSec = nil
                        loadedVideoSize = nil
                    }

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
                            .disabled(model.activeVideoURL == nil)
                            .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
                            FerroActionButton(title: "Split", height: 26) {
                                model.splitTimelineClip()
                            }
                            .disabled(model.activeVideoURL == nil)
                            .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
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
                            .disabled(model.activeVideoURL == nil)
                            .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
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
                            timelineAudioRow(
                                label: "System Audio",
                                symbol: "speaker.wave.2",
                                color: theme.systemAudioTrack,
                                peaks: model.videoSystemWaveformPeaks
                            )
                            timelineAudioRow(
                                label: "Microphone",
                                symbol: "mic",
                                color: theme.microphoneTrack,
                                peaks: model.videoMicWaveformPeaks
                            )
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
                    // The options scroll so that the export actions stay in view.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Auto-Polish & Export")
                                .font(theme.displayFont(13))
                                .foregroundStyle(theme.textPrimary)

                            Rectangle().fill(theme.borderSubtle).frame(height: 1)

                            HStack {
                                Text("Auto-zoom on click").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary)
                                Spacer()
                                FerroToggleSwitch(isOn: model.videoAutoZoom) { model.videoAutoZoom.toggle() }
                            }
                            HStack {
                                Text("Motion blur").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary)
                                Spacer()
                                FerroToggleSwitch(isOn: model.videoMotionBlur) { model.videoMotionBlur.toggle() }
                            }
                            HStack {
                                Text("Click ripples & keys HUD").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary)
                                Spacer()
                                FerroToggleSwitch(isOn: model.videoClickRipples) { model.videoClickRipples.toggle() }
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("Cursor Smoothing").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                    Spacer()
                                    Text("\(Int(model.videoCursorSmoothing * 100))%").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                                }
                                FerroSlider(value: $model.videoCursorSmoothing, in: 0...1)
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Webcam Layout").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                FerroDropdown(
                                    selection: $model.videoWebcamLayout,
                                    options: ["Circle · Bottom Right", "Rounded · Bottom Left", "Circle · Top Right", "Rounded · Top Left", "Hidden"],
                                    label: { $0 },
                                    fullWidth: true
                                )
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Export Format").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                FerroDropdown(
                                    selection: $model.videoExportFormat,
                                    options: ["MP4 · H.264 Hardware", "MOV · HEVC 10-bit", "Smart GIF · Palette"],
                                    label: { $0 },
                                    fullWidth: true
                                )
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Size Target").font(theme.sansFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                                FerroDropdown(
                                    selection: $model.videoSizeTarget,
                                    options: ["GitHub ≤ 10 MB", "Discord ≤ 25 MB", "Original Quality"],
                                    label: { $0 },
                                    fullWidth: true
                                )
                            }

                            Rectangle().fill(theme.borderSubtle).frame(height: 1)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Window Lock")
                                        .font(theme.sansFont(11, weight: .semibold))
                                        .foregroundStyle(theme.textSecondary)
                                    Spacer()
                                    FerroDropdown(
                                        selection: Binding<Int>(
                                            get: { model.lockedWindowID ?? 0 },
                                            set: { model.lockedWindowID = $0 == 0 ? nil : $0 }
                                        ),
                                        options: [0] + model.availableWindows.map(\.id),
                                        label: { id in
                                            if id == 0 { return "Full Display" }
                                            return model.availableWindows.first { $0.id == id }.map { "\($0.ownerName)" } ?? "Win \(id)"
                                        },
                                        minWidth: 120,
                                        height: 24
                                    )
                                    .onAppear { model.refreshAvailableWindows() }
                                }
                                if model.lockedWindowID != nil {
                                    HStack {
                                        Text("Follow across displays")
                                            .font(theme.sansFont(11.5))
                                            .foregroundStyle(theme.textPrimary)
                                        Spacer()
                                        FerroToggleSwitch(isOn: model.followWindowAcrossDisplays) {
                                            model.followWindowAcrossDisplays.toggle()
                                        }
                                    }
                                }
                            }

                            Rectangle().fill(theme.borderSubtle).frame(height: 1)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Leave out of captures")
                                    .font(theme.sansFont(11, weight: .semibold))
                                    .foregroundStyle(theme.textSecondary)
                                ForEach(model.livePrivacyRules) { rule in
                                    HStack {
                                        Text(rule.title)
                                            .font(theme.sansFont(11.5))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        FerroToggleSwitch(isOn: rule.enabled) {
                                            model.toggleLivePrivacyRule(id: rule.id)
                                        }
                                    }
                                }
                            }

                            if !model.videoCaptions.isEmpty {
                                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Captions (\(model.videoCaptions.count))")
                                            .font(theme.sansFont(11, weight: .semibold))
                                            .foregroundStyle(theme.textSecondary)
                                        Spacer()
                                        FerroActionButton(title: "+ Cue", height: 22, horizontalPadding: 6) {
                                            let start = model.videoPlayheadFraction * activeDurationSec
                                            model.insertCaptionCue(startSec: start, endSec: start + 2.0, text: "New caption")
                                        }
                                    }
                                    ForEach(model.videoCaptions.prefix(3), id: \.index) { cue in
                                        HStack(spacing: theme.spaceXs) {
                                            TextField("Caption…", text: Binding(
                                                get: { cue.text },
                                                set: { model.updateCaptionCue(index: cue.index, text: $0) }
                                            ))
                                            .textFieldStyle(.plain)
                                            .font(theme.sansFont(11))
                                            .foregroundStyle(theme.textPrimary)
                                            .padding(.horizontal, 6)
                                            .frame(height: 22)
                                            .ferroField()
                                            Button {
                                                model.deleteCaptionCue(index: cue.index)
                                            } label: {
                                                Text("×")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(theme.textMuted)
                                                    .frame(width: 18, height: 22)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    VStack(spacing: theme.spaceSm) {
                        if !model.isRecording && model.activeVideoURL == nil {
                            Text("Record or open a video to export")
                                .font(theme.sansFont(11))
                                .foregroundStyle(theme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        FerroActionButton(
                            title: model.isRecording ? "Stop Recording" : "Export Video",
                            height: 32,
                            isPrimary: model.isRecording || model.activeVideoURL != nil,
                            fullWidth: true
                        ) {
                            if model.isRecording {
                                model.toggleRecordingState()
                            } else {
                                model.exportVideoStudio()
                            }
                        }
                        .disabled(!model.isRecording && model.activeVideoURL == nil)
                        .opacity((!model.isRecording && model.activeVideoURL == nil) ? 0.5 : 1.0)
                        FerroActionButton(title: "Export Captions (.srt)", height: 28, fullWidth: true) {
                            model.exportCaptionsSrt()
                        }
                        .disabled(model.activeVideoURL == nil)
                        .opacity(model.activeVideoURL == nil ? 0.5 : 1.0)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, theme.spaceLg)
                .frame(width: 268)
                .background(theme.surface)
                .overlay(alignment: .leading) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var videoStudioEmptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "video.badge.plus")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(theme.textMuted)
            VStack(spacing: theme.spaceXs) {
                Text("No video loaded")
                    .font(theme.displayFont(16))
                    .foregroundStyle(theme.textPrimary)
                Text("Start a screen recording or open an MP4/MOV file to trim, zoom, caption, and export.")
                    .font(theme.sansFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            HStack(spacing: theme.spaceSm) {
                FerroActionButton(title: model.isRecording ? "■ Stop Recording" : "● Start Recording", height: 30, isPrimary: true) {
                    model.toggleRecordingState()
                }
                FerroActionButton(title: "Open Video", height: 30) {
                    model.chooseStudioVideo()
                }
            }
        }
        .padding(32)
        .frame(maxWidth: 540)
        .background(RoundedRectangle(cornerRadius: theme.radiusLg).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusLg).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    private var timelineVideoRow: some View {
        let liveSegments = model.activeVideoURL != nil ? model.clipTimeline.segments : []
        let segmentCount = liveSegments.count

        return HStack(spacing: 12) {
            trackHeader("Video Clip", tag: "\(segmentCount)")
            GeometryReader { geo in
                let gap: CGFloat = 4
                let totalGap = gap * CGFloat(max(0, segmentCount - 1))
                let usable = max(1, geo.size.width - totalGap)
                if !liveSegments.isEmpty {
                    let totalDur = max(0.01, liveSegments.reduce(0.0) { $0 + $1.effectiveDurationSec })
                    HStack(spacing: gap) {
                        ForEach(Array(liveSegments.enumerated()), id: \.element.id) { _, seg in
                            let segW = max(28, usable * CGFloat(seg.effectiveDurationSec / totalDur))
                            let rangeText = "\(formatShortSec(seg.startSec))–\(formatShortSec(seg.endSec))"
                            RoundedRectangle(cornerRadius: theme.radiusSm)
                                .fill(seg.isMuted ? theme.elevated.opacity(0.6) : theme.infoSoft)
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(seg.isMuted ? theme.borderSubtle : theme.info, lineWidth: 1))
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
                                .contentShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                                .onTapGesture {
                                    model.toggleTimelineSegmentMute(id: seg.id)
                                }
                                .contextMenu {
                                    Button(seg.isMuted ? "Unmute Segment" : "Mute Segment") {
                                        model.toggleTimelineSegmentMute(id: seg.id)
                                    }
                                    Menu("Segment Speed") {
                                        ForEach([0.5, 1.0, 1.5, 2.0, 4.0], id: \.self) { spd in
                                            Button(String(format: "%.1f×", spd)) {
                                                model.setTimelineSegmentSpeed(id: seg.id, speed: spd)
                                            }
                                        }
                                    }
                                    Button("Trim +0.5s Start") {
                                        model.trimTimelineSegment(id: seg.id, trimStartOffsetSec: seg.trimStartOffsetSec + 0.5, trimEndOffsetSec: seg.trimEndOffsetSec)
                                    }
                                    Button("Trim −0.5s End") {
                                        model.trimTimelineSegment(id: seg.id, trimStartOffsetSec: seg.trimStartOffsetSec, trimEndOffsetSec: seg.trimEndOffsetSec + 0.5)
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
                    Text("No clip loaded")
                        .font(theme.monoFont(10.5))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderRow).frame(height: 1) }
    }

    private func formatShortSec(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var timelineZoomRow: some View {
        HStack(spacing: 12) {
            trackHeader("Auto-Zoom", tag: "\(model.videoZoomKeyframes.count)")
            if model.videoZoomKeyframes.isEmpty {
                Text("No zoom keyframes")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 24) {
                    ForEach(Array(model.videoZoomKeyframes.enumerated()), id: \.offset) { _, span in
                        RoundedRectangle(cornerRadius: theme.radiusSm)
                            .fill(theme.accentSoft)
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.accent, lineWidth: 1))
                            .overlay(alignment: .leading) {
                                Text(span).font(theme.monoFont(10.5)).foregroundStyle(theme.textPrimary).padding(.horizontal, 8).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderRow).frame(height: 1) }
    }

    private func timelineAudioRow(label: String, symbol: String, color: Color, peaks: [Float]) -> some View {
        HStack(spacing: 12) {
            HStack {
                Text(label).font(theme.sansFont(11.5)).foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(theme.textMuted)
            }
            .frame(width: 124)
            if model.activeVideoURL != nil && !peaks.isEmpty {
                LiveWaveformCanvas(peaks: peaks, color: color)
                    .frame(height: 24)
            } else {
                Text(model.activeVideoURL == nil ? "No video loaded" : "No audio track")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderRow).frame(height: 1) }
    }

    private func trackHeader(_ label: String, tag: String) -> some View {
        HStack {
            Text(label).font(theme.sansFont(11.5)).foregroundStyle(theme.textSecondary)
            Spacer()
            Text(tag).font(theme.monoFont(10)).foregroundStyle(theme.textMuted)
        }
        .frame(width: 124)
    }
}

struct AiStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private var displayedAssistantText: String {
        let draft = model.aiDraft.visibleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty || model.aiDraft.isActive {
            return model.aiDraft.visibleText
        }
        return model.aiSummaryText
    }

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

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    FerroToggleSwitch(isOn: model.aiOfflineOnly) {
                        model.aiOfflineOnly.toggle()
                    }
                    .accessibilityLabel("Offline-only mode")
                    FerroStatusLabel(
                        text: AiComposerPolicy.offlineStatusLabel(offlineOnly: model.aiOfflineOnly),
                        color: model.aiOfflineOnly ? theme.success : theme.warning
                    )
                }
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
                            if model.aiSources.isEmpty {
                                Text("No capture attached").foregroundStyle(theme.textMuted)
                            } else {
                                Menu {
                                    ForEach(model.aiSources) { source in
                                        Button(source.title) { model.showInVault([source]) }
                                    }
                                } label: {
                                    Label(model.aiSources.count == 1 ? (model.aiSources.first?.title ?? "Source") :
                                            "\(model.aiSources.count) sources", systemImage: "paperclip")
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                .frame(maxWidth: 340)
                                .help("Show a source in Vault")
                            }
                            Spacer(minLength: 6)
                            let avail = model.probedAiProviders.filter(\.isAvailable).count
                            if avail > 0 {
                                FerroCategoryTag(label: "\(avail) providers ready")
                            }
                        }

                        // Right-Aligned User Bubble (only when user submitted or triggered a prompt)
                        if !model.lastAiUserPrompt.isEmpty {
                            HStack {
                                Spacer()
                                Text(model.lastAiUserPrompt)
                                    .font(theme.sansFont(12.5))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, theme.spaceLg)
                                    .padding(.vertical, theme.spaceMd)
                                    .frame(maxWidth: 560, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
                            }
                        }

                        // Assistant Surface Card
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: theme.spaceSm) {
                                Text("▸ \(model.aiDraft.traceLabel)")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(model.aiDraft.isActive ? theme.warning : theme.success)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if model.aiDraft.isActive {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                            }
                            .padding(.horizontal, theme.spaceMd)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(model.aiDraft.isActive ? theme.warningSoft : theme.successSoft))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                            Text(displayedAssistantText.isEmpty && model.aiDraft.isActive ? "Waiting for first token…" : displayedAssistantText)
                                .font(theme.sansFont(13))
                                .foregroundStyle(displayedAssistantText.isEmpty ? theme.textMuted : theme.textPrimary)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if !model.aiDraft.proposals.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(Array(model.aiDraft.proposals.enumerated()), id: \.element.id) { idx, proposal in
                                        proposalCard(proposal, isPrimaryCta: idx == 0)
                                    }
                                }
                                .id("ai_proposal_anchor")
                            } else {
                                // Clean compact starter hints when no pending proposals exist
                                HStack(spacing: theme.spaceSm) {
                                    Text("Quick proposals:")
                                        .font(theme.sansFont(11.5))
                                        .foregroundStyle(theme.textMuted)
                                    FerroActionButton(title: "Demo Sanitizer", height: 26) {
                                        model.triggerProposalStarter(kind: .demoSanitize)
                                    }
                                    FerroActionButton(title: "5-Step SOP Guide", height: 26) {
                                        model.triggerProposalStarter(kind: .sopGuide)
                                    }
                                    FerroActionButton(title: "Build Pipeline", height: 26) {
                                        model.triggerProposalStarter(kind: .pipeline)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(18)
                        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                    .padding(.horizontal, theme.spaceXl)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 980)
                    .frame(maxWidth: .infinity)
                }
                .clipped()
                .onChange(of: model.aiDraft.proposals.last?.id) { _, newId in
                    guard newId != nil else { return }
                    withAnimation(theme.fastAnimation) {
                        proxy.scrollTo("ai_proposal_anchor", anchor: .bottom)
                    }
                }
            }

            // Bottom Docked Composer Footer (solid opaque dock, zero content peek/overlap)
            VStack(spacing: 0) {
                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                VStack(spacing: theme.spaceSm) {
                    HStack(spacing: theme.spaceSm) {
                        FerroActionButton(title: "Ask AI: Last 30s", height: 26) { model.askAiAboutLastReplay() }
                        FerroActionButton(title: "Bug Report", height: 26) { model.runOfflineAiHelper(mode: "bug") }
                        FerroActionButton(title: "Design X-Ray", height: 26) { model.runOfflineAiHelper(mode: "xray") }
                        FerroActionButton(title: "Stacktrace Pack", height: 26) { model.runOfflineAiHelper(mode: "stack") }
                        FerroActionButton(title: "Before / After", height: 26) { model.runOfflineAiHelper(mode: "before_after") }
                        FerroActionButton(title: "Build Pipeline", height: 26) { model.buildSamplePipelineProposal() }
                        Spacer(minLength: 6)
                        Text(model.aiComposerFooterNote)
                            .font(theme.monoFont(10.5))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }
                    HStack(spacing: theme.spaceSm) {
                        TextField("Ask AI about this capture…", text: $model.aiPrompt)
                            .textFieldStyle(.plain)
                            .font(theme.sansFont(12.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .ferroField()
                            .onSubmit {
                                model.submitAiPrompt()
                            }
                        if model.aiDraft.isActive {
                            FerroActionButton(title: "Stop", height: 32) {
                                model.stopAiStream()
                            }
                        }
                        FerroActionButton(title: "Clear", height: 32) {
                            model.clearAiThread()
                        }
                        FerroActionButton(
                            title: "Send",
                            height: 32,
                            isPrimary: model.aiDraft.proposals.isEmpty && !model.aiDraft.isActive
                        ) {
                            model.submitAiPrompt()
                        }
                    }
                }
                .padding(theme.spaceMd)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                .frame(maxWidth: 980)
                .padding(.horizontal, theme.spaceXl)
                .padding(.vertical, theme.spaceMd)
            }
            .frame(maxWidth: .infinity)
            .background(theme.canvas)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func proposalCard(_ proposal: FerroCaptureProposal, isPrimaryCta: Bool) -> some View {
        VStack(alignment: .leading, spacing: theme.spaceSm) {
            HStack(spacing: theme.spaceSm) {
                Text("Proposal · \(proposal.title)")
                    .font(theme.sansFont(12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                FerroCategoryTag(label: proposal.kind.rawValue)
            }
            Text(proposal.summary)
                .font(theme.sansFont(11.5))
                .foregroundStyle(theme.textSecondary)
            if !proposal.changes.isEmpty {
                Text(proposal.changes.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
            HStack(spacing: theme.spaceSm) {
                FerroActionButton(title: "Approve & Apply", height: 28, isPrimary: isPrimaryCta) {
                    model.approveProposal(proposal)
                }
                FerroActionButton(title: "Dismiss", height: 28) {
                    model.dismissProposal(proposal.id)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.canvas.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
    }

    private func contextChip(_ label: String) -> some View {
        Text(label)
            .font(theme.monoFont(10.5))
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.badgeRadius).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    private func segBtn(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(theme.sansFont(12, weight: .medium))
                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: theme.radiusInner).fill(active ? theme.elevated : .clear))
        }
        .buttonStyle(.plain)
    }
}
