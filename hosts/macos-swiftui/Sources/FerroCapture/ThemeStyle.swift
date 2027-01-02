import FerroUIThemeKit
import QuartzCore
import SwiftUI

// The optional style file of a theme, as this app uses it. Everything that a style can change is
// decided here. A view asks the theme, and passes the look it has without a style file.

// MARK: - What the style file chose

/// The values that the style file sets. Nil means that the app keeps its own look.
struct ThemeStyleChoices: Sendable, Equatable {
    struct Change: Sendable, Equatable {
        let text: Color
        let fill: Color
    }

    var overlayFill: Color?
    var overlayBorder: Color?
    /// A link color that the engine checked on the overlay. Set with `overlayFill`.
    var overlayLink: Color?
    var shadowColor: Color?
    var shadowOpacity: Double?
    var hoverFill: Color?
    var pressedFill: Color?
    var selectedFill: Color?
    var selectedText: Color?
    var link: Color?
    var added: Change?
    var removed: Change?
    var radiusMd: CGFloat?
    var radiusLg: CGFloat?
    var borderWidth: CGFloat?
    var focusWidth: CGFloat?
    /// Points to add to the app's own text sizes.
    var bodyGrowth: CGFloat?
    var captionGrowth: CGFloat?
    var codeGrowth: CGFloat?
    var headingScale: CGFloat?
    var headingWeight: Font.Weight?
    var labelWeight: Font.Weight?
    /// Added space between lines, as a part of the text size.
    var bodyLeading: CGFloat?
    var headingLeading: CGFloat?
    var headingTracking: CGFloat?
    var iconWeight: Font.Weight?
    var disabledOpacity: Double?
    var pressScale: CGFloat?
    var curve: MotionCurve?

    init() {}

    init(_ style: FerroThemeStyle?) {
        guard let style, style.status == .applied else { return }
        func value<Value, Result>(
            _ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, Value>, _ transform: (Value) -> Result?
        ) -> Result? {
            style.sets(key) ? transform(style.tokens[keyPath: path]) : nil
        }
        func color(_ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, String>) -> Color? {
            value(key, path) { Color(ferroHex: $0) }
        }
        func points(_ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, Int>, upTo limit: CGFloat) -> CGFloat? {
            value(key, path) { min(CGFloat($0), limit) }
        }
        func growth(_ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, Int>, from usual: CGFloat) -> CGFloat? {
            value(key, path) { min(CGFloat($0) - usual, Limit.textGrowth) }
        }
        func share(_ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, Int>) -> Double? {
            value(key, path) { Double($0) / 100 }
        }
        // Fonts already leave about a fifth of the text size between lines.
        func leading(_ key: FerroThemeStyleTokens.Key, _ path: KeyPath<FerroThemeStyleTokens, Int>) -> CGFloat? {
            value(key, path) { min(max(0, CGFloat($0) / 100 - 1.2), Limit.leading) }
        }
        func change(
            _ key: FerroThemeStyleTokens.Key, _ text: KeyPath<FerroThemeStyleTokens, String>, _ fill: KeyPath<FerroThemeStyleTokens, String>
        ) -> Change? {
            value(key, text) { Change(text: Color(ferroHex: $0), fill: Color(ferroHex: style.tokens[keyPath: fill])) }
        }
        overlayFill = color(.overlayBg, \.overlayBg)
        overlayBorder = color(.overlayBorder, \.overlayBorder)
        overlayLink = overlayFill == nil ? nil : Color(ferroHex: style.tokens.link)
        shadowColor = color(.shadowColor, \.shadowColor)
        shadowOpacity = share(.shadowStrength, \.shadowStrength)
        hoverFill = color(.hoverBg, \.hoverBg)
        pressedFill = color(.pressedBg, \.pressedBg)
        selectedFill = color(.selectedBg, \.selectedBg)
        selectedText = color(.selectedFg, \.selectedFg)
        link = color(.link, \.link)
        added = change(.diffAdded, \.diffAdded, \.diffAddedBg)
        removed = change(.diffRemoved, \.diffRemoved, \.diffRemovedBg)
        radiusMd = points(.radiusMd, \.radiusMd, upTo: Limit.radiusMd)
        radiusLg = points(.radiusLg, \.radiusLg, upTo: Limit.radiusLg)
        borderWidth = points(.borderWidthPx, \.borderWidthPx, upTo: Limit.border)
        focusWidth = points(.focusRingWidthPx, \.focusRingWidthPx, upTo: Limit.border)
        bodyGrowth = growth(.bodySizePx, \.bodySizePx, from: 13)
        captionGrowth = growth(.captionSizePx, \.captionSizePx, from: 11)
        codeGrowth = growth(.codeSizePx, \.codeSizePx, from: 12)
        headingScale = value(.headingSizePx, \.headingSizePx) { min(CGFloat($0) / 20, Limit.headingScale) }
        headingWeight = value(.headingWeight, \.headingWeight) { Font.Weight(css: $0) }
        labelWeight = value(.labelWeight, \.labelWeight) { Font.Weight(css: $0) }
        bodyLeading = leading(.bodyLineHeightPercent, \.bodyLineHeightPercent)
        headingLeading = leading(.headingLineHeightPercent, \.headingLineHeightPercent)
        headingTracking = value(.headingTracking, \.headingTracking) { tracking in
            switch tracking {
            case .tight: -0.02
            case .normal: 0
            case .wide: 0.04
            }
        }
        iconWeight = value(.iconStrokePercent, \.iconStrokePercent) { Font.Weight(iconStroke: $0) }
        disabledOpacity = share(.disabledOpacityPercent, \.disabledOpacityPercent)
        pressScale = share(.pressScalePercent, \.pressScalePercent).map { CGFloat($0) }
        curve = value(.motionEasing, \.motionEasing) { MotionCurve(css: $0) }
    }

    /// The most that the smallest window can hold. The theme format allows more.
    private enum Limit {
        static let textGrowth: CGFloat = 2
        static let headingScale: CGFloat = 1.35
        static let leading: CGFloat = 0.3
        static let radiusMd: CGFloat = 24
        static let radiusLg: CGFloat = 36
        static let border: CGFloat = 3
    }
}

/// The curve of a movement, as four numbers of a cubic Bézier.
struct MotionCurve: Sendable, Equatable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    init(x1: Double, y1: Double, x2: Double, y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    /// Reads a CSS timing function. Nil if this app cannot draw it.
    init?(css: String) {
        switch css {
        case "linear": self.init(x1: 0, y1: 0, x2: 1, y2: 1)
        case "ease": self.init(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
        case "ease-in": self.init(x1: 0.42, y1: 0, x2: 1, y2: 1)
        case "ease-out": self.init(x1: 0, y1: 0, x2: 0.58, y2: 1)
        case "ease-in-out": self.init(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        default:
            let name = "cubic-bezier("
            guard css.hasPrefix(name), css.hasSuffix(")") else { return nil }
            let numbers = css.dropFirst(name.count).dropLast().split(separator: ",", omittingEmptySubsequences: false)
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.filter(\.isFinite)
            guard numbers.count == 4, (0...1).contains(numbers[0]), (0...1).contains(numbers[2]) else { return nil }
            self.init(x1: numbers[0], y1: numbers[1], x2: numbers[2], y2: numbers[3])
        }
    }

    func animation(seconds: Double) -> Animation { .timingCurve(x1, y1, x2, y2, duration: seconds) }

    var timingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
    }
}

private extension Font.Weight {
    init(css weight: Int) {
        self = switch weight {
        case ..<150: .ultraLight
        case ..<250: .thin
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
    }

    /// System symbols have weights, not stroke widths.
    init(iconStroke percent: Int) {
        self = switch percent {
        case ..<125: .light
        case ..<145: .regular
        case ..<165: .medium
        case ..<190: .semibold
        case ..<220: .bold
        default: .heavy
        }
    }
}

// MARK: - What views ask for

extension UiThemeStyle {
    // The theme engine's own scale: larger corners are multiples of the small one.
    var radiusMd: CGFloat { choices.radiusMd ?? radiusSm * 2 }
    var radiusLg: CGFloat { choices.radiusLg ?? radiusSm * 3 }
    /// The outline of controls, cards and panels. Dividers are always one point.
    var borderWidth: CGFloat { choices.borderWidth ?? 1 }
    var focusWidth: CGFloat { choices.focusWidth ?? 1.5 }

    /// What goes behind a macOS checkbox on a selected cell. macOS draws the checkbox for the
    /// theme's surface, so it can vanish on a fill the theme chose.
    var checkboxPlate: Color { choices.selectedFill == nil ? .clear : surface }

    func overlayFill(_ usual: Color) -> Color { choices.overlayFill ?? usual }
    var overlayBorder: Color { choices.overlayBorder ?? borderStrong }

    func shadow(_ opacity: Double) -> Color {
        (choices.shadowColor ?? .black).opacity(choices.shadowOpacity ?? opacity)
    }

    func selectedFill(_ usual: Color) -> Color { choices.selectedFill ?? usual }
    func selectedText(_ usual: Color) -> Color { choices.selectedText ?? usual }
    func link(or usual: Color) -> Color { choices.link ?? usual }

    /// The theme's size for text that is `size` points without a style file.
    func textSize(_ size: CGFloat) -> CGFloat {
        let body = choices.bodyGrowth ?? 0
        if size > 14 { return size }
        if size >= 12 { return size + body }
        return min(size + (choices.captionGrowth ?? 0), 12 + body)
    }

    func codeSize(_ size: CGFloat) -> CGFloat { size > 14 ? size : size + (choices.codeGrowth ?? 0) }
    func headingSize(_ size: CGFloat) -> CGFloat { size * (choices.headingScale ?? 1) }

    func headingFont(_ size: CGFloat) -> Font {
        let font = displayFont(headingSize(size))
        return choices.headingWeight.map { font.weight($0) } ?? font
    }

    func headingTracking(_ size: CGFloat) -> CGFloat? { choices.headingTracking.map { $0 * headingSize(size) } }
    func headingLineSpacing(_ size: CGFloat) -> CGFloat? { choices.headingLeading.map { $0 * headingSize(size) } }
    var bodyLineSpacing: CGFloat? { choices.bodyLeading.map { $0 * textSize(13) } }

    /// The words on buttons, tabs and other controls.
    func labelFont(_ size: CGFloat, weight: Font.Weight) -> Font { sansFont(size, weight: choices.labelWeight ?? weight) }

    /// System symbols, and signs that stand for one.
    func iconFont(_ size: CGFloat, weight: Font.Weight? = nil) -> Font {
        guard let weight = choices.iconWeight ?? weight else { return .system(size: size) }
        return .system(size: size, weight: weight)
    }

    func disabledOpacity(_ usual: Double) -> Double { choices.disabledOpacity ?? usual }
    var pressScale: CGFloat { reducedMotion ? 1 : choices.pressScale ?? 1 }

    var restylesButtons: Bool {
        choices.hoverFill != nil || choices.pressedFill != nil || choices.disabledOpacity != nil || choices.pressScale != nil
    }

    /// How far one line of text may shrink to fit. Larger or bolder words may need it, the app's own do not.
    var textFit: CGFloat { choices == ThemeStyleChoices() ? 1 : 0.75 }

    /// How many lines a one-line note may take. Larger text from a style wraps.
    var noteLines: Int { choices == ThemeStyleChoices() ? 1 : 2 }

    /// For bars and panels of a fixed size. Larger or bolder words do not fit there.
    var keepingTextSizes: UiThemeStyle {
        var copy = self
        copy.choices.bodyGrowth = nil
        copy.choices.captionGrowth = nil
        copy.choices.codeGrowth = nil
        copy.choices.headingScale = nil
        copy.choices.labelWeight = nil
        copy.choices.bodyLeading = nil
        copy.choices.headingLeading = nil
        return copy
    }

    /// For the floating panels. On an overlay color of its own, a theme only promises that links
    /// and the two stronger text colors can be read.
    var onPanel: UiThemeStyle {
        var copy = keepingTextSizes
        if let link = choices.overlayLink {
            copy.accentText = link
            copy.textMuted = textSecondary
        }
        return copy
    }
}

/// The outline of a text field. Prompt and search boxes stay gray: the text cursor shows the focus.
struct FieldOutline: Equatable {
    enum Kind { case form, prompt }

    let color: Color
    let width: CGFloat

    init(color: Color, width: CGFloat) {
        self.color = color
        self.width = width
    }

    init(kind: Kind, isFocused: Bool, theme: UiThemeStyle) {
        switch (kind, isFocused) {
        case (.prompt, true): self.init(color: theme.textMuted, width: 1)
        case (.prompt, false): self.init(color: theme.borderSubtle, width: 1)
        case (.form, true): self.init(color: theme.focusRing, width: theme.focusWidth)
        case (.form, false): self.init(color: theme.borderSubtle, width: theme.borderWidth)
        }
    }
}

// MARK: - Modifiers

extension View {
    /// Sets the theme and its body text. Use once at the root of each window, panel and sheet.
    func captureTheme(_ theme: UiThemeStyle) -> some View {
        environment(\.uiTheme, theme)
            .font(theme.inheritedFont)
            .transformEnvironment(\.lineSpacing) { spacing in
                if let chosen = theme.bodyLineSpacing { spacing = chosen }
            }
    }

    /// The fill, border and focus ring of a text field.
    func ferroField(_ kind: FieldOutline.Kind = .form) -> some View { modifier(FerroFieldChrome(kind: kind)) }

    /// A title in the theme's heading font.
    func ferroHeading(_ size: CGFloat) -> some View { modifier(FerroHeading(size: size)) }

    /// A button that draws its own label. Use `FerroControlFill` behind the label.
    func ferroButton() -> some View { modifier(FerroButtonChrome()) }

    /// Turns a button off. `opacity` is how it fades when the theme does not say.
    func ferroDisabled(_ isOff: Bool, opacity: Double = 0.5) -> some View {
        modifier(FerroDisabled(isOff: isOff, opacity: opacity))
    }

    /// One line that shrinks before it is cut off, if the theme changed the text.
    func ferroOneLine() -> some View { modifier(FerroOneLine()) }

    func ferroShadow(_ opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        modifier(FerroShadow(opacity: opacity, radius: radius, y: y))
    }

    /// The fill, outline and shadow of a floating panel.
    func ferroPanel(_ fill: Double = 1, radius: CGFloat, shadow: (opacity: Double, radius: CGFloat, y: CGFloat)? = nil) -> some View {
        modifier(FerroPanel(fill: fill, radius: radius, shadow: shadow))
    }
}

/// The background of a control inside a `ferroButton`. It shows the theme's hover and pressed colors.
struct FerroControlFill: View {
    @Environment(\.uiTheme) private var theme
    @Environment(\.controlHighlight) private var highlight
    let usual: Color
    let radius: CGFloat
    let keepsColor: Bool

    /// - Parameter keepsColor: for selected and primary controls, whose text needs this fill.
    init(_ usual: Color, radius: CGFloat, keepsColor: Bool = false) {
        self.usual = usual
        self.radius = radius
        self.keepsColor = keepsColor
    }

    var body: some View {
        RoundedRectangle(cornerRadius: radius).fill(keepsColor ? usual : highlight ?? usual)
    }
}

private struct FerroFieldChrome: ViewModifier {
    @Environment(\.uiTheme) private var theme
    @FocusState private var isFocused: Bool
    let kind: FieldOutline.Kind

    func body(content: Content) -> some View {
        let outline = FieldOutline(kind: kind, isFocused: isFocused, theme: theme)
        content
            .focused($isFocused)
            .background(RoundedRectangle(cornerRadius: theme.inputRadius).fill(theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).strokeBorder(outline.color, lineWidth: outline.width))
    }
}

private struct FerroHeading: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let size: CGFloat

    func body(content: Content) -> some View {
        content
            .font(theme.headingFont(size))
            .transformEnvironment(\.lineSpacing) { spacing in
                if let chosen = theme.headingLineSpacing(size) { spacing = chosen }
            }
            .ferroTracking(theme.headingTracking(size))
    }
}

private extension View {
    @ViewBuilder func ferroTracking(_ points: CGFloat?) -> some View {
        if let points { tracking(points) } else { self }
    }
}

private struct FerroDisabled: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let isOff: Bool
    let opacity: Double

    func body(content: Content) -> some View {
        // With a chosen opacity, the button style fades the button.
        content.disabled(isOff).opacity(isOff && theme.choices.disabledOpacity == nil ? opacity : 1)
    }
}

private struct FerroOneLine: ViewModifier {
    @Environment(\.uiTheme) private var theme

    func body(content: Content) -> some View {
        content.lineLimit(1).minimumScaleFactor(theme.textFit)
    }
}

private struct FerroShadow: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    func body(content: Content) -> some View {
        content.shadow(color: theme.shadow(opacity), radius: radius, y: y)
    }
}

private struct FerroPanel: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let fill: Double
    let radius: CGFloat
    let shadow: (opacity: Double, radius: CGFloat, y: CGFloat)?

    func body(content: Content) -> some View {
        let panel = content
            .background(RoundedRectangle(cornerRadius: radius).fill(theme.overlayFill(theme.surface.opacity(fill))))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(theme.overlayBorder, lineWidth: theme.borderWidth))
        if let shadow {
            panel.ferroShadow(shadow.opacity, radius: shadow.radius, y: shadow.y)
        } else {
            panel
        }
    }
}

private struct FerroButtonChrome: ViewModifier {
    @Environment(\.uiTheme) private var theme

    func body(content: Content) -> some View {
        if theme.restylesButtons {
            content.buttonStyle(FerroStyledButton(theme: theme))
        } else {
            content.buttonStyle(.plain)
        }
    }
}

private struct FerroStyledButton: ButtonStyle {
    let theme: UiThemeStyle

    func makeBody(configuration: Configuration) -> some View {
        FerroStyledButtonBody(configuration: configuration, theme: theme)
    }
}

private struct FerroStyledButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    let configuration: ButtonStyleConfiguration
    let theme: UiThemeStyle

    var body: some View {
        configuration.label
            .environment(\.controlHighlight, highlight)
            .opacity(isEnabled ? 1 : theme.disabledOpacity(0.5))
            .scaleEffect(configuration.isPressed ? theme.pressScale : 1)
            .animation(theme.fastAnimation, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }

    private var highlight: Color? {
        guard isEnabled else { return nil }
        if configuration.isPressed, let pressed = theme.choices.pressedFill { return pressed }
        return isHovered || configuration.isPressed ? theme.choices.hoverFill : nil
    }
}

private struct ControlHighlightKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

private extension EnvironmentValues {
    /// The hover or pressed color of the button around this view.
    var controlHighlight: Color? {
        get { self[ControlHighlightKey.self] }
        set { self[ControlHighlightKey.self] = newValue }
    }
}
