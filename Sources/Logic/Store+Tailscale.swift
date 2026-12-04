// Tailscale: 꺼져 있으면 켜기, 새로 들어온 기기 알림

import SwiftUI

extension Store {
    // MARK: Tailscale 켜기

    /// 이 Mac의 Tailscale을 켜고 PC 상태를 다시 확인한다. 명령으로 안 켜지면 Tailscale 앱을 연다.
    func startTailscale() {
        show("Tailscale을 켜는 중…")
        Task {
            if await tailscaleUp() {
                tailscaleOff = false
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await refresh()
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
                show("Tailscale 앱에서 직접 켜 주세요.", error: true)
            }
        }
    }

    // MARK: 새 기기 알림

    /// Tailscale 네트워크의 기기 목록을 보고, 전에 없던 기기가 있으면 알린다.
    /// 처음 살펴볼 때 있던 기기들은 모두 아는 기기로 친다.
    func checkNewDevices() async {
        guard let devices = await tailscaleDevices() else { return }
        guard let known = knownDevices else {
            rememberDevices(Set(devices.map(\.id)))
            return
        }
        let fresh = devices.filter { !known.contains($0.id) }
        for device in fresh where !announcedDevices.contains(device.id) {
            announcedDevices.insert(device.id)
            notify(title: "Tailscale에 새 기기가 들어왔습니다", body: "원격 센터에서 확인하세요.")
        }
        if fresh != newDevices { newDevices = fresh }
    }

    func rememberDevices(_ ids: Set<String>) {
        knownDevices = ids
        UserDefaults.standard.set(Array(ids).sorted(), forKey: "knownTailscaleDevices")
    }

    /// "확인": 이 기기는 아는 기기로 적어 두고 다시 알리지 않는다.
    func acknowledge(_ device: TailnetDevice) {
        rememberDevices((knownDevices ?? []).union([device.id]))
        newDevices.removeAll { $0.id == device.id }
    }

    /// Tailscale 관리 화면의 기기 목록을 브라우저로 연다 (모르는 기기를 지울 때).
    func openTailscaleMachines() {
        if let url = URL(string: "https://console.tailscale.com/admin/machines") { NSWorkspace.shared.open(url) }
    }
}
