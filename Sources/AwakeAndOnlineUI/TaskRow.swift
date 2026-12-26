import AwakeAndOnlineCore
import SwiftUI

/// The app or command a session follows: choose one before or during a session. The list of
/// processes is read when it opens, never before and never repeatedly.
struct TaskRow: View {
    @Bindable var controller: SessionController
    /// The open list; nil while it is closed.
    @Binding var candidates: [SessionTask]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Brand.Space.l) {
                Text("Task").font(.system(size: 13)).foregroundStyle(Brand.text2).frame(width: 58, alignment: .leading)
                Button { candidates = candidates == nil ? controller.taskCandidates() : nil } label: {
                    HStack(spacing: Brand.Space.xs) {
                        Text(controller.task?.name ?? prompt).foregroundStyle(controller.task == nil ? Brand.accent : Brand.text).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: Brand.Space.xs)
                        if controller.state != .stopped, let log = controller.taskLog {
                            Text(TaskDisplay.status(log, isRunning: true)).font(.system(size: 12)).foregroundStyle(log.endedBadly ? Brand.warning : Brand.text2)
                                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                        }
                        Image(systemName: candidates == nil ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.text2).accessibilityHidden(true)
                    }
                    .font(.system(size: 13)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controller.task?.isSupervised == true)
                .help("Follow one running app or command until it exits")
                .accessibilityLabel("Task").accessibilityValue(value).accessibilityHint(candidates == nil ? "Shows running apps and commands" : "Closes the list")
            }
            if let candidates { list(candidates) }
            if let task = controller.task, !task.isSupervised, controller.taskLog?.isOver != true || controller.state == .stopped {
                Toggle("End the session when it exits", isOn: $controller.settings.endsWhenTaskExits)
                    .toggleStyle(.checkbox).font(.system(size: 12)).padding(.leading, 58 + Brand.Space.l)
                if task.kind == .app {
                    Text("An app that stays open doesn't exit when its work is done.")
                        .font(.system(size: 11)).foregroundStyle(Brand.text2).padding(.leading, 58 + Brand.Space.l).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private let prompt = "Choose an app or command…"

    private var value: String {
        guard let task = controller.task else { return "None" }
        return controller.state == .stopped ? task.name : task.name + (controller.taskLog.map { ", " + TaskDisplay.status($0, isRunning: true) } ?? "")
    }

    private func list(_ all: [SessionTask]) -> some View {
        let commands = all.filter { $0.kind == .command }, apps = all.filter { $0.kind == .app }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if controller.task != nil { row("None", nil, isSelected: false) { choose(nil) } }
                section("In a terminal", commands)
                section("Apps", apps)
            }
            .padding(Brand.Space.xs)
        }
        .frame(height: 196)
        .background(RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous).fill(Brand.surface2.opacity(0.4)))
    }

    @ViewBuilder
    private func section(_ title: String, _ tasks: [SessionTask]) -> some View {
        if !tasks.isEmpty {
            Text(title).font(.system(size: 11)).foregroundStyle(Brand.text2).padding(.horizontal, Brand.Space.s).padding(.top, 6).accessibilityAddTraits(.isHeader)
            ForEach(tasks) { task in
                row(task.name, TaskDisplay.detail(task), isSelected: controller.task?.id == task.id) { choose(task) }
            }
        }
    }

    private func row(_ name: String, _ detail: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Brand.Space.s)
                if let detail { Text(detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2).lineLimit(1) }
                if isSelected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Brand.accent) }
            }
        }
        .buttonStyle(RowButtonStyle(isSelected: isSelected, padding: 3)).accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ task: SessionTask?) {
        controller.follow(task)
        candidates = nil
    }
}
