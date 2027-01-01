import AppKit
import CoreText
import SwiftUI

// MARK: - Bundled OFL Font Registration

enum ThemeFonts {
    nonisolated(unsafe) private static var registered = false

    static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        for name in ["Syne-Bold", "IBMPlexMono-Regular"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }
}

// MARK: - @ferro/theme@1 Token DTO & SwiftUI Environment

struct FerroThemeTokensDTO: Decodable, Sendable, Equatable {
    let id: String
    let name: String
    let isDark: Bool
    let bgCanvas: String
    let bgSurface: String
    let bgElevated: String
    let borderSubtle: String
    let borderStrong: String
    let textPrimary: String
    let textSecondary: String
    let textMuted: String
    let accent: String
    let accentFg: String
    let success: String
    let warning: String
    let danger: String
    private(set) var radiusSm: Int = 4
    private(set) var fontDisplay: String = "Syne"
    private(set) var fontMono: String = "IBM Plex Mono"
    private(set) var durFastMs: Int = 180

    enum CodingKeys: String, CodingKey {
        case id, name, accent, success, warning, danger
        case radiusSm = "radius_sm"
        case fontDisplay = "font_display"
        case fontMono = "font_mono"
        case durFastMs = "dur_fast_ms"
        case isDark = "is_dark"
        case bgCanvas = "bg_canvas"
        case bgSurface = "bg_surface"
        case bgElevated = "bg_elevated"
        case borderSubtle = "border_subtle"
        case borderStrong = "border_strong"
        case textPrimary = "text_primary"
        case textSecondary = "text_secondary"
        case textMuted = "text_muted"
        case accentFg = "accent_fg"
    }

    static let catalog: [FerroThemeTokensDTO] = [
        FerroThemeTokensDTO(id: "ferro", name: "Ferro", isDark: true, bgCanvas: "#0b0d12", bgSurface: "#131720", bgElevated: "#1c212e", borderSubtle: "#272e3f", borderStrong: "#3e4860", textPrimary: "#f1f5f9", textSecondary: "#a1adbf", textMuted: "#7c879b", accent: "#dc2626", accentFg: "#ffffff", success: "#34d399", warning: "#fbbf24", danger: "#f87171"),
        FerroThemeTokensDTO(id: "ferro-light", name: "Ferro Light", isDark: false, bgCanvas: "#f8fafc", bgSurface: "#ffffff", bgElevated: "#f1f5f9", borderSubtle: "#e2e8f0", borderStrong: "#94a3b8", textPrimary: "#0f172a", textSecondary: "#475569", textMuted: "#64748b", accent: "#b91c1c", accentFg: "#ffffff", success: "#15803d", warning: "#b45309", danger: "#b91c1c"),
        FerroThemeTokensDTO(id: "obsidian", name: "Obsidian", isDark: true, bgCanvas: "#0b0f17", bgSurface: "#121826", bgElevated: "#1b2436", borderSubtle: "#243047", borderStrong: "#3b4c6e", textPrimary: "#e6edf3", textSecondary: "#9fb0c8", textMuted: "#7c8ea8", accent: "#38bdf8", accentFg: "#08121f", success: "#34d399", warning: "#fbbf24", danger: "#f87171"),
        FerroThemeTokensDTO(id: "paper", name: "Paper", isDark: false, bgCanvas: "#f8fafc", bgSurface: "#ffffff", bgElevated: "#f1f5f9", borderSubtle: "#e2e8f0", borderStrong: "#94a3b8", textPrimary: "#0f172a", textSecondary: "#475569", textMuted: "#64748b", accent: "#1d4ed8", accentFg: "#ffffff", success: "#15803d", warning: "#b45309", danger: "#b91c1c"),
        FerroThemeTokensDTO(id: "helms", name: "Helms", isDark: true, bgCanvas: "#090d16", bgSurface: "#111827", bgElevated: "#1c2538", borderSubtle: "#263248", borderStrong: "#3f5273", textPrimary: "#f1f5f9", textSecondary: "#a5b4cf", textMuted: "#7b8ba6", accent: "#60a5fa", accentFg: "#07101f", success: "#22c55e", warning: "#f59e0b", danger: "#ef4444"),
        FerroThemeTokensDTO(id: "high-contrast", name: "High Contrast", isDark: true, bgCanvas: "#000000", bgSurface: "#0a0a0a", bgElevated: "#161616", borderSubtle: "#767676", borderStrong: "#ffffff", textPrimary: "#ffffff", textSecondary: "#e5e5e5", textMuted: "#cccccc", accent: "#ffd400", accentFg: "#000000", success: "#4ade80", warning: "#fde047", danger: "#ff6b6b", radiusSm: 2),
    ]

    static func resolve(_ id: String) -> FerroThemeTokensDTO {
        catalog.first { $0.id == id } ?? catalog[0]
    }
}

struct UiThemeStyle: Sendable, Equatable {
    let id: String
    let name: String
    let isDark: Bool
    let canvas: Color
    let surface: Color
    let elevated: Color
    let borderSubtle: Color
    let borderStrong: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let accent: Color
    let accentFg: Color
    let success: Color
    let warning: Color
    let danger: Color
    let radiusSm: CGFloat
    let radiusMd: CGFloat
    private let displayFamily: String
    private let monoFamily: String
    let fastAnimation: Animation?

    init(from dto: FerroThemeTokensDTO) {
        id = dto.id
        name = dto.name
        isDark = dto.isDark
        canvas = Color(ferroHex: dto.bgCanvas)
        surface = Color(ferroHex: dto.bgSurface)
        elevated = Color(ferroHex: dto.bgElevated)
        borderSubtle = Color(ferroHex: dto.borderSubtle)
        borderStrong = Color(ferroHex: dto.borderStrong)
        textPrimary = Color(ferroHex: dto.textPrimary)
        textSecondary = Color(ferroHex: dto.textSecondary)
        textMuted = Color(ferroHex: dto.textMuted)
        accent = Color(ferroHex: dto.accent)
        accentFg = Color(ferroHex: dto.accentFg)
        success = Color(ferroHex: dto.success)
        warning = Color(ferroHex: dto.warning)
        danger = Color(ferroHex: dto.danger)
        radiusSm = CGFloat(dto.radiusSm)
        displayFamily = dto.fontDisplay
        monoFamily = dto.fontMono
        fastAnimation = dto.durFastMs == 0 ? nil : .easeOut(duration: Double(dto.durFastMs) / 1_000)
        radiusMd = dto.id == "high-contrast" ? 4 : 8
    }

    func displayFont(_ size: CGFloat) -> Font {
        .custom(displayFamily, size: size)
    }

    func monoFont(_ size: CGFloat) -> Font {
        .custom(monoFamily, size: size)
    }
}

extension Color {
    init(ferroHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

private struct UiThemeKey: EnvironmentKey {
    static let defaultValue = UiThemeStyle(from: .resolve("ferro"))
}

extension EnvironmentValues {
    var uiTheme: UiThemeStyle {
        get { self[UiThemeKey.self] }
        set { self[UiThemeKey.self] = newValue }
    }
}

// MARK: - Lightweight Custom Themed Primitives (Zero Native OS Clash)

struct FerroToggleSwitch: View {
    @Environment(\.uiTheme) private var theme
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? theme.accent : theme.elevated)
                    .overlay(Capsule().strokeBorder(isOn ? theme.accent : theme.borderStrong, lineWidth: 1))
                    .frame(width: 32, height: 18)
                Circle()
                    .fill(isOn ? theme.accentFg : theme.textSecondary)
                    .frame(width: 12, height: 12)
                    .padding(.horizontal, 3)
            }
        }
        .buttonStyle(.plain)
    }
}

struct FerroStatusLabel: View {
    @Environment(\.uiTheme) private var theme
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
        }
    }
}

struct FerroCategoryTag: View {
    @Environment(\.uiTheme) private var theme
    let label: String

    var body: some View {
        Text(label)
            .font(theme.monoFont(10.5))
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
    }
}

struct FerroSlider: View {
    @Environment(\.uiTheme) private var theme
    @Binding var value: Double
    let range: ClosedRange<Double>

    init(value: Binding<Double>, in range: ClosedRange<Double>) {
        self._value = value
        self.range = range
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let span = max(0.0001, range.upperBound - range.lowerBound)
            let frac = min(1, max(0, (value - range.lowerBound) / span))
            let thumbX = width * frac

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.elevated)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    .frame(height: 4)

                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.accent)
                    .frame(width: max(0, thumbX), height: 4)

                Circle()
                    .fill(theme.textPrimary)
                    .overlay(Circle().strokeBorder(theme.accent, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .offset(x: min(width - 6, max(6, thumbX)) - 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let newFrac = min(1, max(0, gesture.location.x / width))
                        value = range.lowerBound + newFrac * span
                    }
            )
        }
        .frame(height: 16)
    }
}

struct FerroDropdown<Option: Hashable>: View {
    @Environment(\.uiTheme) private var theme
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> String
    var prefix: String? = nil
    var minWidth: CGFloat? = nil
    var height: CGFloat = 30
    var fullWidth: Bool = false
    @State private var isOpen: Bool = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(displayText)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                if fullWidth {
                    Spacer(minLength: 4)
                }
                Text("▾")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 10)
            .frame(
                minWidth: minWidth,
                maxWidth: fullWidth ? .infinity : nil,
                minHeight: height,
                maxHeight: height,
                alignment: .leading
            )
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSm)
                    .strokeBorder(isOpen ? theme.borderStrong : theme.borderSubtle, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(options, id: \.self) { option in
                    let selected = option == selection
                    Button {
                        selection = option
                        isOpen = false
                    } label: {
                        HStack(spacing: 8) {
                            Text(label(option))
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 10)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(minWidth: max(130, minWidth ?? 130), minHeight: 26, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(selected ? theme.elevated : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(theme.surface)
        }
    }

    private var displayText: String {
        if let prefix, !prefix.isEmpty {
            return "\(prefix): \(label(selection))"
        }
        return label(selection)
    }
}

struct FerroActionButton: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    var height: CGFloat = 26
    var isPrimary: Bool = false
    var fullWidth: Bool = false
    var horizontalPadding: CGFloat = 10
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? theme.accentFg : theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height, maxHeight: height)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(isPrimary ? theme.accent : theme.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusSm)
                        .strokeBorder(isPrimary ? theme.accent : theme.borderSubtle, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FerroDotGridCanvas: View {
    @Environment(\.uiTheme) private var theme
    var spacing: CGFloat = 20

    var body: some View {
        Canvas { context, size in
            let dotColor = theme.isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.07)
            let dotSize: CGFloat = 1.5
            var y: CGFloat = spacing * 0.5
            while y < size.height {
                var x: CGFloat = spacing * 0.5
                while x < size.width {
                    let rect = CGRect(x: x - dotSize * 0.5, y: y - dotSize * 0.5, width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                    x += spacing
                }
                y += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

struct FerroWaveformBar: View {
    let color: Color
    var seed: Int = 1

    var body: some View {
        Canvas { context, size in
            let barW: CGFloat = 2.0
            let gap: CGFloat = 3.0
            let step = barW + gap
            let count = max(1, Int(size.width / step))
            let midY = size.height * 0.5
            for i in 0..<count {
                let t = Double(i) * 0.31 + Double(seed) * 1.7
                let wave = abs(sin(t) * 0.62 + sin(t * 2.4 + 0.8) * 0.38)
                let envelope = 0.28 + 0.72 * abs(sin(Double(i) * 0.085 + Double(seed)))
                let h = max(3.0, CGFloat(wave * envelope) * (size.height - 4.0))
                let x = CGFloat(i) * step + 1
                let rect = CGRect(x: x, y: midY - h * 0.5, width: barW, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color.opacity(0.82)))
            }
        }
        .allowsHitTesting(false)
    }
}

func ferroCaptureIconImage() -> NSImage? {
    if let url = Bundle.module.url(forResource: "ferro-capture-icon-512", withExtension: "png") {
        return NSImage(contentsOf: url)
    }
    return nil
}
