// NAS 상태와 전원 버튼을 상태 패널 맨 아래에 작게 모읍니다.
import SwiftUI

/// PC 연결 상태와 관계없이 NAS 전원을 확인하고 조작할 수 있는 행입니다.
struct NASPowerRow: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let online = store.nasReach == .online
        let state = store.nasBusy ?? (online ? "켜져 있음" : store.nasReach == .offline ? "꺼져 있음" : "확인 중")
        HStack(spacing: 6) {
            // 이렇게 작은 크기에서는 그린 그림이 뭉개져서, 작게 봐도 또렷한 시스템 기호를 쓴다.
            Image(systemName: online ? "externaldrive.fill.badge.checkmark" : "externaldrive.fill")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 22, height: 18)
                .foregroundStyle(online ? Color.green : Color.secondary)
            .accessibilityHidden(true)
            Text("NAS").font(.subheadline).fixedSize()
            Text(state)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help(state)
            // 켜는 것만 한다. 켜져 있을 때는 버튼을 두지 않는다 (끄는 것은 NAS 쪽에서 한다).
            if !online {
                Button("켜기") { store.askNASWake() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.nasBusy != nil)
                    .fixedSize()
                    .accessibilityLabel("NAS 켜기")
            }
        }
    }
}
