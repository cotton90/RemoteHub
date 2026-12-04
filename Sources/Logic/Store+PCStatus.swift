// PC 자체의 상태 받기: 화면 잠김, 본체 불빛, 모니터가 꺼졌는지
// ComfyBox와 상관없이, PC가 켜져 있는 동안 항상 받는다.

import SwiftUI

extension Store {
    /// PC가 켜져 있는 동안 상태용 SSH 연결을 하나 열어 둔다.
    /// PC에서는 작은 스크립트(status.ps1)가 값이 바뀔 때와 20초마다 한 줄씩 보내 준다.
    func syncPCStatus() {
        guard let d = devices.first, status[d.id] == .online,
              !d.username.trimmed.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            if pcStatusStream != nil { stopPCStatus() }
            return
        }
        guard pcStatusStream == nil, Date() >= pcStatusRetryAfter, let script = PCSetup.statusScript() else { return }
        pcStatusGeneration += 1
        let generation = pcStatusGeneration
        let arguments = sshArguments(key: keyPath, knownHosts: knownHostsPath, user: d.username.trimmed, host: d.host) + [remoteScriptCommand]
        pcStatusStream = LineStream(
            arguments: arguments, input: Data(script.utf8),
            onLine: { [weak self] line in
                let parts = line.trimmed.split(separator: "|").map(String.init)
                guard parts.count == 2, let value = Int(parts[1]) else { return }
                Task { @MainActor in
                    guard let self, self.pcStatusGeneration == generation else { return }
                    switch parts[0] {
                    case "SCREEN": self.receiveScreen(locked: value == 1)
                    case "LIGHTS": self.lightsDark = value == 1
                    case "DISPLAY": self.monitorOff = value == 0
                    default: break
                    }
                }
            },
            onEnd: { [weak self] in
                Task { @MainActor in
                    guard let self, self.pcStatusGeneration == generation, self.pcStatusStream != nil else { return }
                    self.stopPCStatus()
                    self.pcStatusRetryAfter = Date().addingTimeInterval(30)
                }
            })
        if pcStatusStream == nil { pcStatusRetryAfter = Date().addingTimeInterval(60) }
    }

    /// 연결을 닫고, 받아 둔 값을 "모름"으로 되돌린다.
    func stopPCStatus() {
        let stream = pcStatusStream
        pcStatusStream = nil
        pcStatusGeneration += 1   // 이미 오고 있던 줄이 지운 상태를 되살리지 않게 한다
        stream?.stop()
        screenLocked = nil
        monitorOff = nil
        screenWarning = false
        pcStatusRetryAfter = .distantPast
    }

    /// 잠겨 있다가(또는 모르다가) 열린 것을 알게 된 순간 한 번 "잠글까요?"를 묻는다. 다시 잠기면 질문도 거둔다.
    private func receiveScreen(locked: Bool) {
        if !locked, screenLocked != false { screenWarning = true }
        if locked { screenWarning = false }
        screenLocked = locked
    }
}
