// Components.swift · Pólvora v1.0
// The SwiftUI side of the components in DESIGN-SYSTEM.md, drawn only with BazucaTokens.
import SwiftUI

// MARK: - Buttons

/// `.bz-btn`: primary (one per view), secondary, ghost, danger (soft) and dangerSolid (to confirm).
/// Size follows `.controlSize`: small 24, regular 30, large 38.
public struct BZButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, ghost, danger, dangerSolid }

    let kind: Kind
    var fullWidth = false

    public init(_ kind: Kind = .secondary, fullWidth: Bool = false) {
        self.kind = kind
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        BZButton(kind: kind, fullWidth: fullWidth, configuration: configuration)
    }
}

private struct BZButton: View {
    let kind: BZButtonStyle.Kind
    let fullWidth: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.bz) private var bz
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let pressed = configuration.isPressed
        let metrics = self.metrics
        configuration.label
            .font(metrics.font.weight(kind == .primary || kind == .dangerSolid ? .semibold : .medium))
            .lineLimit(1)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, metrics.padding)
            .frame(height: metrics.height)
            .foregroundStyle(foreground)
            .background(background(pressed: pressed), in: RoundedRectangle(cornerRadius: metrics.radius, style: .continuous))
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: metrics.radius, style: .continuous)
                        .strokeBorder(bz.borderStrong, lineWidth: 1)
                }
            }
            .bzShadow(kind == .secondary || kind == .primary ? bz.shadow1 : .none)
            .scaleEffect(pressed && isEnabled ? 0.98 : 1)
            .contentShape(RoundedRectangle(cornerRadius: metrics.radius, style: .continuous))
            .onHover { hovering = $0 }
            .animation(.timingCurve(0.2, 0, 0, 1, duration: BZ.Motion.fast), value: pressed)
    }

    private var metrics: (height: CGFloat, padding: CGFloat, radius: CGFloat, font: Font) {
        switch controlSize {
        case .mini, .small: (BZ.Size.controlSm, BZ.Space.s2 + BZ.Space.s05, BZ.Radius.sm, BZ.Font.callout)
        case .large, .extraLarge: (BZ.Size.controlLg, BZ.Space.s4 + BZ.Space.s05, BZ.Radius.md + BZ.Space.s05, BZ.Font.title3)
        default: (BZ.Size.controlMd, BZ.Space.s3 + BZ.Space.s05, BZ.Radius.md, BZ.Font.body)
        }
    }

    private var foreground: Color {
        guard isEnabled else { return bz.textDisabled }
        switch kind {
        case .primary: return bz.onAccent
        case .secondary: return bz.text
        case .ghost: return hovering ? bz.text : bz.text2
        case .danger: return hovering ? bz.onDanger : bz.danger
        case .dangerSolid: return bz.onDanger
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .primary:
            guard isEnabled else { return bz.accentSoft }
            return pressed ? bz.accentPressed : hovering ? bz.accentHover : bz.accent
        case .secondary:
            guard isEnabled else { return bz.surface1 }
            return pressed || hovering ? bz.surface3 : bz.surface2
        case .ghost:
            guard isEnabled else { return .clear }
            return pressed ? bz.fillPressed : hovering ? bz.fillHover : .clear
        case .danger:
            return isEnabled && hovering ? bz.dangerSolid : bz.dangerSoft
        case .dangerSolid:
            return bz.dangerSolid
        }
    }
}

// MARK: - Fields

/// `.bz-input`: 30 px, radius 8, amber border and 3 px ring on focus, danger border when invalid.
private struct BZField: ViewModifier {
    let mono: Bool
    let invalid: Bool
    @Environment(\.bz) private var bz
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(mono ? BZ.Font.mono : BZ.Font.body)
            .foregroundStyle(isEnabled ? bz.text : bz.textDisabled)
            .focused($focused)
            .padding(.horizontal, BZ.Space.s2 + BZ.Space.s05)
            .frame(height: BZ.Size.controlMd)
            .background(isEnabled ? bz.field : .clear, in: shape)
            .overlay {
                shape.strokeBorder(invalid ? bz.danger : focused ? bz.accent : bz.borderStrong, lineWidth: 1)
            }
            .background {
                if focused {
                    shape.stroke(bz.focusRing, lineWidth: 3).padding(-1.5)
                }
            }
            .animation(BZ.Motion.standard, value: focused)
    }
}

public extension View {
    /// Styles a TextField or SecureField as a Pólvora field.
    func bzField(mono: Bool = false, invalid: Bool = false) -> some View {
        modifier(BZField(mono: mono, invalid: invalid))
    }
}

/// `.bz-search`: pill field with a magnifying glass and a clear button.
public struct BZSearchField: View {
    @Binding var text: String
    var prompt: String
    @Environment(\.bz) private var bz

    public init(text: Binding<String>, prompt: String = "Search") {
        _text = text
        self.prompt = prompt
    }

    public var body: some View {
        HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
            Image(systemName: "magnifyingglass")
                .font(BZ.Font.callout)
                .foregroundStyle(bz.text3)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(bz.text3))
                .textFieldStyle(.plain)
                .font(BZ.Font.callout)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(BZ.Font.callout)
                }
                .buttonStyle(.plain)
                .foregroundStyle(bz.text3)
                .help("Clear")
            }
        }
        .padding(.horizontal, BZ.Space.s2 + BZ.Space.s05)
        .frame(height: BZ.Size.controlSm)
        .background(bz.fillHover, in: Capsule())
    }
}

// MARK: - Grouped form

/// `.bz-form-group`: rows on a solid surface with hairlines between them.
public struct BZFormGroup<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.bz) private var bz

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: BZ.Radius.lg, style: .continuous)
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Rectangle().fill(bz.separator).frame(height: 1) }
                    row
                }
            }
        }
        .background(bz.surface1, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(bz.border, lineWidth: 1) }
    }
}

/// `.bz-form-row`: label on the left (120 px), control on the right, at least 38 px tall.
public struct BZFormRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.bz) private var bz

    public init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: BZ.Space.s3) {
            Text(label)
                .font(BZ.Font.body.weight(.medium))
                .foregroundStyle(bz.text2)
                .frame(width: BZ.Size.formLabelWidth, alignment: .leading)
            content
        }
        .padding(.horizontal, BZ.Space.s3 + BZ.Space.s05)
        .padding(.vertical, BZ.Space.s1)
        .frame(minHeight: BZ.Size.rowComfortable)
    }
}

public extension BZ.Size {
    /// bazuca.css › .bz-form-row: the label column.
    static let formLabelWidth: CGFloat = 120
}

// MARK: - Choices

/// `.bz-check`: 16 px box, amber when on with an `onAccent` tick.
public struct BZCheckboxStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        BZCheckbox(configuration: configuration)
    }
}

private struct BZCheckbox: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.bz) private var bz
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: BZ.Space.s2) {
                let shape = RoundedRectangle(cornerRadius: BZ.Radius.xs, style: .continuous)
                ZStack {
                    shape.fill(configuration.isOn ? bz.accent : bz.field)
                    shape.strokeBorder(configuration.isOn ? bz.accent : bz.borderStrong, lineWidth: 1.5)
                    if configuration.isOn {
                        Image(systemName: "checkmark")
                            .font(BZ.Font.caption.weight(.heavy))
                            .foregroundStyle(bz.onAccent)
                    }
                }
                .frame(width: BZ.Size.iconMd, height: BZ.Size.iconMd)
                .opacity(isEnabled ? 1 : 0.45)
                configuration.label
                    .font(BZ.Font.body)
                    .foregroundStyle(isEnabled ? bz.text : bz.textDisabled)
            }
            .frame(minHeight: BZ.Size.hitMin)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Status

/// `.bz-badge`: a word, optionally with a dot, on a soft tint. `mono` for protocols.
public struct BZBadge: View {
    public enum Kind { case neutral, accent, success, warning, danger, info, mono }

    let text: String
    let kind: Kind
    var dot = false
    @Environment(\.bz) private var bz

    public init(_ text: String, _ kind: Kind = .neutral, dot: Bool = false) {
        self.text = text
        self.kind = kind
        self.dot = dot
    }

    public var body: some View {
        let (fill, ink) = colors
        HStack(spacing: BZ.Space.s1) {
            if dot { Circle().fill(ink).frame(width: BZ.Space.s2, height: BZ.Space.s2) }
            Text(text)
                .font(kind == .mono ? BZ.Font.caption.monospaced().weight(.semibold) : BZ.Font.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, BZ.Space.s2)
        .frame(height: BZ.Space.s5)
        .background(fill, in: RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous))
        .overlay {
            if kind == .mono {
                RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous).strokeBorder(bz.borderStrong, lineWidth: 1)
            }
        }
        .fixedSize()
    }

    private var colors: (Color, Color) {
        switch kind {
        case .neutral: (bz.fillPressed, bz.text2)
        case .accent: (bz.accentSoft, bz.accentText)
        case .success: (bz.successSoft, bz.success)
        case .warning: (bz.warningSoft, bz.warning)
        case .danger: (bz.dangerSoft, bz.danger)
        case .info: (bz.infoSoft, bz.info)
        case .mono: (.clear, bz.text2)
        }
    }
}

/// `.bz-progress`: 6 px track, amber while running (pass `bz.success` when done).
public struct BZProgressBar: View {
    let value: Double
    var tint: Color?
    @Environment(\.bz) private var bz

    public init(value: Double, tint: Color? = nil) {
        self.value = value
        self.tint = tint
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(bz.fillTrack)
                Capsule().fill(tint ?? bz.accent)
                    .frame(width: max(BZ.Space.s1 + BZ.Space.s05, geo.size.width * min(max(value, 0), 1)))
                    .animation(.linear(duration: BZ.Motion.base), value: value)
            }
        }
        .frame(height: BZ.Space.s1 + BZ.Space.s05)
    }
}

// MARK: - Lists

/// `.bz-list-row`: 48 px, 28 px avatar, name as headline, detail in mono 11.
public struct BZListRow<Leading: View, Trailing: View>: View {
    let title: String
    let detail: String
    let isSelected: Bool
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.bz) private var bz
    @State private var hovering = false

    public init(title: String, detail: String, isSelected: Bool,
                @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.isSelected = isSelected
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: BZ.Space.s3) {
            leading
            VStack(alignment: .leading, spacing: BZ.Space.s05) {
                Text(title).font(BZ.Font.headline).foregroundStyle(bz.text).lineLimit(1)
                Text(detail)
                    .font(BZ.Font.caption.monospaced().weight(.regular))
                    .foregroundStyle(bz.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: BZ.Space.s2)
            trailing
        }
        .padding(.horizontal, BZ.Space.s3)
        .padding(.vertical, BZ.Space.s2)
        .frame(minHeight: BZ.Size.rowTwoLine)
        .background(isSelected ? bz.selection : hovering ? bz.fillHover : .clear,
                    in: RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: - Overlays

/// `.bz-toast`: glass card with a tinted icon tile and one line of text.
public struct BZToast: View {
    let symbol: String
    let text: String
    let tint: Color
    let soft: Color
    @Environment(\.bz) private var bz

    /// `tint` and `soft` are a pair of tokens, e.g. `bz.success` and `bz.successSoft`.
    public init(symbol: String, text: String, tint: Color, soft: Color) {
        self.symbol = symbol
        self.text = text
        self.tint = tint
        self.soft = soft
    }

    public var body: some View {
        HStack(spacing: BZ.Space.s3) {
            BZIconTile(symbol: symbol, tint: tint, soft: soft)
            Text(text)
                .font(BZ.Font.headline)
                .foregroundStyle(bz.text)
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BZ.Space.s3 + BZ.Space.s05)
        .padding(.vertical, BZ.Space.s3)
        .frame(width: BZ.Size.toastWidth)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BZ.Radius.xl, style: .continuous))
    }
}

/// `.bz-toast-icon`: 28 px tile, soft tint behind a tinted symbol.
public struct BZIconTile: View {
    let symbol: String
    let tint: Color
    let soft: Color

    public init(symbol: String, tint: Color, soft: Color) {
        self.symbol = symbol
        self.tint = tint
        self.soft = soft
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: BZ.Size.iconMd, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: BZ.Size.avatar, height: BZ.Size.avatar)
            .background(soft, in: RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous))
    }
}

public extension BZ.Size {
    /// bazuca.css › .bz-toast.
    static let toastWidth: CGFloat = 340
    /// bazuca.css › .bz-avatar and .bz-toast-icon.
    static let avatar: CGFloat = 28
    static let avatarLarge: CGFloat = 48
}

/// `.bz-empty`: a large symbol, a display title, one sentence and the actions.
public struct BZEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let actions: Actions
    @Environment(\.bz) private var bz

    public init(symbol: String, title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: BZ.Space.s3) {
            Image(systemName: symbol)
                .font(.system(size: BZ.Space.s10, weight: .regular))
                .foregroundStyle(bz.text3)
                .padding(.bottom, BZ.Space.s1)
            Text(title)
                .font(BZ.Font.display)
                .foregroundStyle(bz.text)
            Text(message)
                .font(BZ.Font.body)
                .foregroundStyle(bz.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: BZ.Space.s2) { actions }
                .padding(.top, BZ.Space.s2)
        }
        .padding(BZ.Space.s8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// `.bz-t-section`: the only uppercase text style.
public struct BZSectionTitle: View {
    let text: String
    @Environment(\.bz) private var bz

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(BZ.Font.section)
            .tracking(BZ.sectionTracking)
            .textCase(.uppercase)
            .foregroundStyle(bz.text3)
    }
}

// MARK: - Segmented

/// `.bz-segmented`: switches a view or filter; the selected segment is a raised surface, never amber.
public struct BZSegmented<Value: Hashable>: View {
    public struct Segment {
        let value: Value
        let title: String?
        let symbol: String?
        let help: String

        public init(_ value: Value, title: String? = nil, symbol: String? = nil, help: String? = nil) {
            self.value = value
            self.title = title
            self.symbol = symbol
            self.help = help ?? title ?? ""
        }
    }

    @Binding var selection: Value
    let segments: [Segment]
    @Environment(\.bz) private var bz

    public init(selection: Binding<Value>, segments: [Segment]) {
        _selection = selection
        self.segments = segments
    }

    public var body: some View {
        HStack(spacing: BZ.Space.s05) {
            ForEach(segments.indices, id: \.self) { index in
                let segment = segments[index]
                let isOn = segment.value == selection
                Button { selection = segment.value } label: {
                    HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
                        if let symbol = segment.symbol { Image(systemName: symbol).font(.system(size: BZ.Size.iconSm)) }
                        if let title = segment.title { Text(title).font(BZ.Font.callout.weight(.medium)) }
                    }
                    .foregroundStyle(isOn ? bz.text : bz.text2)
                    .padding(.horizontal, segment.title == nil ? BZ.Space.s2 : BZ.Space.s3)
                    .frame(minWidth: BZ.Space.s8, minHeight: BZ.Size.controlSm + BZ.Space.s05)
                    .background {
                        if isOn {
                            RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous)
                                .fill(bz == .light ? bz.surface1 : bz.surface3)
                                .bzShadow(bz.shadow1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(segment.help)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(BZ.Space.s05)
        .background(bz.fillPressed, in: RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous))
        .animation(.timingCurve(0.2, 0, 0, 1, duration: BZ.Motion.base), value: selection)
        .fixedSize()
    }
}
