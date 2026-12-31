import AppKit
import Carbon
import FerroCaptureKit
import os
import SwiftUI

/// Registers and dispatches all 23 `HotkeyAction` bindings via Carbon (`RegisterEventHotKey`),
/// plus a live local keystroke capture monitor for Settings keycap rebinding (`Esc` cancels).
@MainActor
public final class GlobalHotkeyManager {
    /// Carbon signature `"FCAP"` identifying FerroCapture global hotkeys.
    private static let hotKeySignature = OSType(0x4643_4150)

    /// Thread-safe handle box storing Carbon opaque handle addresses as `UInt` so Swift 6 `Sendable` stays strict.
    private final class RegistrationBox: @unchecked Sendable {
        struct State: Sendable {
            var refBits: [UInt] = []
            var handlerBits: UInt?
        }
        private let lock = OSAllocatedUnfairLock(initialState: State())

        func installHandler(_ handler: EventHandlerRef) {
            let newBits = UInt(bitPattern: handler)
            let oldBits = lock.withLock { state -> UInt? in
                let prev = state.handlerBits
                state.handlerBits = newBits
                return prev
            }
            if let oldBits, let old = EventHandlerRef(bitPattern: oldBits) {
                RemoveEventHandler(old)
            }
        }

        func appendRef(_ ref: EventHotKeyRef) {
            let bits = UInt(bitPattern: ref)
            lock.withLock { state in
                state.refBits.append(bits)
            }
        }

        func unregisterRefsOnly() {
            let bitsList = lock.withLock { state -> [UInt] in
                let old = state.refBits
                state.refBits.removeAll()
                return old
            }
            for bits in bitsList {
                if let ref = EventHotKeyRef(bitPattern: bits) {
                    UnregisterEventHotKey(ref)
                }
            }
        }

        func teardownAll() {
            let (bitsList, handlerBits) = lock.withLock { state -> ([UInt], UInt?) in
                let oldRefs = state.refBits
                let oldHandler = state.handlerBits
                state.refBits.removeAll()
                state.handlerBits = nil
                return (oldRefs, oldHandler)
            }
            for bits in bitsList {
                if let ref = EventHotKeyRef(bitPattern: bits) {
                    UnregisterEventHotKey(ref)
                }
            }
            if let handlerBits, let handler = EventHandlerRef(bitPattern: handlerBits) {
                RemoveEventHandler(handler)
            }
        }

        var hasHandler: Bool {
            lock.withLock { $0.handlerBits != nil }
        }
    }

    public static let shared = GlobalHotkeyManager()

    public var onAction: (@MainActor (HotkeyAction) -> Void)?
    public var onPipelineAction: (@MainActor (String) -> Void)?
    public var onCaptureStateChanged: (@MainActor (Bool) -> Void)?
    public var onRegistrationChanged: (@MainActor () -> Void)?
    public private(set) var registeredCount: Int = 0
    public private(set) var skippedConflicts: [String] = []
    public private(set) var registrationStates: [HotkeyAction: HotkeyRegistrationState] = [:]
    public private(set) var pipelineRegistrationStates: [String: HotkeyRegistrationState] = [:]
    public private(set) var isCapturingKey: Bool = false

    private let box = RegistrationBox()
    private var idToAction: [UInt32: HotkeyAction] = [:]
    private var idToPipelineId: [UInt32: String] = [:]
    private var lastRegistry: HotkeyRegistry?
    private var lastPipelines: [PipelineDefinition] = []
    private var keyMonitor: Any?
    private var pendingCapture: ((String) -> Void)?
    private var pendingClear: (() -> Void)?
    private var pendingModifiersChanged: ((String) -> Void)?
    private var pendingCancel: (() -> Void)?

    public init() {}

    deinit {
        box.teardownAll()
    }

    /// Registers all macOS-compatible bindings in `registry` and enabled `pipelines` (idempotent; safely replaces prior bindings).
    public func register(registry: HotkeyRegistry, pipelines: [PipelineDefinition] = []) {
        lastRegistry = registry
        lastPipelines = pipelines
        guard !isCapturingKey else { return }
        applyRegistration(registry: registry, pipelines: pipelines)
    }

    /// Re-registers the most recently supplied `HotkeyRegistry` and custom pipelines.
    public func reregister() {
        guard let lastRegistry, !isCapturingKey else { return }
        applyRegistration(registry: lastRegistry, pipelines: lastPipelines)
    }

    /// Unregisters every active Carbon hotkey ref and removes the event handler.
    public func unregisterAll() {
        cancelKeyCapture(notify: false)
        idToAction.removeAll()
        idToPipelineId.removeAll()
        registeredCount = 0
        skippedConflicts.removeAll()
        registrationStates.removeAll()
        pipelineRegistrationStates.removeAll()
        box.teardownAll()
        onRegistrationChanged?()
    }

    /// Begins capturing the next keystroke chord via both a local `NSEvent` monitor and
    /// `HotkeyCaptureResponderView.performKeyEquivalent(with:)` so `⌘`-key chords are always captured.
    /// Suspends global hotkeys while active so bound chords like `⇧⌘4` can be rebound cleanly.
    /// Bare `Delete` / `ForwardDelete` invokes `onClear` to unbind; `Esc` cancels and restores bindings.
    public func beginKeyCapture(
        onCapture: @escaping @MainActor (String) -> Void,
        onClear: (@MainActor () -> Void)? = nil,
        onModifiersChanged: (@MainActor (String) -> Void)? = nil,
        onCancel: @escaping @MainActor () -> Void
    ) {
        cancelKeyCapture(notify: false)
        isCapturingKey = true
        pendingCapture = onCapture
        pendingClear = onClear
        pendingModifiersChanged = onModifiersChanged
        pendingCancel = onCancel
        // Suspend active global hotkeys so pressing an existing binding is captured instead of executed.
        box.unregisterRefsOnly()
        idToAction.removeAll()
        idToPipelineId.removeAll()
        registeredCount = 0
        onModifiersChanged?("")
        onCaptureStateChanged?(true)

        NSApp.activate(ignoringOtherApps: true)
        if let win = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(nil)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handleCapturedEvent(event) ? nil : event
        }
    }

    /// Processes a `.keyDown` or `.flagsChanged` event while key capture is active.
    /// Returns `true` when the event was consumed and should not propagate further.
    public func handleCapturedEvent(_ event: NSEvent) -> Bool {
        guard isCapturingKey else { return false }
        if event.type == .flagsChanged {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var mods: ShortcutModifiers = []
            if flags.contains(.control) { mods.insert(.control) }
            if flags.contains(.option)  { mods.insert(.option) }
            if flags.contains(.shift)   { mods.insert(.shift) }
            if flags.contains(.command) { mods.insert(.command) }
            pendingModifiersChanged?(HotkeyRegistry.formatModifierPreview(modifiers: mods))
            return false
        }
        guard event.type == .keyDown else { return false }
        if event.keyCode == UInt16(kVK_Escape) {
            let cancelCb = pendingCancel
            finishKeyCapture()
            cancelCb?()
            return true
        }
        let activeMods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if (event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete)) && activeMods.isEmpty {
            let clearCb = pendingClear
            finishKeyCapture()
            clearCb?()
            return true
        }
        guard let chord = Self.shortcutString(from: event) else {
            // Swallow stray bare non-function keys while awaiting a valid chord.
            return true
        }
        let captureCb = pendingCapture
        finishKeyCapture()
        captureCb?(chord)
        return true
    }

    /// Cancels an active keystroke capture session and resumes registered global hotkeys.
    public func cancelKeyCapture() {
        cancelKeyCapture(notify: true)
    }

    private func cancelKeyCapture(notify: Bool) {
        let wasCapturing = isCapturingKey
        let cancelCb = pendingCancel
        finishKeyCapture()
        if notify && wasCapturing {
            cancelCb?()
        }
    }

    private func finishKeyCapture() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        let modsCb = pendingModifiersChanged
        pendingCapture = nil
        pendingClear = nil
        pendingModifiersChanged = nil
        pendingCancel = nil
        modsCb?("")
        if isCapturingKey {
            isCapturingKey = false
            onCaptureStateChanged?(false)
            if let lastRegistry {
                applyRegistration(registry: lastRegistry, pipelines: lastPipelines)
            }
        }
    }

    private func applyRegistration(registry: HotkeyRegistry, pipelines: [PipelineDefinition]) {
        installEventHandlerIfNeeded()
        box.unregisterRefsOnly()
        idToAction.removeAll()
        idToPipelineId.removeAll()
        skippedConflicts.removeAll()
        registrationStates.removeAll()
        pipelineRegistrationStates.removeAll()

        var seenChords = Set<String>()
        var nextId: UInt32 = 1
        var count = 0

        for binding in registry.bindings {
            let trimmed = binding.displayString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                registrationStates[binding.action] = .unbound
                continue
            }
            if HotkeyRegistry.isAppLocalOnlyShortcut(trimmed) {
                registrationStates[binding.action] = .appLocal
                continue
            }
            guard let parsed = HotkeyRegistry.parseShortcut(trimmed),
                  let keyCode = Self.carbonKeyCode(for: parsed.keyToken) else {
                registrationStates[binding.action] = .unsupportedPlatform
                continue
            }
            let canonical = HotkeyRegistry.formatShortcut(modifiers: parsed.modifiers, keyToken: parsed.keyToken)
            if !seenChords.insert(canonical).inserted {
                registrationStates[binding.action] = .duplicateConflict
                skippedConflicts.append("\(binding.action.rawValue):\(canonical)")
                continue
            }
            let carbonMods = Self.carbonModifiers(from: parsed.modifiers)
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: nextId)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                carbonMods,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                box.appendRef(ref)
                idToAction[nextId] = binding.action
                registrationStates[binding.action] = .registered
                count += 1
            } else {
                registrationStates[binding.action] = .osConflict(status)
                skippedConflicts.append("\(binding.action.rawValue):os=\(status)")
            }
            nextId += 1
        }

        let safeShareKey = HotkeyRegistry.canonicalShortcut(registry.shortcut(for: .runPipelineSafeShare))
        for pipe in pipelines {
            let trimmed = pipe.shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            guard pipe.enabled, !trimmed.isEmpty else {
                pipelineRegistrationStates[pipe.id] = .unbound
                continue
            }
            if pipe.id == "share-safe-capture",
               let safeShareKey,
               HotkeyRegistry.canonicalShortcut(trimmed) == safeShareKey {
                pipelineRegistrationStates[pipe.id] = registrationStates[.runPipelineSafeShare] ?? .unbound
                continue
            }
            if HotkeyRegistry.isAppLocalOnlyShortcut(trimmed) {
                pipelineRegistrationStates[pipe.id] = .appLocal
                continue
            }
            guard let parsed = HotkeyRegistry.parseShortcut(trimmed),
                  let keyCode = Self.carbonKeyCode(for: parsed.keyToken) else {
                pipelineRegistrationStates[pipe.id] = .unsupportedPlatform
                continue
            }
            let canonical = HotkeyRegistry.formatShortcut(modifiers: parsed.modifiers, keyToken: parsed.keyToken)
            if !seenChords.insert(canonical).inserted {
                pipelineRegistrationStates[pipe.id] = .duplicateConflict
                skippedConflicts.append("pipeline:\(pipe.id):\(canonical)")
                continue
            }
            let carbonMods = Self.carbonModifiers(from: parsed.modifiers)
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: nextId)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                carbonMods,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                box.appendRef(ref)
                idToPipelineId[nextId] = pipe.id
                pipelineRegistrationStates[pipe.id] = .registered
                count += 1
            } else {
                pipelineRegistrationStates[pipe.id] = .osConflict(status)
                skippedConflicts.append("pipeline:\(pipe.id):os=\(status)")
            }
            nextId += 1
        }
        registeredCount = count
        onRegistrationChanged?()
    }

    private func installEventHandlerIfNeeded() {
        guard !box.hasHandler else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonEventCallback,
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        if status == noErr, let handlerRef {
            box.installHandler(handlerRef)
        }
    }

    private static let carbonEventCallback: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.hotKeySignature else {
            return OSStatus(eventNotHandledErr)
        }
        let capturedId = hotKeyID.id
        let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
        Task { @MainActor in
            manager.dispatch(hotKeyId: capturedId)
        }
        return OSStatus(noErr)
    }

    private func dispatch(hotKeyId: UInt32) {
        guard !isCapturingKey else { return }
        if let action = idToAction[hotKeyId] {
            onAction?(action)
        } else if let pipeId = idToPipelineId[hotKeyId] {
            onPipelineAction?(pipeId)
        }
    }

    // MARK: - Carbon / NSEvent Translation Tables

    private static func carbonModifiers(from modifiers: ShortcutModifiers) -> UInt32 {
        var out: UInt32 = 0
        if modifiers.contains(.control) { out |= UInt32(controlKey) }
        if modifiers.contains(.option)  { out |= UInt32(optionKey) }
        if modifiers.contains(.shift)   { out |= UInt32(shiftKey) }
        if modifiers.contains(.command) { out |= UInt32(cmdKey) }
        return out
    }

    /// Converts an `NSEvent` key-down into a canonical chord string (e.g. `⇧⌘4`, `⌘⌥P`, `F6`).
    /// Returns `nil` when no valid key/modifier combination is present.
    public static func shortcutString(from event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: ShortcutModifiers = []
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option)  { mods.insert(.option) }
        if flags.contains(.shift)   { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }

        let resolvedToken: String? = keyToken(for: event.keyCode) ?? {
            guard let chars = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
                  chars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  scalar.isASCII,
                  !scalar.properties.isWhitespace,
                  scalar.value >= 0x21 && scalar.value <= 0x7E else {
                return nil
            }
            return chars.uppercased()
        }()
        guard let token = resolvedToken else { return nil }
        let isFunctionKey = token.hasPrefix("F") && Int(token.dropFirst()) != nil
        guard !mods.isEmpty || isFunctionKey else { return nil }
        return HotkeyRegistry.formatShortcut(modifiers: mods, keyToken: token)
    }

    private static let keyCodeToToken: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "A", UInt16(kVK_ANSI_B): "B", UInt16(kVK_ANSI_C): "C",
        UInt16(kVK_ANSI_D): "D", UInt16(kVK_ANSI_E): "E", UInt16(kVK_ANSI_F): "F",
        UInt16(kVK_ANSI_G): "G", UInt16(kVK_ANSI_H): "H", UInt16(kVK_ANSI_I): "I",
        UInt16(kVK_ANSI_J): "J", UInt16(kVK_ANSI_K): "K", UInt16(kVK_ANSI_L): "L",
        UInt16(kVK_ANSI_M): "M", UInt16(kVK_ANSI_N): "N", UInt16(kVK_ANSI_O): "O",
        UInt16(kVK_ANSI_P): "P", UInt16(kVK_ANSI_Q): "Q", UInt16(kVK_ANSI_R): "R",
        UInt16(kVK_ANSI_S): "S", UInt16(kVK_ANSI_T): "T", UInt16(kVK_ANSI_U): "U",
        UInt16(kVK_ANSI_V): "V", UInt16(kVK_ANSI_W): "W", UInt16(kVK_ANSI_X): "X",
        UInt16(kVK_ANSI_Y): "Y", UInt16(kVK_ANSI_Z): "Z",
        UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3", UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7", UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_Space): "Space",
        UInt16(kVK_Return): "Return",
        UInt16(kVK_Tab): "Tab",
        UInt16(kVK_Delete): "Delete",
        UInt16(kVK_ForwardDelete): "ForwardDelete",
        UInt16(kVK_Home): "Home",
        UInt16(kVK_End): "End",
        UInt16(kVK_PageUp): "PageUp",
        UInt16(kVK_PageDown): "PageDown",
        UInt16(kVK_UpArrow): "Up",
        UInt16(kVK_DownArrow): "Down",
        UInt16(kVK_LeftArrow): "Left",
        UInt16(kVK_RightArrow): "Right",
        UInt16(kVK_ANSI_Comma): ",",
        UInt16(kVK_ANSI_Period): ".",
        UInt16(kVK_ANSI_Slash): "/",
        UInt16(kVK_ANSI_Semicolon): ";",
        UInt16(kVK_ANSI_Quote): "'",
        UInt16(kVK_ANSI_LeftBracket): "[",
        UInt16(kVK_ANSI_RightBracket): "]",
        UInt16(kVK_ANSI_Backslash): "\\",
        UInt16(kVK_ANSI_Minus): "-",
        UInt16(kVK_ANSI_Equal): "=",
        UInt16(kVK_ANSI_Grave): "`",
        UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15", UInt16(kVK_F16): "F16",
        UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18", UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20",
    ]

    private static let tokenToKeyCode: [String: UInt32] = {
        var map: [String: UInt32] = [:]
        map.reserveCapacity(keyCodeToToken.count + 4)
        for (code, token) in keyCodeToToken {
            map[token.uppercased()] = UInt32(code)
        }
        map["ENTER"] = UInt32(kVK_Return)
        map["BACKSPACE"] = UInt32(kVK_Delete)
        map["COMMA"] = UInt32(kVK_ANSI_Comma)
        return map
    }()

    private static func keyToken(for keyCode: UInt16) -> String? {
        keyCodeToToken[keyCode]
    }

    private static func carbonKeyCode(for keyToken: String) -> UInt32? {
        tokenToKeyCode[keyToken.uppercased()]
    }
}

/// First-responder AppKit view that intercepts `performKeyEquivalent` (including `⌘`-key chords like `⌘R`)
/// while `GlobalHotkeyManager` is actively capturing a shortcut.
@MainActor
public final class HotkeyCaptureResponderView: NSView {
    public override var acceptsFirstResponder: Bool { true }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if GlobalHotkeyManager.shared.handleCapturedEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if !GlobalHotkeyManager.shared.handleCapturedEvent(event) {
            super.keyDown(with: event)
        }
    }

    public override func flagsChanged(with event: NSEvent) {
        _ = GlobalHotkeyManager.shared.handleCapturedEvent(event)
        super.flagsChanged(with: event)
    }
}

/// Zero-size SwiftUI bridge claiming first responder only while key capture is active.
struct HotkeyCaptureOverlayBridge: NSViewRepresentable {
    let isActive: Bool

    func makeNSView(context: Context) -> HotkeyCaptureResponderView {
        HotkeyCaptureResponderView(frame: .zero)
    }

    func updateNSView(_ nsView: HotkeyCaptureResponderView, context: Context) {
        guard isActive else { return }
        DispatchQueue.main.async {
            if let window = nsView.window, window.firstResponder !== nsView {
                window.makeFirstResponder(nsView)
            }
        }
    }
}
