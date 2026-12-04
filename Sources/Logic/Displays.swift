import AppKit

/// 모니터 배치와, 그 위에서 PC 화면 창이 놓일 자리.
///
/// 손쉬운 사용(Accessibility)이 쓰는 좌표는 주 모니터의 왼쪽 위가 원점이고 아래로 갈수록 커진다.
/// AppKit의 좌표(왼쪽 아래가 원점)와 반대라서, 여기서 한 번 바꿔 두고 나머지 코드는 한 가지 좌표만 쓴다.
@MainActor
enum Displays {
    /// 지금의 모니터 배치를 가리키는 이름. 외장 모니터를 꽂거나 뽑으면 달라진다.
    /// 배치마다 PC 화면 창의 자리를 따로 기억하는 데 쓴다.
    static var layoutKey: String {
        NSScreen.screens.map { NSStringFromRect($0.frame) }.sorted().joined(separator: "|")
    }

    private static func flipped(_ rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 각 모니터에서 창을 놓을 수 있는 영역 (메뉴 막대와 Dock을 뺀 곳)
    private static var usableAreas: [CGRect] { NSScreen.screens.map { flipped($0.visibleFrame) } }

    /// 창의 제목 막대를 마우스로 잡을 수 있을 만큼 화면 안에 들어와 있는지.
    /// 모니터를 뽑은 뒤 예전 자리를 그대로 쓰면 창이 화면 밖에 떠서 잡을 수 없게 된다.
    static func isReachable(_ frame: CGRect) -> Bool {
        let titleBar = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 28)
        return usableAreas.contains { area in
            let shown = area.intersection(titleBar)
            return shown.width >= 120 && shown.height >= 20
        }
    }

    /// 원격 센터 창이 떠 있는 모니터의 영역 (없으면 마우스가 있는 모니터)
    static var areaOfAppWindow: CGRect? {
        let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        let mouse = NSEvent.mouseLocation
        let screen = window?.screen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return screen.map { flipped($0.visibleFrame) }
    }

    /// size를 (비율을 지키며) area 안에 들어가게 줄여서 한가운데에 놓는다.
    static func fit(_ size: CGSize, into area: CGRect) -> CGRect {
        let margin: CGFloat = 24
        let scale = min(1, (area.width - margin * 2) / max(size.width, 1), (area.height - margin * 2) / max(size.height, 1))
        let fitted = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        return CGRect(x: (area.midX - fitted.width / 2).rounded(), y: (area.midY - fitted.height / 2).rounded(),
                      width: fitted.width, height: fitted.height)
    }
}
