// 전원: 켜기(Wake-on-LAN), 끄기·재시작·절전 명령, 예약 절전

import SwiftUI

extension Store {
    // MARK: 전원 확인 (모니터를 눌렀을 때)

    /// 모니터 아래에 "켤까요?" / "끌까요?"를 띄운다. 8초 동안 답이 없으면 사라진다.
    func askPower(_ d: Device, turnOn: Bool) {
        guard busy[d.id] == nil else { return }
        wakeConnectQuestion = false
        powerQuestion[d.id] = turnOn
        questionTask?.cancel()
        questionTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { powerQuestion[d.id] = nil }
        }
    }

    /// 켜져 있는 ComfyBox 아이콘을 다시 눌렀을 때: 모니터 아래에 "종료할까요?"를 띄운다. 8초 동안 답이 없으면 사라진다.
    func askComfyQuit() {
        guard comfyBusy == nil else { return }
        comfyQuitQuestion = true
        questionTask?.cancel()
        questionTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { comfyQuitQuestion = false }
        }
    }

    /// PC가 꺼져 있을 때 원격 버튼을 누르면: 켜고 바로 접속할지 묻는다. 8초 동안 답이 없으면 사라진다.
    func askWakeConnect(_ d: Device) {
        guard busy[d.id] == nil else { return }
        powerQuestion[d.id] = nil
        wakeConnectQuestion = true
        questionTask?.cancel()
        questionTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { wakeConnectQuestion = false }
        }
    }

    func answerWakeConnect(_ d: Device, yes: Bool) {
        questionTask?.cancel()
        wakeConnectQuestion = false
        if yes { wakeAndConnect(d) }
    }

    func answerComfyQuit(yes: Bool) {
        questionTask?.cancel()
        comfyQuitQuestion = false
        if yes { comfyDo("quit") }
    }

    func answerPower(_ d: Device, yes: Bool) {
        questionTask?.cancel()
        guard let turnOn = powerQuestion.removeValue(forKey: d.id), yes else { return }
        if turnOn { wake(d) } else { run(.shutdown, on: d) }
    }

    // MARK: 켜기

    /// 켜기 신호를 보낸다. 성공하면 nil, 실패하면 안내 문구.
    /// 중계 공유기가 설정돼 있으면 공유기에 SSH로 접속해 그쪽 랜에서 신호를 보내고,
    /// 없으면 이 Mac이 있는 네트워크에 직접 뿌린다.
    func sendWake(_ d: Device) async -> String? {
        guard let mac = WoL.formatMAC(d.mac) else { return "MAC 주소 형식이 올바르지 않습니다" }
        let relay = d.wolRelay.trimmed
        if relay.isEmpty {
            if case .failure(let error) = WoL.broadcast(mac: mac) { return error.message }
            return nil
        }
        let result = await runSSH(key: keyPath, knownHosts: nil, user: "root", host: relay,
                                  command: "etherwake -i br-lan \(mac)")
        if result.status == 0 { return nil }
        let error = result.output
        if error.contains("Permission denied") {
            return "공유기(\(relay))가 이 Mac의 키를 모릅니다. 키를 한 번 등록해야 PC를 켤 수 있습니다."
        }
        if error.contains("timed out") || error.contains("refused") || error.contains("No route") {
            return "공유기(\(relay))에 연결할 수 없습니다. Tailscale이 켜져 있는지 확인하세요."
        }
        return "깨우기 신호 전송 실패: " + (error.lastLine ?? "알 수 없는 오류")
    }

    /// 켜기만: 신호를 보내고 PC가 켜질 때까지 진행 상황을 보여준다.
    func wake(_ d: Device) { powerOn(d, thenConnect: false) }

    /// 켜고, 켜지면 바로 화면 연결
    func wakeAndConnect(_ d: Device) { powerOn(d, thenConnect: true) }

    /// 켜기 신호를 보내고 PC가 켜질 때까지(최대 3분) 기다린다.
    /// 기다리는 동안 버튼 자리에 진행 상황을 보여주므로 눌렸는지 바로 알 수 있고, 두 번 눌리지도 않는다.
    func powerOn(_ d: Device, thenConnect: Bool) {
        guard WoL.parseMAC(d.mac) != nil else {
            show("MAC 주소가 없어서 켤 수 없습니다. 설정에서 입력해 주세요.", error: true)
            return
        }
        cancel(d)
        busy[d.id] = "켜기 신호 보내는 중…"
        powering[d.id] = true
        tasks[d.id] = Task {
            let start = Date()
            var lastWake = Date.distantPast
            while !Task.isCancelled {
                if await isUp(d) {
                    if Task.isCancelled { return }
                    misses[d.id] = 0
                    status[d.id] = .online
                    busy[d.id] = nil
                    // 켜진 것이 확인되면 바로 PC 모니터와 본체 불빛을 끈다
                    Task { await monitorOffQuietly(d); await lightsOffQuietly(d) }
                    if thenConnect { connect(d) } else { show("\(d.title)이(가) 켜졌습니다") }
                    return
                }
                let elapsed = Int(Date().timeIntervalSince(start))
                if elapsed > 180 {
                    show("\(d.title)이(가) 3분 안에 켜지지 않았습니다.", error: true)
                    break
                }
                // 신호는 10초마다 다시 보낸다. 이미 켜지는 중인 PC는 무시하므로 겹쳐도 문제없다.
                if Date().timeIntervalSince(lastWake) > 10 {
                    if let error = await sendWake(d) {
                        show(error, error: true)
                        break
                    }
                    if Task.isCancelled { return }
                    lastWake = Date()
                }
                busy[d.id] = "켜지는 중… \(elapsed)초"
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            if !Task.isCancelled { busy[d.id] = nil }
        }
    }

    // MARK: PC 명령 (SSH)

    /// - confirm: true면 종료·재시작 전에 확인 창을 띄운다 (메뉴 막대용).
    ///            메인 창에서는 길게 눌러야 실행되므로 확인 창 없이 부른다.
    func run(_ action: PCAction, on d: Device, confirm: Bool = false) {
        let user = d.username.trimmed
        guard !user.isEmpty else {
            show("PC 명령을 보내려면 설정에서 Windows 사용자 이름을 넣어 주세요.", error: true)
            return
        }
        guard FileManager.default.fileExists(atPath: keyPath) else {
            show("원격 센터용 SSH 키가 없습니다.", error: true)
            return
        }
        if confirm, action.needsConfirm {
            let alert = NSAlert()
            alert.messageText = "\(d.title)을(를) \(action.label)할까요?"
            alert.informativeText = "PC에서 저장하지 않은 작업은 사라집니다."
            alert.addButton(withTitle: action.label)
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        show("\(d.title)에 '\(action.label)' 보내는 중…")
        // PC를 내리는 명령은 보내는 순간부터 버튼을 잠근다 (답을 기다리는 사이에 다른 것이 눌리지 않게).
        if action.powersDown {
            guard busy[d.id] == nil else { return }
            busy[d.id] = "'\(action.label)' 보내는 중…"
        }
        let ticket = powerTicket[d.id, default: 0]
        enqueuePC { [weak self] in
            guard let self else { return }
            // 차례를 기다리는 사이에 "기다리기 중단"을 눌렀으면 보내지 않는다.
            if action.powersDown, powerTicket[d.id, default: 0] != ticket { return }
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: action.command)
            let error = result.output
            // ssh 자체가 실패하면 종료 코드가 255다 (연결 실패, 키 거부 등). 그때는 명령이 PC에 닿지 않은 것이다.
            // 절전은 PC가 잠들면서 연결이 끊겨 255가 나올 수 있으므로, 접속 오류의 말이 없을 때만 성공으로 본다.
            let neverConnected = ["Permission denied", "refused", "Could not resolve", "timed out",
                                  "No route", "Host key verification", "Connection closed by", "Connection reset"].contains { error.contains($0) }
            let sent = result.status == 0 || (action == .sleep && result.status == 255 && !neverConnected)
            let stillMine = powerTicket[d.id, default: 0] == ticket   // 그 사이에 중단을 누르지 않았는지
            if !sent, action.powersDown, stillMine { busy[d.id] = nil }
            if sent {
                show("\(d.title): '\(action.label)' 명령을 보냈습니다")
                if action.powersDown, stillMine { trackPower(d, restart: action == .restart) }
            } else if error.contains("Permission denied") {
                show("PC가 이 Mac의 키를 거부했습니다. PC 설정 스크립트를 실행했는지, 사용자 이름이 맞는지 확인하세요.", error: true)
            } else if error.contains("refused") || error.contains("timed out") {
                show("PC의 SSH에 연결할 수 없습니다. PC가 켜져 있는지, PC 설정 스크립트를 실행했는지 확인하세요.", error: true)
            } else {
                show("명령 실패: " + (error.lastLine ?? "알 수 없는 오류"), error: true)
            }
        }
    }

    /// 재시작·종료·절전을 보낸 뒤, PC가 내려갔다가 (재시작이면) 다시 올라올 때까지 버튼을 잠근다.
    /// 그동안 "켜고 연결"이 눌려 신호가 겹치는 일을 막는다.
    func trackPower(_ d: Device, restart: Bool) {
        tasks[d.id]?.cancel()
        busy[d.id] = restart ? "재시작하는 중…" : "끄는 중…"
        powering[d.id] = false
        tasks[d.id] = Task {
            // 1) 내려갈 때까지 (최대 90초)
            let down = Date()
            var wentDown = false
            var silent = 0   // 연달아 응답이 없던 횟수. 한 번은 네트워크가 잠깐 끊긴 것일 수 있어 두 번을 본다.
            while !Task.isCancelled, Date().timeIntervalSince(down) < 90 {
                silent = await isUp(d) ? 0 : silent + 1
                if silent >= 2 { wentDown = true; break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            if Task.isCancelled { return }
            guard wentDown else {
                // 명령은 받았지만 PC가 내려가지 않았다 (프로그램이 종료를 막고 있는 경우 등).
                busy[d.id] = nil
                show("\(d.title)이(가) \(restart ? "재시작되지" : "꺼지지") 않았습니다. PC에서 종료를 막는 프로그램이 있는지 확인해 주세요.", error: true)
                return
            }
            // 내려간 것을 직접 확인했으므로 기다리지 않고 바로 꺼짐으로 표시한다.
            misses[d.id] = Self.missesUntilOffline
            status[d.id] = .offline
            // 2) 재시작이면 다시 올라올 때까지 (최대 5분)
            if restart, !Task.isCancelled {
                busy[d.id] = "다시 켜지는 중…"
                powering[d.id] = true
                let up = Date()
                var cameBack = false
                while !Task.isCancelled, Date().timeIntervalSince(up) < 300 {
                    if await isUp(d) { cameBack = true; break }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
                if !Task.isCancelled, !cameBack {
                    show("\(d.title)이(가) 5분 안에 다시 켜지지 않았습니다.", error: true)
                }
            }
            if !Task.isCancelled {
                busy[d.id] = nil
                await refresh()
            }
        }
    }

    // MARK: 예약 절전

    /// minutes분 뒤에 PC가 절전(최대 절전)하도록 PC에 예약 작업을 등록한다.
    /// PC가 스스로 실행하므로 이 Mac을 끄거나 원격 센터를 닫아도 예약은 유지된다.
    func scheduleSleep(_ d: Device, minutes: Int) {
        sleepMenuOpen = false
        let script = """
        $a = New-ScheduledTaskAction -Execute 'shutdown.exe' -Argument '/h'
        $t = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(\(minutes))
        $p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
        Register-ScheduledTask -TaskName 'RemoteHubSleep' -Action $a -Trigger $t -Principal $p -Force | Out-Null
        """
        sendToPC(d, script: script) { [weak self] in
            self?.sleepAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
            self?.show("\(Self.durationText(minutes)) 뒤 절전하도록 예약했습니다")
        }
    }

    /// PC에 실제로 남아 있는 절전 예약을 읽어 와 화면의 표시를 맞춘다.
    /// 연결이 끊겼다 이어졌을 때, 앱을 다시 켰을 때 표시와 실제가 어긋나지 않게 한다. 답을 못 받으면 그대로 둔다.
    func reconcileSleep(_ d: Device) async {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        // 시각이 지난 예약은 PC에서도 지운다 (꺼져 있어서 실행되지 못한 것).
        // 예약이 없으면 0, 있으면 그 시각. 읽다가 오류가 나면 아무 줄도 내지 않아서 "없음"과 구별된다.
        let script = """
        $ErrorActionPreference = 'Stop'
        try {
          $at = 0
          $t = Get-ScheduledTask | Where-Object { $_.TaskName -eq 'RemoteHubSleep' }
          if ($t) {
            $when = [datetime]$t.Triggers[0].StartBoundary
            if ($when -gt (Get-Date)) { $at = [int64]($when.ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds }
            else { $t | Unregister-ScheduledTask -Confirm:$false }
          }
          "SLEEP|$at"
        } catch { }
        """
        let result = await runRemoteScript(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host, script: script, timeout: 20)
        guard result.status == 0,
              let line = result.output.split(whereSeparator: \.isNewline).map({ String($0).trimmed }).last(where: { $0.hasPrefix("SLEEP|") }),
              let epoch = TimeInterval(line.dropFirst(6)) else { return }
        sleepCheckAfter = nil   // 확실한 답을 받았다
        let onPC = epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil
        // 1분 넘게 다를 때만 고친다 (두 컴퓨터의 시계 차이로 숫자가 흔들리지 않게).
        if let onPC, let shown = sleepAt, abs(onPC.timeIntervalSince(shown)) < 60 { return }
        if onPC != sleepAt { sleepAt = onPC }
    }

    func cancelSleep(_ d: Device) {
        sleepMenuOpen = false
        let script = "Unregister-ScheduledTask -TaskName 'RemoteHubSleep' -Confirm:$false -ErrorAction SilentlyContinue"
        sendToPC(d, script: script) { [weak self] in
            self?.sleepAt = nil
            self?.show("절전 예약을 취소했습니다")
        }
    }

    static func durationText(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)분" : minutes % 60 == 0 ? "\(minutes / 60)시간" : "\(minutes / 60)시간 \(minutes % 60)분"
    }
}
