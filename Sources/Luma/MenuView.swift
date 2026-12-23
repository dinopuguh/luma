import SwiftUI

struct MenuView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var manager: DisplayManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Brightness").font(.headline)
                Spacer()
                Toggle(isOn: $manager.linked) {
                    Label("Link", systemImage: "link")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Move every display together")
            }

            if manager.displays.count > 1 {
                BrightnessRow(icon: "sun.max", title: "All displays", subtitle: nil,
                              value: Binding(get: { manager.averageBrightness }, set: { manager.setAll($0) }))
                Divider()
            }

            ForEach(manager.displays) { display in
                BrightnessRow(icon: display.isBuiltin ? "laptopcomputer" : "display",
                              title: display.name,
                              subtitle: display.method.label,
                              value: Binding(get: { display.brightness },
                                             set: { manager.setBrightness($0, for: display.id) }))
                    .contextMenu { methodMenu(display) }
            }

            Divider()
            settings
            Divider()

            HStack {
                Button("Refresh") { manager.reload() }
                Spacer()
                Button("Quit Luma") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            manager.refreshValues()
            state.recheckAccessibility()
        }
    }

    @ViewBuilder
    private func methodMenu(_ display: Display) -> some View {
        Section("Control method") {
            ForEach(display.available, id: \.self) { method in
                Button {
                    manager.setMethod(method, for: display.id)
                } label: {
                    if method == display.method { Label(method.label, systemImage: "checkmark") } else { Text(method.label) }
                }
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Shortcuts  ⌃⌥⌘↑ / ⌃⌥⌘↓", isOn: $state.shortcutsEnabled)
            Toggle("Brightness keys follow the pointer", isOn: $state.routeBrightnessKeys)
                .help("F1/F2 change the display the mouse pointer is on")
            if state.needsAccessibility {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Allow Accessibility so the keys can reach external displays").font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Grant…") { state.requestAccessibility() }.controlSize(.small)
                }
            }
            Toggle("Launch at login", isOn: $state.launchAtLogin)
            Text("Right-click a display to change how it is controlled.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .toggleStyle(.checkbox)
    }
}

private struct BrightnessRow: View {
    let icon: String
    let title: String
    let subtitle: String?
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                Spacer()
                Text("\(Int((value * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
                Slider(value: $value, in: 0...1)
            }
        }
    }
}
