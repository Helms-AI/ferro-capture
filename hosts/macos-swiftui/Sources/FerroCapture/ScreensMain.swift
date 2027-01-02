import AppKit
import AVFoundation
import FerroCaptureKit
import ImageIO
import SwiftUI

struct VaultScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        VaultLibrary(model: model, state: model.workspace)
            .task {
                model.workspace.loadViews(in: URL(fileURLWithPath: model.localVaultPath))
                while !Task.isCancelled {
                    model.refreshLibrary()
                    do { try await Task.sleep(for: .seconds(2)) } catch { break }
                }
            }
            .task(id: model.workspace.filter) {
                if !model.workspace.filter.query.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                }
                await model.refreshVaultResults()
            }
            .task(id: model.workspace.catalogVersion) { await model.refreshVaultResults() }
    }
}

struct VaultResultCell: View {
    @Environment(\.uiTheme) private var theme
    let hit: VaultHit
    @Bindable var model: FerroCaptureAppModel
    @Bindable var state: VaultWorkspace
    let grid: Bool
    @State private var available: Bool?
    @State private var requestDelete = false

    private var entry: VaultEntry { hit.entry }
    private var selected: Bool { state.selected.contains(hit.id) }
    private var detail: String {
        let kind = switch entry.mediaType {
        case .image: "Image"
        case .video: "Video"
        case .ocr: "Text capture"
        case .gif: "GIF"
        }
        let date = entry.vaultDate.formatted(date: .abbreviated, time: .shortened)
        let detail = entry.friendlyTitle.hasSuffix(" · \(entry.appName)") ? date : "\(entry.appName) · \(date)"
        if grid { return "\(entry.appName) · \(entry.vaultDate.formatted(date: .omitted, time: .standard))" }
        return "\(kind) · \(detail)"
    }

    private var thumbnail: some View {
        AsyncVaultThumbnailView(entry: entry)
            .frame(width: grid ? nil : 94, height: grid ? 118 : 58)
            .frame(maxWidth: grid ? .infinity : 94)
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
            .accessibilityHidden(true)
    }

    /// The color of words in this cell. The theme's selected color replaces them all.
    private func text(_ usual: Color) -> Color { selected ? theme.selectedText(usual) : usual }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if entry.isKept { Image(systemName: "bookmark.fill").foregroundStyle(text(theme.textPrimary)).accessibilityLabel("Kept") }
                Text(entry.friendlyTitle).font(theme.sansFont(13, weight: .semibold))
                    .foregroundStyle(text(theme.textPrimary)).lineLimit(1).truncationMode(.middle)
            }
            Text(detail).font(theme.sansFont(11.5)).foregroundStyle(text(theme.textSecondary))
                .lineLimit(1).truncationMode(.middle)
            if available == false {
                Text("File unavailable").font(theme.sansFont(10)).foregroundStyle(text(theme.warning))
            } else if state.processing.contains(entry.id) {
                Text("Reading text…").font(theme.sansFont(10)).foregroundStyle(text(theme.textSecondary))
            } else if !hit.reason.isEmpty {
                Text(hit.reason).font(theme.sansFont(12)).foregroundStyle(text(theme.textSecondary)).lineLimit(1).help(hit.reason)
            } else if let name = entry.sessionName {
                Text(name).font(theme.sansFont(10)).foregroundStyle(text(theme.textSecondary)).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selection: some View {
        Toggle("Select \(entry.title)", isOn: Binding(get: { selected }, set: { _ in state.toggle(hit.id) }))
            .toggleStyle(.checkbox).labelsHidden().accessibilityLabel("Select \(entry.title)")
            .background(RoundedRectangle(cornerRadius: theme.radiusXs).fill(selected ? theme.checkboxPlate : .clear).padding(-2))
    }

    var body: some View {
        Group {
            if grid {
                VStack(alignment: .leading, spacing: 10) {
                    thumbnail
                    HStack { selection; labels }
                }
            } else {
                HStack(spacing: theme.spaceMd) { selection; thumbnail; labels }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(theme.textPrimary)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(selected ? theme.selectedFill(theme.elevated) : theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(selected ? theme.borderStrong : theme.borderSubtle, lineWidth: theme.borderWidth))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.select(hit.id); state.showFullPreview = available == true }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) { state.toggle(hit.id) } else { state.select(hit.id) }
        }
        .contextMenu {
            if available == true {
                Button("Open in Studio") { model.openEntryInStudio(entry) }
                Button("Reveal in Finder") { model.revealVaultEntry(entry) }
                Button("Copy path") { model.copyVaultPath(entry) }
            }
            if !entry.ocrText.isEmpty { Button("Copy text") { model.copyVaultEntryText(entry) } }
            Button("Ask AI") { state.select(entry.id); model.askVault([entry]) }
            Divider()
            Button("Delete…", role: .destructive) { requestDelete = true }
        }
        .confirmationDialog("Remove \(entry.title)?", isPresented: $requestDelete, titleVisibility: .visible) {
            Button("Remove from Vault only") { model.deleteVaultEntry(entry, deleteFile: false) }
            if available == true && !entry.isLinked && !entry.isKept {
                Button("Move to Trash", role: .destructive) { model.deleteVaultEntry(entry) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: entry.revision) { available = entry.availableURL != nil }
    }

}

final class VaultThumbnailCache: @unchecked Sendable {
    static let shared = VaultThumbnailCache()

    private final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let lock = NSLock()
    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.countLimit = 128
        return c
    }()

    private init() {}

    func image(forPath path: String) -> CGImage? {
        lock.withLock {
            cache.object(forKey: path as NSString)?.image
        }
    }

    func set(_ image: CGImage, forPath path: String) {
        lock.withLock {
            cache.setObject(CGImageBox(image), forKey: path as NSString)
        }
    }

    func remove(forPath path: String) {
        lock.withLock {
            cache.removeObject(forKey: path as NSString)
        }
    }

    func evictAll() {
        lock.withLock {
            cache.removeAllObjects()
        }
    }

    nonisolated static func generateThumbnail(atPath path: String, mediaType: MediaType, maxPixelSize: Int = 512) async -> CGImage? {
        if let cached = shared.image(forPath: path) {
            return cached
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let cg: CGImage?
        switch mediaType {
        case .video:
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            if #available(macOS 15.0, *) {
                cg = (try? await generator.image(at: .zero))?.image
            } else {
                cg = try? generator.copyCGImage(at: .zero, actualTime: nil)
            }
        case .image, .gif, .ocr:
            cg = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
        }
        if let cg {
            shared.set(cg, forPath: path)
        }
        return cg
    }
}

struct AsyncVaultThumbnailView: View {
    let entry: VaultEntry
    @Environment(\.uiTheme) private var theme

    @State private var loadedCGImage: CGImage?

    var body: some View {
        ZStack {
            if let cg = loadedCGImage {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                theme.elevated
                Image(systemName: entry.availableURL == nil ? "doc.questionmark" : entry.mediaType == .video ? "film" : "photo")
                    .font(.title2).foregroundStyle(theme.textMuted)
            }

        }
        .task(id: entry.filePath ?? entry.id) {
            guard let path = entry.availableURL?.path else {
                loadedCGImage = nil
                return
            }
            if let cached = VaultThumbnailCache.shared.image(forPath: path) {
                loadedCGImage = cached
                return
            }
            let generated = await VaultThumbnailCache.generateThumbnail(atPath: path, mediaType: entry.mediaType)
            if !Task.isCancelled {
                loadedCGImage = generated
            }
        }
    }
}
