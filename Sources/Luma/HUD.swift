import AppKit
import SwiftUI

/// Small brightness indicator shown on the display that was changed via the keyboard.
@MainActor
final class HUD {
    static let shared = HUD()

    private let model = Model()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var generation = 0

    final class Model: ObservableObject {
        @Published var value: Double = 0
        @Published var name = ""
    }

    func show(_ value: Double, name: String, on displayID: CGDirectDisplayID) {
        model.value = value
        model.name = name
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 120))
        }
        generation += 1
        // Setting alpha directly (not via animator) also interrupts a fade-out already running.
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hideWork?.cancel()
        let shown = generation
        let work = DispatchWorkItem { [weak self, weak panel] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                panel?.animator().alphaValue = 0
            } completionHandler: {
                // A key pressed during the fade re-showed the HUD; don't hide that newer one.
                MainActor.assumeIsolated {
                    if self?.generation == shown { panel?.orderOut(nil) }
                }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 64),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }
}

private struct HUDView: View {
    @ObservedObject var model: HUD.Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill")
                LevelBar(value: model.value)
                Text("\(Int((model.value * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 240, height: 64)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A plain fill bar. The system ProgressView (NSProgressIndicator) eases slowly toward each new
/// value, so it trails behind quick key presses; this one follows within a tenth of a second.
private struct LevelBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15))
                Capsule()
                    .fill(.primary)
                    .frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.1), value: value)
    }
}
