// 메뉴 막대에서 창을 열거나 PC를 조작하는 메뉴입니다.
import SwiftUI

/// 메인 창을 닫아도 메뉴 막대에서 PC를 조작할 수 있게 합니다.
struct MenuBarContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let d = store.devices.first {
            let online = store.status[d.id] == .online
            let connected = online && store.connected[d.id] == true
            let idle = store.busy[d.id] == nil
            Text("\(d.title) · \(store.locked ? "잠김" : store.busy[d.id] ?? (connected ? "화면 연결됨" : online ? "켜짐" : "꺼짐"))")
            Group {
                if connected {
                    Button("PC 화면 보기") { store.connect(d) }
                    Button("연결 해제") { store.disconnect(d) }
                } else if online {
                    Button("화면 연결") { store.connect(d) }
                } else {
                    Button("켜고 연결") { store.wakeAndConnect(d) }
                    Button("켜기만") { store.wake(d) }
                }
                if online {
                    Divider()
                    ForEach(PCAction.allCases) { action in
                        Button(action.label + (action.needsConfirm ? "…" : "")) { store.run(action, on: d, confirm: true) }
                    }
                }
            }
            .disabled(!idle || store.locked)
            Divider()
        }
        Toggle("Dock에서 숨기기", isOn: $store.hideFromDock)
        Button("원격 센터 열기") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
