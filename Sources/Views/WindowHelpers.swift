// 창의 밝기 전환과 모니터 사이 드래그 보정을 담당합니다.
import SwiftUI

/// PC 상태에 따른 밝기 전환을 창 전체에 부드럽게 적용합니다.
struct AppearanceFade: NSViewRepresentable {
    let light: Bool

    /// 밝기 모드가 실제로 바뀐 때만 전환을 시작하도록 이전 값을 기억합니다.
    final class Coordinator { var last: Bool? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.last = light
        return NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.last != light else { return }
        context.coordinator.last = light
        guard let frame = view.window?.contentView?.superview else { return }
        frame.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.8
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        frame.layer?.add(fade, forKey: "appearance")
    }
}

/// 배율이 다른 모니터로 옮길 때 창이 커서에서 떨어지지 않게 보정합니다.
struct WindowDragFix: NSViewRepresentable {
    /// 창에 붙은 이벤트 관찰과 드래그 위치 보정을 관리합니다.
    final class Tracker: NSView {
        private var tokens: [NSObjectProtocol] = []
        private var monitor: Any?
        private var grab: CGPoint?
        private var fixing = false

        deinit {
            tokens.forEach(NotificationCenter.default.removeObserver)
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self, weak window] event in
                guard let self, let window, event.window === window else { return event }
                if event.type == .leftMouseDown {
                    let f = window.frame, m = NSEvent.mouseLocation
                    let spot = CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
                    self.grab = (0...f.width).contains(spot.x) && (0...32).contains(spot.y) ? spot : nil
                } else {
                    self.grab = nil
                }
                return event
            }
            let names = [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification]
            for name in names {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] n in
                    guard let self, let w = n.object as? NSWindow else { return }
                    self.keepUnderCursor(w)
                })
            }
        }

        private func keepUnderCursor(_ w: NSWindow) {
            guard let grab, !fixing else { return }
            guard NSEvent.pressedMouseButtons & 1 == 1 else { self.grab = nil; return }
            let f = w.frame, m = NSEvent.mouseLocation
            let wanted = CGPoint(x: m.x - grab.x, y: m.y + grab.y - f.height)
            guard abs(wanted.x - f.minX) > 3 || abs(wanted.y - f.minY) > 3 else { return }
            fixing = true
            w.setFrameOrigin(wanted)
            fixing = false
        }
    }

    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) {}
}
