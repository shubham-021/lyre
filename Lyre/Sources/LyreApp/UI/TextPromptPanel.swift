import AppKit
import LyreCore
import SwiftUI

private final class KeyablePromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class TextPromptPanelController: ObservableObject {
    private let model: LyreAppModel
    private var panel: KeyablePromptPanel?
    private var previousApp: NSRunningApplication?
    private var currentMacro: LyreMacro?
    private var localKeyMonitor: Any?

    @Published var macroName = ""
    @Published var fields: [PromptFieldItem] = []

    struct PromptFieldItem: Identifiable {
        let id: UUID
        let label: String
        let isSecret: Bool
        var value: String
    }

    init(model: LyreAppModel) {
        self.model = model
    }

    var isVisible: Bool { panel?.isVisible == true }

    func show(macro: LyreMacro, previousApp: NSRunningApplication?) {
        let items = macro.promptableTextSteps.map { entry in
            PromptFieldItem(
                id: entry.step.id,
                label: (entry.step.note?.isEmpty == false) ? entry.step.note! : "Step \(entry.index + 1)",
                isSecret: entry.text.isSecret,
                value: entry.text.value
            )
        }
        guard !items.isEmpty else {
            model.play(macro, bypassPrompt: true, targetPreviousApp: previousApp)
            return
        }

        self.previousApp = previousApp
        self.currentMacro = macro
        self.macroName = macro.name
        self.fields = items

        let panelHeight = CGFloat(min(max(items.count, 1), 5)) * 54 + 126
        let content = MaskedPanelFactory.makeContainer(
            rootView: TextPromptView(controller: self),
            material: .popover,
            cornerRadius: 18
        )

        if panel == nil {
            let p = KeyablePromptPanel(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: panelHeight),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            self.panel = p
        }

        guard let panel else { return }
        panel.setContentSize(NSSize(width: 420, height: panelHeight))
        panel.contentView = content
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.midX - 210, y: v.maxY - panelHeight - v.height * 0.18))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
    }

    func cancel() {
        let restore = previousApp
        hide()
        restore?.activate()
    }

    func submit() {
        guard let macro = currentMacro else {
            hide()
            return
        }
        var overrides: [UUID: String] = [:]
        for field in fields {
            overrides[field.id] = field.value
        }
        let restore = previousApp
        hide()
        restore?.activate()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            self?.model.play(macro, bypassPrompt: true, textOverrides: overrides, targetPreviousApp: restore)
        }
    }

    private func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
        currentMacro = nil
        NSApp.deactivate()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            switch event.keyCode {
            case 53:
                self.cancel()
                return nil
            case 36, 76:
                self.submit()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

private struct TextPromptView: View {
    @ObservedObject var controller: TextPromptPanelController
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focusedFieldID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LyreMascotView(state: .idle, size: 18)
                Text(controller.macroName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "text.cursor")
                    .font(.caption)
                    .foregroundStyle(LyreTheme.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($controller.fields) { $field in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.label)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Group {
                                if field.isSecret {
                                    SecureField("Leave empty to skip", text: $field.value)
                                } else {
                                    TextField("Leave empty to skip", text: $field.value)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedFieldID, equals: field.id)
                        }
                    }

                    Text("Clear a field to skip typing it. Your saved default stays unchanged.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
            }

            Divider()

            HStack(spacing: 8) {
                HStack(spacing: 4) { LyreKeycap("↵"); Text("Run") }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) { LyreKeycap("Esc"); Text("Cancel") }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { controller.cancel() }
                    .controlSize(.small)
                Button("Run") { controller.submit() }
                    .buttonStyle(.borderedProminent)
                    .tint(LyreTheme.accent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 420)
        .background(LyreTheme.shellTint(for: colorScheme))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LyreTheme.specularRim(for: colorScheme), lineWidth: 1)
        }
        .onAppear {
            if let first = controller.fields.first {
                focusedFieldID = first.id
                // Select default text so typing replaces it while Enter keeps it as-is.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            }
        }
    }
}
