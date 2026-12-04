// 바로가기(즐겨찾는 프로그램) 관리와 실행, PC 화면 잠그기

import SwiftUI

extension Store {
    // MARK: 바로가기 관리

    func saveApp(_ app: FavoriteApp) {
        guard var d = devices.first else { return }
        if let i = d.apps.firstIndex(where: { $0.id == app.id }) { d.apps[i] = app } else { d.apps.append(app) }
        upsert(d)
    }


    /// 바로가기를 지워 달라는 요청. 앱 잠금을 정해 뒀으면 모니터 아래에서 비밀번호를 먼저 확인한다.
    func requestDelete(_ app: FavoriteApp) {
        guard hasLock else { return deleteApp(app) }
        deleteInput = ""; deleteWrong = false
        deleteTarget = app
    }

    /// 비밀번호를 넣고 "삭제"를 눌렀을 때. 맞으면 지우고, 틀리면 다시 넣을 수 있다.
    func confirmDelete() {
        guard let app = deleteTarget else { return }
        if matchesLock(deleteInput) {
            deleteTarget = nil
            deleteApp(app)
        } else {
            deleteWrong = true
        }
        deleteInput = ""
    }

    func cancelDelete() {
        deleteTarget = nil
        deleteInput = ""; deleteWrong = false
    }

    func deleteApp(_ app: FavoriteApp) {
        guard var d = devices.first else { return }
        d.apps.removeAll { $0.id == app.id }
        upsert(d)
    }

    // MARK: 프로그램 실행

    /// PC에 로그인해 있는 사용자의 화면에서 프로그램을 실행한다 (탐색기에서 더블클릭한 것과 같다).
    /// SSH로 바로 실행하면 화면에 보이지 않는 곳에서 뜨기 때문에, 예약 작업을 거쳐 사용자 세션에서 띄운다.
    /// 웹 주소나 이 Mac의 앱이면 이 Mac에서 연다 (PC 상태와 무관).
    func launch(_ app: FavoriteApp, on d: Device) {
        if app.isLink {
            if let url = URL(string: app.path.trimmed) { NSWorkspace.shared.open(url) } else { show("주소가 올바르지 않습니다", error: true) }
            return
        }
        if app.isMacItem {
            let url = URL(fileURLWithPath: app.path.trimmed)
            guard FileManager.default.fileExists(atPath: url.path) else {
                show("\(app.name)을(를) 이 Mac에서 찾을 수 없습니다", error: true)
                return
            }
            NSWorkspace.shared.open(url)
            return
        }
        let path = app.path.trimmed.replacingOccurrences(of: "'", with: "''")
        guard !path.isEmpty else { return }
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            show("PC 명령을 보내려면 설정에서 Windows 사용자 이름을 넣어 주세요.", error: true)
            return
        }
        // 실행 파일이면 이미 떠 있는지 먼저 본다 (같은 프로그램이 두 번 뜨지 않게). 떠 있으면 종료 코드 3.
        let script = """
        $path = '\(path)'
        if ($path -like '*.exe') {
          $name = [IO.Path]::GetFileNameWithoutExtension($path)
          if (Get-Process -Name $name -ErrorAction SilentlyContinue) { exit 3 }
        }
        $a = New-ScheduledTaskAction -Execute 'explorer.exe' -Argument ('"' + $path + '"')
        $p = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\\$env:USERNAME" -LogonType Interactive
        Register-ScheduledTask -TaskName 'RemoteHubLaunch' -Action $a -Principal $p -Force | Out-Null
        Start-ScheduledTask -TaskName 'RemoteHubLaunch'
        """
        show("\(app.name) 실행하는 중…")
        enqueuePC { [weak self] in
            guard let self else { return }
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            switch result.status {
            case 0: show("\(app.name)을(를) PC에서 실행했습니다")
            case 3: show("\(app.name)은(는) PC에서 이미 실행 중입니다")
            default: show("실행하지 못했습니다: " + (result.output.lastLine ?? "PC에 연결할 수 없습니다"), error: true)
            }
        }
    }

    // MARK: PC 화면 잠그기

    /// PC 앞의 화면을 잠근다 (Windows 키 + L 과 같다). 열려 있던 것은 그대로 두고 잠금 화면만 올린다.
    /// 화면이 열려 있다는 질문에 답했을 때. "아니요"면 그대로 두고, 나중에 아래 버튼으로 잠글 수 있다.
    func answerScreenWarning(yes: Bool) {
        screenWarning = false
        if yes { lockPC() }
    }

    func lockPC() {
        screenWarning = false
        guard !lockingPC, let d = devices.first else { return }
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        // 잠그기는 로그인한 사용자의 화면 안에서 실행해야 한다.
        let script = """
        $a = New-ScheduledTaskAction -Execute 'rundll32.exe' -Argument 'user32.dll,LockWorkStation'
        $p = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\\$env:USERNAME" -LogonType Interactive
        Register-ScheduledTask -TaskName 'RemoteHubLock' -Action $a -Principal $p -Force | Out-Null
        Start-ScheduledTask -TaskName 'RemoteHubLock'
        """
        lockingPC = true
        enqueuePC { [weak self] in
            guard let self else { return }
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            lockingPC = false
            if result.status == 0 { show("PC 화면을 잠갔습니다") }
            else { show("PC 화면을 잠그지 못했습니다: " + (result.output.lastLine ?? "PC에 연결할 수 없습니다"), error: true) }
        }
    }
}
