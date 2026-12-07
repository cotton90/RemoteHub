// NAS 웹 바로가기에는 상태만 표시하고, 전원 조작은 오른쪽 상태 패널에 맡깁니다.
import SwiftUI

/// 웹 바로가기의 모양을 유지하면서 NAS의 켜짐과 대기를 구분합니다.
struct NASShortcutTile: View {
    @EnvironmentObject var store: Store
    let app: FavoriteApp
    let device: Device
    let tint: Color

    var body: some View {
        let offline = store.nasReach == .offline
        let busy = store.nasBusy != nil
        SquareTile(symbol: app.icon?.trimmed.isEmpty == false ? app.icon?.trimmed : nil, text: app.initials,
                   style: .solid(offline ? Color(white: 0.45) : tint), dimmed: offline,
                   badge: busy ? nil : offline ? "power" : "arrow.up.right",
                   glow: store.nasReach == .online, busy: busy, help: help) {
            guard store.nasBusy == nil else { return }
            if store.nasReach == .offline { store.showHint("NAS가 꺼져 있습니다") }
            else { store.launch(app, on: device) }
        }
        .disabled(busy)
    }

    private var help: String {
        if let busy = store.nasBusy { return busy }
        switch store.nasReach {
        case .online: return "NAS 켜져 있음 · 누르면 열기 (오른쪽 클릭: 편집)"
        case .offline: return "NAS 꺼져 있음 · 오른쪽 상태 패널에서 켜기 (오른쪽 클릭: 편집)"
        case .unknown: return "NAS 상태 확인 중 · 누르면 열기 (오른쪽 클릭: 편집)"
        }
    }
}
