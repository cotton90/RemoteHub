import Foundation

// PC에서 돌리는 PowerShell 스크립트를 앱 번들(Resources/pc)에서 꺼내 준다.
//   setup.ps1            PC에서 한 번 실행하는 설정 (SSH, 방화벽, 전원, 모니터 끄기 작업과 지킴이)
//   guard.ps1            모니터 지킴이: 원격 접속 중에 PC 모니터가 켜지면 다시 끈다
//   monitor-off(-run)    PC 모니터에 "끄기"를 한 번 보낸다
//   lights.ps1           본체 불빛을 끄거나(off) 원래대로 켠다(on). 지킴이가 원격 접속 중에 쓴다
//   status.ps1           화면 잠김·본체 불빛·모니터 상태를 계속 한 줄씩 내보낸다
//   stats.ps1            CPU·램 상태를 계속 한 줄씩 내보낸다
//   comfy.ps1            ComfyBox의 생성 상태를 계속 한 줄씩 내보낸다
//   comfy-do.ps1         ComfyBox에 요청 하나를 보낸다
// 아래 네 개(status, stats, comfy, comfy-do)는 PC에 설치하지 않고 SSH로 그때그때 실행한다.
enum PCSetup {
    private static func resource(_ name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "ps1", subdirectory: "pc") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func statsScript() -> String? { resource("stats") }
    static func statusScript() -> String? { resource("status") }

    /// exePath: PC에 있는 ComfyBox.exe의 경로
    static func comfyScript(exePath: String) -> String? {
        resource("comfy")?.replacingOccurrences(of: "__COMFYBOX_EXE__", with: quoted(exePath))
    }

    /// action: 보낼 요청의 이름, flow: 대상 워크플로우의 id (필요할 때만)
    static func comfyActionScript(_ action: String, count: Int, exePath: String, flow: String = "") -> String? {
        resource("comfy-do")?
            .replacingOccurrences(of: "__ACTION__", with: action)
            .replacingOccurrences(of: "__FLOW__", with: Data(flow.utf8).base64EncodedString())
            .replacingOccurrences(of: "__COUNT__", with: String(count))
            .replacingOccurrences(of: "__COMFYBOX_EXE__", with: quoted(exePath))
    }

    /// PowerShell의 작은따옴표 문자열 안에 넣을 수 있게 한다.
    private static func quoted(_ text: String) -> String { text.replacingOccurrences(of: "'", with: "''") }

    /// PC의 관리자 PowerShell에 붙여 넣는 설정 스크립트. publicKey: 이 Mac의 SSH 공개 키
    static func script(publicKey: String) -> String? {
        guard let template = resource("setup"),
              let runScript = resource("monitor-off-run"),
              let guardScript = resource("guard"),
              let monitorOff = resource("monitor-off"),
              let lights = resource("lights") else { return nil }
        return template
            .replacingOccurrences(of: "__PUBLIC_KEY__", with: publicKey)
            .replacingOccurrences(of: "__MONITOR_OFF_RUN_PS1__", with: runScript.trimmed)
            .replacingOccurrences(of: "__GUARD_PS1__", with: guardScript.trimmed)
            .replacingOccurrences(of: "__MONITOR_OFF_PS1__", with: monitorOff.trimmed)
            .replacingOccurrences(of: "__LIGHTS_PS1__", with: lights.trimmed)
    }
}
