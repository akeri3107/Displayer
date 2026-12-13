import AppKit
import SwiftUI

/// 설정 계열 창만 등록한다. 최소화하거나 다른 창을 선택해도 Dock에는 남긴다.
struct SettingsDockPresence: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
    func updateNSView(_ view: WindowObserver, context: Context) {}

    final class WindowObserver: NSView {
        private static let openWindows = NSHashTable<NSWindow>.weakObjects()
        private var visibility: NSKeyValueObservation?
        private weak var observed: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            visibility = nil
            if let observed {
                NotificationCenter.default.removeObserver(self, name: nil, object: observed)
                Self.openWindows.remove(observed)
            }
            observed = window
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(opened), name: NSWindow.didBecomeKeyNotification, object: window)
                NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: window)
                visibility = window.observe(\.isVisible, options: [.initial, .new]) { [weak self] _, change in
                    guard change.newValue == true else { return }
                    Task { @MainActor in
                        guard let self, self.observed?.isVisible == true else { return }
                        self.opened()
                    }
                }
                if window.isVisible { Self.openWindows.add(window) }
            }
            updatePolicy()
        }

        @objc private func opened() {
            if let observed { Self.openWindows.add(observed) }
            updatePolicy()
        }

        @objc private func closed() {
            if let observed { Self.openWindows.remove(observed) }
            updatePolicy()
        }

        private func updatePolicy() {
            let policy: NSApplication.ActivationPolicy = Self.openWindows.allObjects.isEmpty ? .accessory : .regular
            if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        }
    }
}
