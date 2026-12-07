// NAS: 켜져 있는지 확인하기(ping)와 켜기(공유기에 SSH로 접속해 켜기 신호를 보내게 한다)
// 비밀번호는 쓰지 않는다. 원격 센터의 SSH 키가 공유기에 등록되어 있어야 한다.
// 끄기는 하지 않는다: NAS의 SSH를 늘 열어 두어야 해서, 끄는 것은 NAS 쪽(UGOS)에 맡긴다.

import SwiftUI

extension Store {
    // MARK: 상태 확인

    /// NAS의 주소들에 ping을 보내 본다. 하나라도 응답하면 켜진 것이다.
    /// 켜져 있던 NAS가 한 번 응답하지 않은 것은 (신호가 잠깐 끊긴 것일 수 있어) 꺼진 것으로 치지 않는다.
    func refreshNAS() async {
        guard !nasChecking, !nas.hosts.isEmpty else { return }
        nasChecking = true
        defer { nasChecking = false }
        let up = await Self.anyAnswers(nas.hosts)
        nasMisses = up ? 0 : nasMisses + 1
        nasReach = up || (nasReach == .online && nasMisses < 2) ? .online : .offline
        // 그 사이에 켜졌으면 "켤까요?"는 거둔다.
        if nasReach == .online { nasQuestion = false }
    }

    /// 주소들에 동시에 ping을 한 번씩 보내고, 하나라도 응답했는지 알려 준다.
    private static func anyAnswers(_ hosts: [String]) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for host in hosts {
                group.addTask {
                    await runProcess("/sbin/ping", ["-c", "1", "-W", "1500", host], capture: .stdout, timeout: 4).status == 0
                }
            }
            var any = false
            for await answered in group where answered { any = true }
            return any
        }
    }

    // MARK: 켜기

    /// 서랍의 "켜기"를 눌렀을 때: 모니터 아래에 "NAS를 켤까요?"를 띄운다. 8초 동안 답이 없으면 사라진다.
    func askNASWake() {
        guard nasBusy == nil else { return }
        nasQuestion = true
        nasQuestionTask?.cancel()
        nasQuestionTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { nasQuestion = false }
        }
    }

    func answerNASWake(yes: Bool) {
        nasQuestionTask?.cancel()
        nasQuestion = false
        if yes { wakeNAS() }
    }

    /// 공유기에 켜기 신호를 부탁하고, 2분 동안 5초마다 NAS가 켜졌는지 확인해 보여 준다.
    func wakeNAS() {
        guard nasBusy == nil else { return }
        guard let mac = WoL.formatMAC(nas.mac) else {
            show("NAS의 MAC 주소가 올바르지 않습니다. 설정에서 확인해 주세요.", error: true)
            return
        }
        nasQuestion = false
        nasBusy = "NAS 켜기 신호 보내는 중…"
        nasTask = Task {
            defer { nasBusy = nil }
            if let error = await sendNASWake(mac: mac) {
                show(error, error: true)
                return
            }
            let start = Date()
            while !Task.isCancelled {
                let elapsed = Int(Date().timeIntervalSince(start))
                if await Self.anyAnswers(nas.hosts) {
                    nasMisses = 0
                    nasReach = .online
                    show("NAS가 켜졌습니다 (\(elapsed)초)")
                    return
                }
                if elapsed >= 120 {
                    show("NAS가 2분 안에 켜지지 않았습니다. 더 걸릴 수도 있어 상태는 계속 확인합니다.", error: true)
                    return
                }
                nasBusy = "NAS 켜지는 중… \(elapsed)초"
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    /// 공유기에 SSH로 접속해 그쪽 랜에서 켜기 신호를 보내게 한다. 성공하면 nil, 실패하면 안내 문구.
    /// Tailscale 주소가 안 되면 집 안 주소로 한 번 더 해 본다.
    private func sendNASWake(mac: String) async -> String? {
        guard FileManager.default.fileExists(atPath: keyPath) else { return "원격 센터용 SSH 키가 없습니다." }
        guard !nas.relays.isEmpty else { return "켜기 신호를 보낼 공유기 주소가 없습니다. 설정에서 넣어 주세요." }
        var lastError = ""
        for relay in nas.relays {
            let result = await runSSH(key: keyPath, knownHosts: nil, user: "root", host: relay,
                                      command: "etherwake -i br-lan \(mac)")
            if result.status == 0 { return nil }
            lastError = result.output
        }
        if lastError.contains("Permission denied") {
            return "공유기가 이 Mac의 키를 모릅니다. 키를 공유기에 한 번 등록해야 NAS를 켤 수 있습니다."
        }
        if lastError.contains("timed out") || lastError.contains("refused") || lastError.contains("No route") {
            return "공유기에 연결할 수 없습니다. Tailscale이 켜져 있는지 확인하세요."
        }
        return "NAS 켜기 신호 전송 실패: " + (lastError.lastLine ?? "알 수 없는 오류")
    }
}
