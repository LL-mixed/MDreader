import AppKit
import SwiftUI

/// Resolves the exact NSWindow hosting a ContentView without scanning NSApp.windows.
struct DocumentWindowProbe: NSViewRepresentable {
    let onResolve: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> ProbeView {
        ProbeView(onResolve: onResolve)
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.onResolve = onResolve
        nsView.resolveWindow()
    }

    @MainActor
    final class ProbeView: NSView {
        var onResolve: @MainActor (NSWindow) -> Void
        private weak var resolvedWindow: NSWindow?

        init(onResolve: @escaping @MainActor (NSWindow) -> Void) {
            self.onResolve = onResolve
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolveWindow()
        }

        func resolveWindow() {
            guard let window, resolvedWindow !== window else { return }
            resolvedWindow = window
            onResolve(window)
        }
    }
}
