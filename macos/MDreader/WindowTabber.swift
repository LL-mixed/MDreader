import AppKit
import SwiftUI

/// Coordinates native AppKit tabs using document windows registered by ContentView.
///
/// Only registered, titled document windows receive tab configuration. Transient
/// AppKit windows such as tooltips, menus, Settings, and About are never inspected
/// or mutated.
@MainActor
enum WindowTabber {
    private static let tabbingIdentifier = "com.mdreader.main"
    private static var registrations: [ObjectIdentifier: Registration] = [:]
    private static var windowsByDocumentID: [UUID: WeakWindow] = [:]
    private static var pending: [UUID: PendingTab] = [:]

    static func register(
        window: NSWindow,
        documentID: UUID?,
        onClose: (() -> Void)? = nil,
        onActivate: (() -> Void)? = nil
    ) {
        guard isDocumentWindow(window) else { return }

        let key = ObjectIdentifier(window)
        if registrations[key] == nil {
            window.tabbingMode = .preferred
            window.tabbingIdentifier = tabbingIdentifier
            let observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak window] _ in
                guard let window else { return }
                Task { @MainActor in unregister(window: window) }
            }
            let activateObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { _ in
                Task { @MainActor in registrations[key]?.onActivate?() }
            }
            registrations[key] = Registration(
                window: window,
                closeObserver: observer,
                activateObserver: activateObserver
            )
        }

        registrations[key]?.onClose = onClose
        registrations[key]?.onActivate = onActivate

        updateDocumentID(documentID, for: window)
        guard let documentID, let request = pending.removeValue(forKey: documentID) else { return }
        merge(window, into: request.source)
    }

    static func updateDocumentID(_ documentID: UUID?, for window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard let registration = registrations[key] else { return }

        if let previousID = registration.documentID,
           windowsByDocumentID[previousID]?.window === window {
            windowsByDocumentID.removeValue(forKey: previousID)
        }
        registration.documentID = documentID
        if let documentID {
            windowsByDocumentID[documentID] = WeakWindow(window)
        }
    }

    static func openDocAsTab(id: UUID, source: NSWindow?, using openWindow: OpenWindowAction) {
        openDocAsTab(id: id, source: source) {
            openWindow(value: id)
        }
    }

    static func openDocAsTab(id: UUID, source: NSWindow?, open: () -> Void) {
        cleanupReleasedWindows()
        guard let source, registrations[ObjectIdentifier(source)] != nil else {
            open()
            return
        }

        if let existing = windowsByDocumentID[id]?.window {
            merge(existing, into: source)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let request = PendingTab(source: source)
        pending[id] = request
        open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard pending[id] === request else { return }
            pending.removeValue(forKey: id)
        }
    }

    private static func isDocumentWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    private static func merge(_ target: NSWindow, into source: NSWindow?) {
        guard let source, source !== target,
              registrations[ObjectIdentifier(source)] != nil,
              registrations[ObjectIdentifier(target)] != nil else { return }
        if source.tabbedWindows?.contains(where: { $0 === target }) == true { return }
        source.addTabbedWindow(target, ordered: .above)
    }

    private static func unregister(window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard let registration = registrations.removeValue(forKey: key) else { return }
        NotificationCenter.default.removeObserver(registration.closeObserver)
        NotificationCenter.default.removeObserver(registration.activateObserver)
        if let documentID = registration.documentID,
           windowsByDocumentID[documentID]?.window === window {
            windowsByDocumentID.removeValue(forKey: documentID)
        }
        registration.onClose?()
        pending = pending.filter { $0.value.source !== window }
    }

    private static func cleanupReleasedWindows() {
        windowsByDocumentID = windowsByDocumentID.filter { $0.value.window != nil }
        registrations = registrations.filter { $0.value.window != nil }
        pending = pending.filter { $0.value.source != nil }
    }

    static func resetForTesting() {
        for registration in registrations.values {
            NotificationCenter.default.removeObserver(registration.closeObserver)
            NotificationCenter.default.removeObserver(registration.activateObserver)
        }
        registrations.removeAll()
        windowsByDocumentID.removeAll()
        pending.removeAll()
    }

    static var registeredWindowCountForTesting: Int {
        cleanupReleasedWindows()
        return registrations.count
    }

    private final class Registration {
        weak var window: NSWindow?
        var documentID: UUID?
        var onClose: (() -> Void)?
        var onActivate: (() -> Void)?
        let closeObserver: NSObjectProtocol
        let activateObserver: NSObjectProtocol

        init(window: NSWindow, closeObserver: NSObjectProtocol, activateObserver: NSObjectProtocol) {
            self.window = window
            self.closeObserver = closeObserver
            self.activateObserver = activateObserver
        }
    }

    private final class PendingTab {
        weak var source: NSWindow?

        init(source: NSWindow) {
            self.source = source
        }
    }

    private final class WeakWindow {
        weak var window: NSWindow?

        init(_ window: NSWindow) {
            self.window = window
        }
    }
}
