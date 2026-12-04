// 창 아래쪽의 명령 타일 두 줄: 윗줄은 화면·불빛·잠금, 아랫줄은 전원

import SwiftUI

/// PC에 보내는 명령 타일을 두 줄로 놓습니다.
struct ActionTiles: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                monitorTile
                lightsTile
                lockTile
                sleepTimerTile
            }
            HStack(spacing: 6) {
                actionTile(.sleep)
                actionTile(.restart)
                actionTile(.shutdown)
            }
        }
    }

    @ViewBuilder private func actionTile(_ action: PCAction) -> some View {
        if action.needsConfirm {
            // 재시작·종료는 실수로 눌리지 않게 길게 눌러야 실행된다.
            HoldTile(title: action.label, icon: action.icon, tint: action.tint) {
                store.run(action, on: device)
            } onShortPress: {
                store.showHint("길게 누르면 \(action.label)합니다")
            }
        } else {
            Tile(title: action.label, icon: action.icon, tint: action.tint) { store.run(action, on: device) }
        }
    }

    /// 모니터가 이미 꺼져 있으면 흐리게 보여 준다. 상태를 모르면 누를 수 있게 둔다.
    private var monitorTile: some View {
        Tile(title: store.monitorOff == true ? "PC 모니터 꺼짐" : PCAction.monitorOff.label,
             icon: PCAction.monitorOff.icon, tint: PCAction.monitorOff.tint) {
            store.run(.monitorOff, on: device)
        }
        .disabled(store.monitorOff == true)
    }

    /// 그림과 색은 지금 상태를 보여 준다 (켜져 있으면 노란 전구, 꺼져 있으면 회색).
    /// 마우스를 올리면 누른 뒤의 모습으로 바뀐다.
    private var lightsTile: some View {
        let lit = Color(red: 0.93, green: 0.66, blue: 0.14), dark = Color(red: 0.30, green: 0.33, blue: 0.42)
        return Tile(title: store.lightsDark ? "본체 불빛 켜기" : "본체 불빛 끄기",
             icon: store.lightsDark ? "lightbulb.slash.fill" : "lightbulb.fill",
             glyph: store.lightsDark ? TileArt.lightsOffGlyph : TileArt.lightsOnGlyph,
             hoverGlyph: store.lightsDark ? TileArt.lightsOnGlyph : TileArt.lightsOffGlyph,
             hoverTint: store.lightsDark ? lit : dark,
             tint: store.lightsDark ? dark : lit) {
            store.setLights(dark: !store.lightsDark)
        }
        .disabled(store.lightsBusy)
    }

    private var lockTile: some View {
        // 상태를 모르면 잠겼다고 단정하지 않고 잠금 버튼을 쓸 수 있게 둔다.
        Tile(title: store.lockingPC ? "잠그는 중…" : store.screenLocked == true ? "PC 화면 잠김" : "PC 화면 잠그기",
             icon: "lock.fill", glyph: TileArt.lockGlyph, tint: Color(red: 0.85, green: 0.62, blue: 0.18)) {
            store.lockPC()
        }
        .disabled(store.screenLocked == true || store.lockingPC)
    }

    private var sleepTimerTile: some View {
        Tile(title: store.sleepAt.map { $0.formatted(date: .omitted, time: .shortened) + "에 절전" } ?? "예약 절전",
             icon: store.sleepAt == nil ? "timer" : "clock.badge.checkmark",
             caption: store.sleepAt.map { $0.formatted(date: .omitted, time: .shortened) }, tint: .teal) {
            store.sleepMenuOpen.toggle()
        }
        .popover(isPresented: $store.sleepMenuOpen, arrowEdge: .top) {
            SleepMenu(device: device)
        }
    }
}
