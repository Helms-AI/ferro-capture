import AppKit
import CoreText
import FerroUIThemeKit
import SwiftUI

// MARK: - Bundled OFL Font Registration

enum ThemeFonts {
    private static let registration: Void = {
        for name in ["Syne-Bold", "IBMPlexMono-Regular"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    /// Registers the fonts once, however often it is called.
    static func registerBundledFonts() { registration }
}

/// Themes name their fonts as a web font list, such as `"Syne", -apple-system, sans-serif`.
enum FontList {
    private static let systemNames: Set<String> = [
        "-apple-system", "blinkmacsystemfont", "system-ui", "sans-serif", "ui-sans-serif", "ui-monospace", "monospace",
    ]

    /// The first font in the list that this Mac has. Nil means the system font.
    static func family(in list: String, isInstalled: (String) -> Bool = hasFont) -> String? {
        for entry in list.split(separator: ",") {
            let name = entry.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'")))
            if systemNames.contains(name.lowercased()) { return nil }
            if !name.isEmpty, isInstalled(name) { return name }
        }
        return nil
    }

    private static func hasFont(_ name: String) -> Bool {
        ThemeFonts.registerBundledFonts()
        return NSFont(name: name, size: 12) != nil
            || !(NSFontManager.shared.availableMembers(ofFontFamily: name) ?? []).isEmpty
    }
}

// MARK: - Resolved theme and SwiftUI environment

struct UiThemeStyle: Sendable, Equatable {
    let id: String
    let name: String
    let isDark: Bool
    let canvas: Color
    let rail: Color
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
    let buttonRadius: CGFloat
    let inputRadius: CGFloat
    let badgeRadius: CGFloat
    let spaceSm: CGFloat
    let spaceMd: CGFloat
    private let displayFamily: String?
    private let monoFamily: String?
    let fastAnimation: Animation?
    let mediumAnimation: Animation?
    let slowAnimation: Animation?

    // The shared contract supplies one general corner radius plus control-specific radii.
    var radiusMd: CGFloat { radiusSm }

    init(from snapshot: FerroThemeSnapshot?) {
        // Native semantic colors keep unconfigured SwiftUI environments usable.
        let tokens = snapshot?.tokens
        func color(_ key: KeyPath<FerroResolvedTokens, String>, _ fallback: Color) -> Color {
            tokens.map { Color(ferroHex: $0[keyPath: key]) } ?? fallback
        }
        id = snapshot?.id ?? "ferro"
        name = snapshot?.name ?? "System"
        isDark = snapshot.map { $0.mode != .light } ?? false
        canvas = color(\.bgCanvas, Color(nsColor: .windowBackgroundColor))
        rail = color(\.bgRail, Color(nsColor: .underPageBackgroundColor))
        surface = color(\.bgSurface, Color(nsColor: .controlBackgroundColor))
        elevated = color(\.bgElevated, Color(nsColor: .textBackgroundColor))
        borderSubtle = color(\.borderSubtle, Color(nsColor: .separatorColor))
        borderStrong = color(\.borderStrong, Color(nsColor: .gridColor))
        textPrimary = color(\.textPrimary, .primary)
        textSecondary = color(\.textSecondary, .secondary)
        textMuted = color(\.textMuted, .secondary)
        accent = color(\.accent, .accentColor)
        accentFg = color(\.accentFg, Color(nsColor: .selectedMenuItemTextColor))
        success = color(\.success, .green)
        warning = color(\.warning, .orange)
        danger = color(\.danger, .red)
        radiusSm = CGFloat(tokens?.radiusSm ?? 4)
        buttonRadius = CGFloat(tokens?.atomButtonRadiusPx ?? 4)
        inputRadius = CGFloat(tokens?.atomInputRadiusPx ?? 4)
        badgeRadius = CGFloat(tokens?.atomBadgeRadiusPx ?? 4)
        spaceSm = CGFloat(tokens?.spaceSm ?? 8)
        spaceMd = CGFloat(tokens?.spaceMd ?? 12)
        displayFamily = tokens.flatMap { FontList.family(in: $0.fontDisplay) }
        monoFamily = tokens.flatMap { FontList.family(in: $0.fontMono) }
        func duration(_ milliseconds: Int?) -> Double? {
            guard let milliseconds, milliseconds > 0, snapshot?.reducedMotion == false else { return nil }
            return Double(milliseconds) / 1_000
        }
        fastAnimation = duration(tokens?.durFastMs).map { .easeOut(duration: $0) }
        mediumAnimation = duration(tokens?.durMedMs).map { .easeInOut(duration: $0) }
        slowAnimation = duration(tokens?.durSlowMs).map { .easeOut(duration: $0) }
    }

    func displayFont(_ size: CGFloat) -> Font {
        displayFamily.map { .custom($0, size: size) } ?? .system(size: size, weight: .bold)
    }

    func monoFont(_ size: CGFloat) -> Font {
        monoFamily.map { .custom($0, size: size) } ?? .system(size: size, design: .monospaced)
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
    static let defaultValue = UiThemeStyle(from: nil)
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
            .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.elevated))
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
            .background(RoundedRectangle(cornerRadius: theme.inputRadius).fill(theme.canvas))
            .overlay(
                RoundedRectangle(cornerRadius: theme.inputRadius)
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
                        .background(RoundedRectangle(cornerRadius: theme.inputRadius).fill(selected ? theme.elevated : .clear))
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
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(isPrimary ? theme.accent : theme.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.buttonRadius)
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
