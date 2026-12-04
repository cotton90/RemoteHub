// 본체 불빛: 앱으로 PC를 켜면 꺼 두고, 아래쪽 타일로 끄고 켠다.
// PC 화면을 잠그면 PC가 스스로 끄고, PC 앞에서 직접 로그인하면 다시 켠다 (setup.ps1의 RemoteHubLights 작업).
// 지금 꺼져 있는지는 PC가 알려 준다 (Store+PCStatus).

import SwiftUI

extension Store {
    /// 버튼을 눌렀을 때: 결과를 안내한다.
    func setLights(dark: Bool) {
        guard !lightsBusy, let d = devices.first else { return }
        lightsBusy = true
        enqueuePC { [weak self] in
            guard let self else { return }
            let done = await sendLights(d, dark: dark)
            lightsBusy = false
            if done { show(dark ? "본체 불빛을 껐습니다" : "본체 불빛을 켰습니다") }
            else { show("본체 불빛을 바꾸지 못했습니다. 설정에서 PC 설정 스크립트를 다시 실행해 주세요.", error: true) }
        }
    }

    /// 앱으로 PC를 켰을 때: 조용히 끈다. 막 켜진 PC는 아직 명령을 못 받을 수 있어 몇 번 다시 해 본다.
    func lightsOffQuietly(_ d: Device) async {
        for attempt in 1...4 {
            if await sendLights(d, dark: true) { return }
            if attempt < 4 { try? await Task.sleep(nanoseconds: 6_000_000_000) }
        }
        ActivityLog.shared.add("PC를 켠 뒤 본체 불빛을 끄지 못했습니다.", isError: true)
    }

    private func sendLights(_ d: Device, dark: Bool) async -> Bool {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return false }
        let command = "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\ProgramData\\RemoteHub\\lights.ps1 " + (dark ? "off" : "on")
        let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host, command: command)
        if result.status == 0 { lightsDark = dark }
        return result.status == 0
    }
}
