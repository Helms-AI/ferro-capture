import FerroCaptureKit
import ServiceManagement

/// What macOS itself says, so that a switch never shows a wish as a fact.
protocol MacStateReading: Sendable {
    var opensAtLogin: Bool { get }
    var hidesDesktopIcons: Bool { get }
}

struct LiveMacState: MacStateReading {
    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var hidesDesktopIcons: Bool { CaptureEngine.areDesktopIconsHidden() }
}
