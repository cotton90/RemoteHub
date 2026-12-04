// 예약 절전 시간과 취소를 고르는 화면입니다.
import SwiftUI

/// PC를 절전할 시간과 예약 취소를 고르는 팝오버입니다.
struct SleepMenu: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let at = store.sleepAt {
                Text("\(at.formatted(date: .omitted, time: .shortened))에 절전 예약됨")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                row("예약 취소", role: .destructive) { store.cancelSleep(device) }
                Divider().padding(.vertical, 2)
            }
            Text(store.sleepAt == nil ? "언제 절전할까요?" : "다른 시간으로 바꾸기")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            ForEach([30, 60, 120, 240], id: \.self) { minutes in
                row(minutes < 60 ? "\(minutes)분 뒤" : "\(minutes / 60)시간 뒤") { store.scheduleSleep(device, minutes: minutes) }
            }
        }
        .padding(10)
        .frame(width: 190)
    }

    private func row(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.accessoryBar)
    }
}
