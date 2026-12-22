import AppKit
import AwakeAndOnlineCore
import SwiftUI

// Small Quiet Signal components. Native controls first; custom drawing only
// for the brand mark. Every state is carried by a symbol shape and text, never
// by colour alone.

/// Connectivity state as a symbol, distinct in shape for each state.
struct ConnectivitySymbol: View {
    let status: ConnectivityStatus

    var body: some View {
        Image(systemName: name)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var name: String {
        switch status {
        case .off: "minus.circle"
        case .waiting: "clock"
        case .checking: "arrow.triangle.2.circlepath"
        case .reachable: "checkmark.circle"
        case .unreachable: "exclamationmark.circle"
        }
    }

    private var color: Color {
        switch status {
        case .reachable: Brand.accent
        case .unreachable: Brand.warning
        default: Brand.text2
        }
    }
}

/// Session state dot: filled while running, hollow when stopped, bars when paused.
struct SessionStateSymbol: View {
    let state: SessionState

    var body: some View {
        Group {
            switch state {
            case .running: Image(systemName: "circle.fill").foregroundStyle(Brand.accent)
            case .suspended: Image(systemName: "pause.circle.fill").foregroundStyle(Brand.warning)
            case .stopped: Image(systemName: "circle").foregroundStyle(Brand.text2)
            }
        }
        .font(.system(size: 9, weight: .bold))
        .imageScale(.medium)
        .accessibilityHidden(true)
    }
}

/// One module: symbol, title, one-line state and a trailing native switch.
struct ModuleToggleRow: View {
    let title: String
    let symbol: String
    let detail: String
    var warning = false
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: Brand.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isOn ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(Brand.text2))
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                HStack(spacing: 3) {
                    if warning {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Brand.warning)
                            .accessibilityHidden(true)
                    }
                    Text(detail).lineLimit(1).truncationMode(.middle)
                }
                .font(.system(size: 11))
                .foregroundStyle(Brand.text2)
            }
            Spacer(minLength: Brand.Space.s)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Brand.switchOn)
                .accessibilityValue(isOn ? "On, \(detail)" : "Off")
        }
        .frame(minHeight: 34)
    }
}

/// A rounded group with an optional title, for the menu and the report.
struct Card<Content: View>: View {
    var title: String?
    var symbol: String?
    var padding: CGFloat
    @ViewBuilder var content: Content

    init(_ title: String? = nil, symbol: String? = nil, padding: CGFloat = Brand.Space.l, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Space.m) {
            if let title {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).foregroundStyle(Brand.text2).accessibilityHidden(true) }
                    Text(title).accessibilityAddTraits(.isHeader)
                }
                .font(.system(size: 13, weight: .semibold))
            }
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).fill(Brand.surface))
    }
}

/// Read-only figures in the same cards as the report. Settings keep the standard grouped form.
struct CardFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Brand.Space.l) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: Brand.Space.s) {
                        ForEach(subviews: section.header) { header in
                            header.font(.system(size: 13, weight: .semibold)).padding(.horizontal, Brand.Space.xs)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Card(padding: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(subviews: section.content) { row in
                                    if row.id != section.content.first?.id { Divider().padding(.horizontal, Brand.Space.l) }
                                    row.frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, Brand.Space.l).padding(.vertical, Brand.Space.s)
                                }
                            }
                            .padding(.vertical, Brand.Space.xs)
                        }
                        ForEach(subviews: section.footer) { $0.padding(.horizontal, Brand.Space.xs) }
                    }
                }
            }
            .padding(Brand.Space.l)
        }
        .font(.system(size: 13))
        .labeledContentStyle(FigureStyle())
        .toggleStyle(TrailingSwitchStyle())
        .background(Brand.background)
    }

    private struct FigureStyle: LabeledContentStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: Brand.Space.l) {
                configuration.label
                Spacer(minLength: 0)
                configuration.content.foregroundStyle(Brand.text2).multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private struct TrailingSwitchStyle: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack {
                configuration.label.accessibilityHidden(true)
                Spacer(minLength: Brand.Space.l)
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Brand.switchOn)
            }
        }
    }
}

/// A filled button of the menu. `primary` is for the one main action.
struct FilledButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View { Filled(configuration: configuration, primary: primary) }

    private struct Filled: View {
        let configuration: Configuration
        let primary: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(primary ? Brand.onAccent : Brand.text)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous).fill(primary ? Brand.accent : Brand.surface2)
                    .brightness(configuration.isPressed ? -0.08 : hovering ? 0.04 : 0))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A small choice or action. The selected one has an outline as well as a colour.
struct ChipButtonStyle: ButtonStyle {
    var isSelected = false
    var accented = false
    var fills = true
    func makeBody(configuration: Configuration) -> some View { Chip(configuration: configuration, style: self) }

    struct Chip: View {
        let configuration: Configuration
        let style: ChipButtonStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            ChipLabel(isSelected: style.isSelected, accented: style.accented, fills: style.fills) { configuration.label }
                .brightness(configuration.isPressed ? -0.06 : hovering ? 0.03 : 0)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }
    }
}

struct ChipLabel<Label: View>: View {
    var isSelected = false
    var accented = false
    var fills = true
    @ViewBuilder var label: Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        label
            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
            .foregroundStyle(isSelected || accented ? Brand.accent : Brand.text)
            .padding(.horizontal, fills ? 4 : 12)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 28)
            .background(shape.fill(isSelected ? Brand.accentFill : Brand.surface2.opacity(0.65)))
            .overlay { if isSelected { shape.strokeBorder(Brand.accent, lineWidth: 1) } }
            .contentShape(shape)
    }
}

/// A whole number typed or stepped. Anything else is ignored, and it never leaves its range.
struct NumberField: View {
    let title: String
    let unit: String
    let range: ClosedRange<Int>
    var step = 1
    @Binding var value: Int
    @State private var text = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField(title, text: $text).labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 24)
            Text(unit).foregroundStyle(Brand.text2)
            Stepper(title, value: $value, in: range, step: step).labelsHidden().controlSize(.small)
        }
        .font(.system(size: 13, weight: .medium)).monospacedDigit()
        .padding(.leading, 6).padding(.trailing, 4).frame(minHeight: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.surface2.opacity(0.65)))
        .onChange(of: value, initial: true) { _, new in if Int(text) != new { text = "\(new)" } }
        .onChange(of: text) { _, new in
            let digits = String(new.filter(\.isWholeNumber).prefix(4)), number = min(range.upperBound, max(range.lowerBound, Int(digits) ?? 0))
            if value != number { value = number }
            // An empty field stays empty while typing; everything else shows what is used.
            let shown = digits.isEmpty ? "" : "\(number)"
            if new != shown { text = shown }
        }
        .onSubmit { text = "\(value)" }
    }
}

extension View {
    /// The background, text colour and accent of every window and the menu.
    func brandSurface() -> some View {
        foregroundStyle(Brand.text).tint(Brand.accent).background(Brand.background)
    }
}

/// How serious an observation is: a shape and a colour, always next to text.
struct ToneSymbol: View {
    let tone: SessionReport.Tone

    var body: some View {
        Image(systemName: name).foregroundStyle(color).accessibilityHidden(true)
    }

    private var name: String {
        switch tone {
        case .good: "checkmark.circle"
        case .neutral: "info.circle"
        case .attention: "exclamationmark.circle"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .good: Brand.accent
        case .neutral: Brand.text2
        case .attention, .problem: Brand.warning
        }
    }
}

/// A large figure with a caption, for the three key metrics.
struct MetricView: View {
    let title: String
    let value: String?
    var detail: String?
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Space.xs) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.text2)
            Text(value ?? "—")
                .font(.system(size: 20, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(emphasized && value != nil ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail ?? (value == nil ? "Not measured" : " "))
                .font(.system(size: 11)).foregroundStyle(Brand.text2)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Label and value; an unavailable value is shown as "—", never as zero.
struct StatRow: View {
    let label: String
    let value: String?

    init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        LabeledContent(label) {
            Text(value ?? "—")
                .monospacedDigit()
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityValue(value ?? "Not available")
    }
}

/// Caption under a group of settings or statistics.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Brand.text2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Validation or error message, marked with a symbol as well as colour.
struct ErrorText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Plain button with a subtle hover fill, for secondary actions in the menu.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButton(configuration: configuration)
    }

    private struct QuietButton: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12))
                .foregroundStyle(isEnabled ? .primary : .tertiary)
                .padding(.horizontal, Brand.Space.s)
                .padding(.vertical, Brand.Space.xs)
                .background(
                    RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous)
                        .fill(.primary.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.08 : 0)))
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Calm, explanatory empty state.
struct EmptyStateView: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keeps the menu bar window as tall as its content. SwiftUI makes that window taller when
/// the content grows but never shorter again, which leaves empty bands around a shorter menu.
struct MenuWindowFitter: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> FitterView { FitterView() }
    func updateNSView(_ nsView: FitterView, context: Context) { nsView.height = height }

    final class FitterView: NSView {
        var height: CGFloat = 0 { didSet { if height != oldValue { fitSoon() } } }
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            // Opening the menu can bring an outdated height back.
            observer = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.fitSoon() }
                }
            }
            fitSoon()
        }

        /// Deferred: a window must not change during a view update. The top edge stays at the menu bar.
        private func fitSoon() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, height > 0, abs(window.frame.height - height) > 0.5 else { return }
                var frame = window.frame
                frame.origin.y = frame.maxY - height
                frame.size.height = height
                window.setFrame(frame, display: true)
            }
        }
    }
}

/// Reports whether the hosting window is at least partly visible on screen
/// (not hidden, minimized, ordered out or fully covered), from the window's
/// occlusion state. Lets live views stop refreshing when nobody can see them.
struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let window {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            report()
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            // Defer: state must not change during a view update.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }
    }
}
