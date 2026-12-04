// 앱의 시작점과 메인 창·메뉴 막대 장면을 정의합니다.
import SwiftUI

/// 앱의 메인 창과 메뉴 막대가 같은 Store를 사용하도록 연결합니다.
@main
struct RemoteHubApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        Window("원격 센터", id: "main") {
            ContentView().environmentObject(store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra("원격 센터", systemImage: "desktopcomputer") {
            MenuBarContent().environmentObject(store)
        }
    }
}
