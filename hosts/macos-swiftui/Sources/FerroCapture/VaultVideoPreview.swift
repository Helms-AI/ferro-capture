import AVKit
import FerroCaptureKit
import SwiftUI

@MainActor
struct VaultPlaybackSource {
    let item: AVPlayerItem
    let hasAudio: Bool
    let hasVideo: Bool
    let durationSec: Double?

    static func load(url: URL?) async -> VaultPlaybackSource? {
        guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true,
              let (audio, video) = await playableTracks(of: asset) else { return nil }
        guard audio || video else { return nil }
        let seconds = try? await asset.load(.duration).seconds
        return VaultPlaybackSource(item: AVPlayerItem(asset: asset), hasAudio: audio, hasVideo: video,
                                   durationSec: seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
    }

    /// Reads the tracks away from the main actor, because `AVAssetTrack` is not `Sendable`.
    private nonisolated static func playableTracks(of asset: AVURLAsset) async -> (audio: Bool, video: Bool)? {
        guard let tracks = try? await asset.load(.tracks) else { return nil }
        return (tracks.contains { $0.mediaType == .audio }, tracks.contains { $0.mediaType == .video })
    }
}

struct VaultVideoPreview: View {
    @Bindable var model: FerroCaptureAppModel
    let entry: VaultEntry
    let second: Double?

    var body: some View {
        RecordingInspector(model: model, entry: entry, match: second)
            .id(entry.id)
    }
}

private struct RecordingInspector: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    let entry: VaultEntry
    let match: Double?
    @State private var player: AVPlayer?
    @State private var source: VaultPlaybackSource?
    @State private var ready = false
    @State private var unavailable = false
    @State private var selectedMoment: Double?
    @State private var expanded: Set<Double> = []

    private var timeline: VaultRecordingTimeline {
        VaultRecordingTimeline(cues: entry.transcript, durationSec: source?.durationSec ?? entry.durationSec)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview
            if !entry.transcript.isEmpty {
                transcript
            } else if source?.hasAudio == true, !unavailable {
                transcription
            } else if player != nil, !unavailable {
                Text("This recording has no audio track.").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
            }
        }
        .task(id: entry.filePath) { await loadPreview() }
        .task(id: source?.item) {
            guard let item = source?.item else { return }
            for await status in item.publisher(for: \.status).values {
                guard !Task.isCancelled else { return }
                ready = status == .readyToPlay
                if status == .failed {
                    player?.pause()
                    unavailable = true
                    return
                }
            }
        }
        .onChange(of: match, initial: true) { _, value in
            if let value { seek(value) }
        }
        .onDisappear {
            player?.pause()
            player = nil
            source = nil
            ready = false
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let player, let source, ready, !unavailable {
            VaultPlaybackControls(player: player)
                .frame(maxWidth: .infinity)
                .frame(height: source.hasVideo ? 210 : 48)
                .clipShape(RoundedRectangle(cornerRadius: source.hasVideo ? theme.radiusMd : theme.radiusSm))
                .accessibilityLabel(source.hasVideo ? "Video preview" : "Audio preview")
        } else {
            Label(unavailable ? "Preview unavailable" : "Preparing preview…", systemImage: "film")
                .font(theme.sansFont(13, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 96)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.elevated))
        }
    }

    private var transcription: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.workspace.processing.contains(entry.id) {
                ProgressView("Transcribing on this Mac…").controlSize(.small)
            } else if MacPermissionsService.currentState(for: .speechRecognition) == .denied {
                Text("Allow speech recognition to index the audio on this Mac.")
                FerroActionButton(title: "Open Speech Recognition settings") {
                    model.openMacPermissionSettings(.speechRecognition)
                }
            } else {
                FerroActionButton(title: "Create transcript") {
                    model.indexRecordingSpeech(entry, duration: source?.durationSec)
                }
                Text("Recognize speech on this Mac and search the recording by time.")
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(theme.sansFont(12))
    }

    private var transcript: some View {
        let chapters = timeline.chapters
        return VStack(alignment: .leading, spacing: theme.spaceSm) {
            HStack {
                Text("Transcript").ferroHeading(14)
                Spacer()
                if chapters.count > 1 {
                    Text("\(chapters.count) chapters").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                }
            }
            ForEach(chapters) { chapter in
                if chapters.count == 1 {
                    rows(chapter)
                } else {
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded.contains(chapter.startSec) },
                        set: { visible in
                            if visible { expanded.insert(chapter.startSec) }
                            else { expanded.remove(chapter.startSec) }
                        }
                    )) {
                        rows(chapter)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(VaultSearch.time(chapter.startSec)).font(theme.monoFont(11))
                            Text(chapter.title).font(theme.labelFont(12, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func rows(_ chapter: VaultChapter) -> some View {
        VStack(alignment: .leading, spacing: theme.spaceXs) {
            ForEach(Array(chapter.cues.enumerated()), id: \.offset) { _, cue in
                let time = VaultSearch.time(cue.startSec)
                HStack(alignment: .firstTextBaseline, spacing: theme.spaceSm) {
                    if ready, !unavailable {
                        Button(time) { seek(cue.startSec) }
                            .ferroButton()
                            .accessibilityLabel("Seek to \(time)")
                            .font(theme.monoFont(11))
                            .foregroundStyle(cue.startSec == selectedMoment ? theme.selectedText(theme.textPrimary) : theme.link(or: theme.textPrimary))
                            .underline()
                    } else {
                        Text(time).font(theme.monoFont(11)).foregroundStyle(cue.startSec == selectedMoment ? theme.selectedText(theme.textMuted) : theme.textMuted)
                    }
                    Text(cue.text)
                        .foregroundStyle(cue.startSec == selectedMoment ? theme.selectedText(theme.textPrimary) : theme.textPrimary)
                        .textSelection(.enabled)
                        .font(theme.sansFont(12.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm)
                    .fill(cue.startSec == selectedMoment ? theme.selectedFill(theme.elevated) : .clear))
            }
        }
    }

    private func loadPreview() async {
        unavailable = false
        let loaded = await VaultPlaybackSource.load(url: entry.availableURL)
        guard !Task.isCancelled else { return }
        guard let loaded else { unavailable = true; return }
        source = loaded
        player = AVPlayer(playerItem: loaded.item)
        if let target = selectedMoment ?? match { seek(target) }
    }

    private func seek(_ second: Double) {
        let current = timeline
        let target = current.seekTarget(second: second)
        selectedMoment = target
        if let index = current.chapterIndex(at: target) {
            expanded.insert(current.chapters[index].startSec)
        }
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

/// Keep playback controls in layout, including for audio-only recordings.
private struct VaultPlaybackControls: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Void) {
        view.player?.pause()
        view.player = nil
    }
}

extension FerroCaptureAppModel {
    fileprivate func indexRecordingSpeech(_ entry: VaultEntry, duration: Double?) {
        guard let vault, let url = entry.availableURL, workspace.processing.insert(entry.id).inserted else { return }
        workspace.message = ""
        Task { [weak self] in
            guard let self else { return }
            defer { workspace.processing.remove(entry.id) }
            var permission = MacPermissionsService.currentState(for: .speechRecognition)
            if permission == .notDetermined {
                permission = await MacPermissionsService.requestAccess(for: .speechRecognition)
                refreshMacPermissions()
            }
            guard self.vault === vault else { return }
            guard permission == .granted else {
                workspace.message = "Speech recognition permission is required to create a transcript."
                return
            }
            let cues = await OnDeviceCaptionRecognizer.transcribe(sourceURL: url)
            guard self.vault === vault else { return }
            do {
                _ = try await Task.detached(priority: .utility) {
                    try vault.saveVaultCaptions(cues, for: entry, durationSec: duration)
                }.value
                guard self.vault === vault else { return }
                refreshLibrary()
                workspace.message = "Transcript saved and searchable in Vault."
            } catch {
                if self.vault === vault { workspace.message = error.localizedDescription }
            }
        }
    }
}
