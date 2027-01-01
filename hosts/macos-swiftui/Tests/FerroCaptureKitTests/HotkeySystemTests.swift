import Foundation
import XCTest
@testable import FerroCaptureKit

final class HotkeySystemTests: XCTestCase {

    // MARK: - Canonical Normalization & Conflict Detection

    func testCanonicalShortcutNormalizesModifierOrderAndDetectsEquivalentConflicts() {
        XCTAssertEqual(HotkeyRegistry.canonicalShortcut("⌘⌥P"), "⌥⌘P")
        XCTAssertEqual(HotkeyRegistry.canonicalShortcut("⌥⌘P"), "⌥⌘P")
        XCTAssertEqual(HotkeyRegistry.canonicalShortcut("  ⌘⇧⌥⌃K  "), "⌃⌥⇧⌘K")
        XCTAssertNil(HotkeyRegistry.canonicalShortcut(""))
        XCTAssertNil(HotkeyRegistry.canonicalShortcut("   "))
        XCTAssertEqual(HotkeyRegistry.canonicalShortcut("Ctrl+Print"), "Ctrl+Print")

        var registry = HotkeyRegistry(preset: .ferro)
        XCTAssertEqual(registry.binding(for: .pinClipboard)?.displayString, "⌘⌥P")

        // Setting another action to the reversed modifier order must conflict with .pinClipboard.
        let predicted = registry.conflicts(ifSetting: .captureWindow, to: "⌥⌘P")
        XCTAssertEqual(predicted, [.pinClipboard])

        registry.updateBinding(action: .captureWindow, shortcut: "⌥⌘P")
        let conflicts = registry.detectConflicts()
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.shortcut, "⌥⌘P")
        XCTAssertEqual(Set(conflicts.first?.actions ?? []), [.captureWindow, .pinClipboard])
    }

    // MARK: - Unbinding / Clearing & Persistence Round-Trip

    func testClearBindingUnbindsExcludesConflictsOmitsFromTrayAndPersists() {
        var registry = HotkeyRegistry(preset: .ferro)
        registry.clearBinding(action: .decodeQr)

        XCTAssertEqual(registry.shortcut(for: .decodeQr), "")
        XCTAssertTrue(registry.detectConflicts().isEmpty)
        XCTAssertTrue(registry.conflicts(ifSetting: .captureWindow, to: "").isEmpty)

        // Tray menu omits shortcut subtitle when cleared
        let sections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: false,
            recentCount: 0
        )
        let decodeItem = sections.flatMap(\.items).first { $0.id == "decode_qr" }
        XCTAssertNotNil(decodeItem)
        XCTAssertNil(decodeItem?.shortcut)

        // Persistence round-trip via restore(from:) preserves cleared binding instead of resetting to default
        let profile = PersistedHotkeyProfile(preset: registry.preset, bindings: registry.bindings)
        var restored = HotkeyRegistry(preset: .ferro)
        restored.restore(from: profile)
        XCTAssertEqual(restored.shortcut(for: .decodeQr), "")
        XCTAssertEqual(restored.shortcut(for: .captureRegion), "⇧⌘4")
    }

    // MARK: - App-Local & macOS System Shortcut Classification

    func testAppLocalOnlyShortcutClassification() {
        XCTAssertTrue(HotkeyRegistry.isAppLocalOnlyShortcut("⌘,"))
        XCTAssertTrue(HotkeyRegistry.isAppLocalOnlyShortcut("⌘Q"))
        XCTAssertTrue(HotkeyRegistry.isAppLocalOnlyShortcut("⌘W"))
        XCTAssertTrue(HotkeyRegistry.isAppLocalOnlyShortcut("⌘H"))
        XCTAssertTrue(HotkeyRegistry.isAppLocalOnlyShortcut("⌘M"))

        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("⌥⌘,"))
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("⇧⌘Q"))
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("⇧⌘H"))
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("⇧⌘4"))
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("F6"))
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut(""))
    }

    func testKnownMacOSSystemShortcutNote() {
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⇧⌘4"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⌘⇧4"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⇧⌘3"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⇧⌘5"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⌃⇧⌘3"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⌃⇧⌘4"), "macOS Screenshot")
        XCTAssertEqual(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⇧⌘Q"), "macOS Log Out")

        XCTAssertNil(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⇧⌘W"))
        XCTAssertNil(HotkeyRegistry.knownMacOSSystemShortcutNote(for: "⌥⌘F"))
        XCTAssertNil(HotkeyRegistry.knownMacOSSystemShortcutNote(for: ""))
    }

    // MARK: - Registration State Contract

    func testHotkeyRegistrationStateFlagsAndLabels() {
        XCTAssertTrue(HotkeyRegistrationState.registered.isRegistered)
        XCTAssertFalse(HotkeyRegistrationState.registered.isConflict)
        XCTAssertEqual(HotkeyRegistrationState.registered.shortLabel, "Active")

        XCTAssertFalse(HotkeyRegistrationState.appLocal.isRegistered)
        XCTAssertFalse(HotkeyRegistrationState.appLocal.isConflict)
        XCTAssertEqual(HotkeyRegistrationState.appLocal.shortLabel, "App-only")

        XCTAssertEqual(HotkeyRegistrationState.unbound.shortLabel, "Not set")
        XCTAssertTrue(HotkeyRegistrationState.duplicateConflict.isConflict)
        XCTAssertEqual(HotkeyRegistrationState.duplicateConflict.shortLabel, "Duplicate")
        XCTAssertTrue(HotkeyRegistrationState.osConflict(-9868).isConflict)
        XCTAssertEqual(HotkeyRegistrationState.osConflict(-9868).shortLabel, "OS conflict")
        XCTAssertEqual(HotkeyRegistrationState.unsupportedPlatform.shortLabel, "Non-macOS")
    }

    // MARK: - Cross-Entity Pipeline Conflicts & Store Helpers

    func testDefaultPipelinesHaveZeroConflictsWithDefaultRegistry() {
        let registry = HotkeyRegistry(preset: .ferro)
        let conflicts = registry.detectPipelineConflicts(pipelines: PipelineDefinition.defaultPipelines)
        XCTAssertTrue(conflicts.isEmpty, "Expected zero default pipeline conflicts, got: \(conflicts)")
    }

    func testDetectPipelineConflictsFlagsBuiltInAndDuplicatePipelineChordsAndIgnoresDisabled() {
        let registry = HotkeyRegistry(preset: .ferro)
        let pipelines = [
            PipelineDefinition(id: "p1", name: "Collides With Window", enabled: true, steps: ["Capture Region"], shortcut: "⇧⌘W"),
            PipelineDefinition(id: "p2", name: "Dup A", enabled: true, steps: ["Capture Region"], shortcut: "⇧⌘2"),
            PipelineDefinition(id: "p3", name: "Dup B", enabled: true, steps: ["Capture Region"], shortcut: "⌘⇧2"),
            PipelineDefinition(id: "p4", name: "Disabled", enabled: false, steps: ["Capture Region"], shortcut: "⇧⌘W"),
        ]
        let conflicts = registry.detectPipelineConflicts(pipelines: pipelines)
        XCTAssertEqual(conflicts.count, 2)

        let dupConflict = conflicts.first { $0.shortcut == "⇧⌘2" }
        XCTAssertNotNil(dupConflict)
        XCTAssertEqual(Set(dupConflict?.pipelineIds ?? []), ["p2", "p3"])
        XCTAssertTrue(dupConflict?.actions.isEmpty == true)

        let builtInConflict = conflicts.first { $0.shortcut == "⇧⌘W" }
        XCTAssertNotNil(builtInConflict)
        XCTAssertEqual(builtInConflict?.pipelineIds, ["p1"])
        XCTAssertEqual(builtInConflict?.actions, [.captureWindow])
    }

    func testPipelineStoreUpdateShortcutAndNextAvailableShortcut() {
        let initial = PipelineDefinition.defaultPipelines
        let updated = PipelineStore.updateShortcut(initial, id: "quick-ocr-clipboard", shortcut: "  ⌥⌘9  ")
        XCTAssertEqual(updated.first { $0.id == "quick-ocr-clipboard" }?.shortcut, "⌥⌘9")

        let cleared = PipelineStore.updateShortcut(updated, id: "quick-ocr-clipboard", shortcut: "   ")
        XCTAssertEqual(cleared.first { $0.id == "quick-ocr-clipboard" }?.shortcut, "")

        let registry = HotkeyRegistry(preset: .ferro)
        let next = PipelineStore.nextAvailableShortcut(pipelines: initial, registry: registry)
        XCTAssertFalse(next.isEmpty)
        let withNext = initial + [
            PipelineDefinition(id: "custom-next", name: "Next", enabled: true, steps: ["Capture Region"], shortcut: next)
        ]
        XCTAssertTrue(registry.detectPipelineConflicts(pipelines: withNext).isEmpty)
    }

    func testCountActiveGlobalBindingsHandlesLinkedPipelineAndEmptyStates() {
        let registry = HotkeyRegistry(preset: .ferro)
        let safeShareShortcut = registry.shortcut(for: .runPipelineSafeShare)
        var actionStates: [HotkeyAction: HotkeyRegistrationState] = [:]
        for b in registry.bindings {
            actionStates[b.action] = (b.action == .openSettings) ? .appLocal : .registered
        }
        let pipelines = [
            PipelineDefinition(id: "share-safe-capture", name: "Share Safe", enabled: true, steps: ["Capture Region"], shortcut: safeShareShortcut),
            PipelineDefinition(id: "ai-pipe", name: "AI Pipe", enabled: true, steps: ["Capture Window"], shortcut: "⇧⌘2"),
            PipelineDefinition(id: "quick-ocr-clipboard", name: "Quick OCR", enabled: true, steps: ["Capture Region"], shortcut: "⇧⌘O"),
        ]

        // 25 built-in + 2 registered pipelines (where share-safe-capture mirrors .runPipelineSafeShare) = 26
        let pipeStatesFull: [String: HotkeyRegistrationState] = [
            "share-safe-capture": .registered,
            "ai-pipe": .registered,
            "quick-ocr-clipboard": .duplicateConflict,
        ]
        XCTAssertEqual(
            HotkeyRegistry.countActiveGlobalBindings(
                actionStates: actionStates,
                pipelineStates: pipeStatesFull,
                pipelines: pipelines,
                safeShareShortcut: safeShareShortcut
            ),
            26
        )

        // When pipelineStates is empty, never subtract 1 for share-safe-capture (must be 25, not 24!)
        XCTAssertEqual(
            HotkeyRegistry.countActiveGlobalBindings(
                actionStates: actionStates,
                pipelineStates: [:],
                pipelines: pipelines,
                safeShareShortcut: safeShareShortcut
            ),
            25
        )

        // 25 built-in + 1 duplicate pipeline (and no separate ai-pipe) = 25
        let pipeStatesDupOnly: [String: HotkeyRegistrationState] = [
            "share-safe-capture": .registered,
            "quick-ocr-clipboard": .duplicateConflict,
        ]
        XCTAssertEqual(
            HotkeyRegistry.countActiveGlobalBindings(
                actionStates: actionStates,
                pipelineStates: pipeStatesDupOnly,
                pipelines: pipelines,
                safeShareShortcut: safeShareShortcut
            ),
            25
        )
    }

    func testNextAvailableShortcutSkipsCustomPipelineAndBuiltInChords() {
        let registry = HotkeyRegistry(preset: .ferro)
        let pipelines = [
            PipelineDefinition(id: "ai-pipe-408f0d", name: "AI Custom", enabled: true, steps: ["Capture Window"], shortcut: "⇧⌘2"),
            PipelineDefinition(id: "share-safe-capture", name: "Share Safe", enabled: true, steps: ["Capture Region"], shortcut: "⇧⌘1"),
        ]
        // "⇧⌘2" is taken by AI Custom, "⇧⌘3" is taken by .captureDisplay -> must pick "⇧⌘6"
        let picked = PipelineStore.nextAvailableShortcut(pipelines: pipelines, registry: registry)
        XCTAssertEqual(picked, "⇧⌘6")

        let updated = pipelines + [
            PipelineDefinition(id: "quick-ocr-clipboard", name: "Quick OCR", enabled: true, steps: ["Capture Region"], shortcut: picked)
        ]
        XCTAssertTrue(registry.detectPipelineConflicts(pipelines: updated).isEmpty)
    }

    func testFormatModifierPreviewShowsLiveHeldModifiers() {
        XCTAssertEqual(HotkeyRegistry.formatModifierPreview(modifiers: []), "")
        XCTAssertEqual(HotkeyRegistry.formatModifierPreview(modifiers: [.command]), "⌘…")
        XCTAssertEqual(HotkeyRegistry.formatModifierPreview(modifiers: [.shift, .command]), "⇧⌘…")
        XCTAssertEqual(HotkeyRegistry.formatModifierPreview(modifiers: [.control, .option, .shift, .command]), "⌃⌥⇧⌘…")
    }

    func testCaptureRegionCanBeReboundToCommandRWithoutConflictAndPersists() {
        XCTAssertFalse(HotkeyRegistry.isAppLocalOnlyShortcut("⌘R"))
        XCTAssertEqual(HotkeyRegistry.parseShortcut("⌘R"), ParsedShortcut(modifiers: [.command], keyToken: "R"))

        var registry = HotkeyRegistry(preset: .ferro)
        XCTAssertTrue(registry.conflicts(ifSetting: .captureRegion, to: "⌘R").isEmpty)
        registry.updateBinding(action: .captureRegion, shortcut: "⌘R")
        XCTAssertEqual(registry.shortcut(for: .captureRegion), "⌘R")
        XCTAssertTrue(registry.detectConflicts().isEmpty)

        let profile = PersistedHotkeyProfile(preset: registry.preset, bindings: registry.bindings)
        var restored = HotkeyRegistry(preset: .ferro)
        restored.restore(from: profile)
        XCTAssertEqual(restored.shortcut(for: .captureRegion), "⌘R")
    }

    func testDedicatedRegionImageAndRecordHotkeysAcrossPresetsTrayAndPersistence() {
        XCTAssertEqual(HotkeyAction.captureRegionImage.rawValue, "capture_region_image")
        XCTAssertEqual(HotkeyAction.captureRegionImage.category, .still)
        XCTAssertEqual(HotkeyAction.captureRegionImage.title, "Capture Region Image")

        XCTAssertEqual(HotkeyAction.recordRegionVideo.rawValue, "record_region_video")
        XCTAssertEqual(HotkeyAction.recordRegionVideo.category, .video)
        XCTAssertEqual(HotkeyAction.recordRegionVideo.title, "Record Region Video")

        for preset in HotkeyPreset.allCases {
            let registry = HotkeyRegistry(preset: preset)
            XCTAssertEqual(registry.bindings.count, 26, "Preset \(preset) missing dedicated region bindings")
            XCTAssertEqual(registry.shortcut(for: .captureRegionImage), "⌥⌘4")
            XCTAssertEqual(registry.shortcut(for: .recordRegionVideo), "⌥⌘5")
            XCTAssertTrue(registry.detectConflicts().isEmpty, "Preset \(preset) has conflicts: \(registry.detectConflicts())")
            let pipeConflicts = registry.detectPipelineConflicts(pipelines: PipelineDefinition.defaultPipelines)
            let newActionConflicts = pipeConflicts.filter {
                $0.actions.contains(.captureRegionImage) || $0.actions.contains(.recordRegionVideo)
            }
            XCTAssertTrue(newActionConflicts.isEmpty, "Preset \(preset) new region actions conflict with default pipelines: \(newActionConflicts)")
            if preset != .cleanShot {
                XCTAssertTrue(pipeConflicts.isEmpty, "Preset \(preset) conflicts with default pipelines: \(pipeConflicts)")
            }
        }

        var registry = HotkeyRegistry(preset: .ferro)
        let sections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: false,
            recentCount: 0
        )
        let stillItems = sections.first { $0.id == "still" }?.items ?? []
        let videoItems = sections.first { $0.id == "video" }?.items ?? []
        XCTAssertEqual(stillItems.first { $0.id == "capture_region_image" }?.shortcut, "⌥⌘4")
        XCTAssertEqual(videoItems.first { $0.id == "record_region_video" }?.shortcut, "⌥⌘5")

        registry.updateBinding(action: .captureRegionImage, shortcut: "⌘R")
        registry.updateBinding(action: .recordRegionVideo, shortcut: "⇧⌘R")
        XCTAssertEqual(registry.shortcut(for: .captureRegionImage), "⌘R")
        XCTAssertEqual(registry.shortcut(for: .recordRegionVideo), "⇧⌘R")
        registry.clearBinding(action: .recordRegionVideo)
        XCTAssertEqual(registry.shortcut(for: .recordRegionVideo), "")

        let profile = PersistedHotkeyProfile(preset: registry.preset, bindings: registry.bindings)
        var restored = HotkeyRegistry(preset: .ferro)
        restored.restore(from: profile)
        XCTAssertEqual(restored.shortcut(for: .captureRegionImage), "⌘R")
        XCTAssertEqual(restored.shortcut(for: .recordRegionVideo), "")
    }
}
