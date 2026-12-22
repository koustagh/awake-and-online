import AwakeAndOnlineCore
import SwiftUI

/// The only onboarding: one view, shown once. It explains the purpose and
/// that nothing runs or is contacted until Start; permissions are asked for
/// only when the feature that needs them is switched on.
public struct WelcomeView: View {
    let onGetStarted: () -> Void

    public init(onGetStarted: @escaping () -> Void) {
        self.onGetStarted = onGetStarted
    }

    public var body: some View {
        VStack(spacing: Brand.Space.xl) {
            VStack(spacing: Brand.Space.m) {
                AppIconImage().frame(width: 96, height: 96)
                Text("Welcome to Awake & Online").font(.system(size: 22, weight: .semibold))
                Text("Keep your Mac awake, check connectivity and see network activity, from the menu bar.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Brand.Space.m) {
                feature("sun.max", "Keep Awake", "Prevents idle sleep while a session runs.")
                feature("dot.radiowaves.left.and.right", "Connectivity", "Optional HTTPS check of an endpoint you choose.")
                feature("arrow.up.arrow.down", "Network Monitor", "Passive byte counters. Sends nothing.")
                feature("cursorarrow.motionlines", "Mouse Jiggler", "Optional. Needs Accessibility permission, asked only when you use it.")
            }
            Text("Nothing runs and nothing is contacted until you press Start Session in the menu bar.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onGetStarted) {
                Text("Get Started").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 32)
        .frame(width: 460)
        .tint(Brand.accent)
    }

    private func feature(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Brand.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(Brand.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
