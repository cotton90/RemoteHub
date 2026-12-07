// NAS 상태 확인과 전원 조작에 필요한 주소·계정을 PC 설정과 함께 편집합니다.
import SwiftUI

/// 주소와 MAC 주소의 저장은 Store에 맡기는 NAS 설정 항목입니다.
struct NASSettingsSection: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Section {
            TextField("상태 확인 주소 · Tailscale", text: $store.nas.host, prompt: Text("100.x.x.x"))
            TextField("상태 확인 주소 · 집 안", text: $store.nas.lanHost, prompt: Text("192.168.x.x"))
            TextField("MAC 주소", text: $store.nas.mac, prompt: Text("AA:BB:CC:DD:EE:FF"))
            TextField("공유기 주소 · Tailscale", text: $store.nas.relay, prompt: Text("100.x.x.x"))
            TextField("공유기 주소 · 집 안", text: $store.nas.lanRelay, prompt: Text("192.168.x.x"))
        } header: {
            Text("NAS")
        } footer: {
            Text("공유기에 PC 켜기와 같은 이 Mac의 키를 등록해야 합니다. NAS를 끄는 것은 NAS 쪽에서 합니다.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
