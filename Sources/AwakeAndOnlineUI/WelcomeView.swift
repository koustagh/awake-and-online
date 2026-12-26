import AwakeAndOnlineCore
import SwiftUI

/// The only onboarding: one window, shown once. It explains one session and offers to start it.
/// Nothing is recorded or contacted before that button, and no permission is asked for here.
public struct WelcomeView: View {
    let controller: SessionController
    let close: () -> Void
    @State private var preset: SessionPreset
    @State private var hasStarted: Bool

    /// `hasStarted` is for the review tool.
    public init(controller: SessionController, hasStarted: Bool = false, close: @escaping () -> Void) {
        self.controller = controller
        self.close = close
        _preset = State(initialValue: .overnight)
        _hasStarted = State(initialValue: hasStarted)
    }

    public var body: some View {
        VStack(spacing: Brand.Space.xl) {
            VStack(spacing: Brand.Space.s) {
                AppIconImage().frame(width: 72, height: 72).accessibilityHidden(true)
                Text(hasStarted ? "Your session is running" : "Keep your Mac working. Know what happened.")
                    .font(.system(size: 20, weight: .semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            }
            if hasStarted { running } else { choice }
        }
        .padding(.horizontal, 40).padding(.vertical, 28)
        .frame(width: 460)
        .tint(Brand.accent)
    }

    // MARK: Before

    @ViewBuilder
    private var choice: some View {
        Text("Start a session and walk away. Afterwards a report shows what was observed. What should it record?")
            .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: Brand.Space.s) {
            option(.overnight, hasBattery ? "Sleep, power, connection and traffic" : "Sleep, connection and traffic", "Recommended. While a session runs, the app asks \(host) for a small page every \(StatFormat.seconds(controller.settings.probeInterval)). That server sees your IP address, as with any website. Traffic is only counted on this Mac.")
            option(.keepAwake, hasBattery ? "Only sleep and power" : "Only sleep", "Nothing is contacted. The report can't say whether the connection dropped.")
        }
        lid
        if let error = controller.lastError { ErrorText(error) }
        VStack(spacing: Brand.Space.m) {
            Button(action: start) { Text("Start First Session").frame(minWidth: 180) }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            Button("Not Now", action: close).buttonStyle(.link).keyboardShortcut(.cancelAction)
        }
    }

    private var hasBattery: Bool { controller.power?.percent != nil }
    private var host: String { URL(string: controller.settings.endpoint)?.host() ?? "the address in Settings" }

    private func option(_ value: SessionPreset, _ title: String, _ text: String) -> some View {
        let isSelected = preset == value
        return Button { preset = value } label: {
            HStack(alignment: .firstTextBaseline, spacing: Brand.Space.m) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").font(.system(size: 14)).foregroundStyle(isSelected ? Brand.accent : Brand.text2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(text).font(.system(size: 12)).foregroundStyle(Brand.text2)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(Brand.Space.m)
            .background(RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous).fill(isSelected ? Brand.accentFill : Brand.surface2.opacity(0.4)))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous).strokeBorder(Brand.accent, lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var lid: some View {
        Label("Leave the lid open: closing it still puts the Mac to sleep.", systemImage: "laptopcomputer")
            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func start() {
        // A schedule can already have started one. It keeps its own switches.
        if controller.state == .stopped {
            var settings = controller.settings
            settings.apply(preset)
            controller.settings = settings
        }
        if controller.start() { hasStarted = true }
    }

    // MARK: After

    @ViewBuilder
    private var running: some View {
        VStack(alignment: .leading, spacing: Brand.Space.m) {
            step("1", "Find it in the menu bar", "The icon is at the top right of the screen. There is none in the Dock.") {
                BrandMarkView(variant: .running, arcColor: Brand.text, dotColor: Brand.text).frame(width: 18, height: 18)
            }
            step("2", "Walk away", "Leave the lid open: closing it still puts the Mac to sleep.")
            step("3", "Come back and stop it", "Then choose Report in the same menu.")
        }
        Button(action: close) { Text("Done").frame(minWidth: 180) }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
    }

    private func step(_ number: String, _ title: String, _ text: String, @ViewBuilder symbol: () -> some View = { EmptyView() }) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Brand.Space.m) {
            Text(number).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(Brand.accent).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Brand.Space.s) { Text(title).font(.system(size: 13, weight: .semibold)); symbol().accessibilityHidden(true) }
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
