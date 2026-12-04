import Foundation

/// PC의 관리자 PowerShell에서 한 번 실행하는 설정 스크립트를 만든다.
/// 스크립트 본문은 앱 번들의 Resources/pc 폴더에 있다.
///   - setup.ps1            설정 스크립트 틀 (SSH, 방화벽, 전원 설정, 모니터 끄기 작업과 지킴이 등록)
///   - guard.ps1            모니터 지킴이: 원격 접속 중에 PC 모니터가 다시 켜지면 다시 끈다
///   - monitor-off-run.ps1  "모니터 끄기" 작업: PC의 실제 모니터 쪽에서 monitor-off.ps1을 한 번 실행한다
///   - monitor-off.ps1      모니터에 "끄기"를 한 번 보낸다
///   - stats.ps1        PC 상태(CPU·램·그래픽카드)를 3초마다 한 줄씩 내보낸다 (PC에 설치하지 않고 SSH로 바로 실행)
///   - comfy.ps1        ComfyBox / ComfyUI의 생성 상태를 5초마다 한 줄씩 내보낸다 (마찬가지로 설치하지 않음)
///   - comfy-do.ps1     ComfyBox에 요청 하나를 보낸다: ComfyUI 켜기·끄기, 워크플로우 생성, 전체 중단
enum PCSetup {
    private static func resource(_ name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "ps1", subdirectory: "pc") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // 아래 스크립트들은 PC에 설치하지 않고, SSH 연결의 입력으로 넘겨 그때그때 실행한다.

    /// PC 상태를 계속 내보내는 스크립트
    static func statsScript() -> String? { resource("stats") }

    /// ComfyBox의 생성 상태를 계속 내보내는 스크립트. exePath는 PC에 있는 ComfyBox.exe의 경로.
    static func comfyScript(exePath: String) -> String? {
        resource("comfy")?.replacingOccurrences(of: "__COMFYBOX_EXE__", with: quoted(exePath))
    }

    /// ComfyBox에 요청 하나를 보내는 스크립트 (start, stop, flow, stopall). 실제 일은 ComfyBox가 한다.
    /// flow: "flow" 동작에서 생성할 워크플로우의 id (ComfyBox가 알려 준 것)
    static func comfyActionScript(_ action: String, count: Int, exePath: String, flow: String = "") -> String? {
        resource("comfy-do")?
            .replacingOccurrences(of: "__ACTION__", with: action)
            .replacingOccurrences(of: "__FLOW__", with: Data(flow.utf8).base64EncodedString())
            .replacingOccurrences(of: "__COUNT__", with: String(count))
            .replacingOccurrences(of: "__COMFYBOX_EXE__", with: quoted(exePath))
    }

    /// PowerShell의 작은따옴표 문자열 안에 넣을 수 있게 한다.
    private static func quoted(_ text: String) -> String { text.replacingOccurrences(of: "'", with: "''") }

    /// publicKey: PC가 받아들일 이 Mac의 SSH 공개 키
    static func script(publicKey: String) -> String? {
        guard let template = resource("setup"),
              let runScript = resource("monitor-off-run"),
              let guardScript = resource("guard"),
              let monitorOff = resource("monitor-off") else { return nil }
        return template
            .replacingOccurrences(of: "__PUBLIC_KEY__", with: publicKey)
            .replacingOccurrences(of: "__MONITOR_OFF_RUN_PS1__", with: runScript.trimmed)
            .replacingOccurrences(of: "__GUARD_PS1__", with: guardScript.trimmed)
            .replacingOccurrences(of: "__MONITOR_OFF_PS1__", with: monitorOff.trimmed)
    }
}
