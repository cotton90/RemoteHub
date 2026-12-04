// PC 상태: CPU·램은 패널을 연 동안 받아 오고, 그래픽카드는 누를 때만 잰다

import SwiftUI

extension Store {
    // MARK: PC 상태

    /// 창이 보이고, 상태 패널을 펼쳤고, PC가 켜져 있는 동안만 상태용 SSH 연결을 하나 열어 둔다.
    /// PC에서는 작은 스크립트가 3초마다 한 줄씩 보내 주고, 연결이 끊기면 그 스크립트도 끝난다.
    func syncStats() {
        guard let d = devices.first, windowVisible, showStats, status[d.id] == .online,
              !d.username.trimmed.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            stopStats()
            return
        }
        guard statsStream == nil, Date() >= statsRetryAfter, let script = PCSetup.statsScript() else { return }
        statsGeneration += 1
        let generation = statsGeneration
        let id = d.id
        let arguments = sshArguments(key: keyPath, knownHosts: knownHostsPath, user: d.username.trimmed, host: d.host) + [remoteScriptCommand]
        statsStream = LineStream(
            arguments: arguments, input: Data(script.utf8),
            onLine: { [weak self] line in
                guard let value = PCStats(line: line) else { return }
                Task { @MainActor in
                    guard let self, self.statsGeneration == generation else { return }
                    self.stats[id] = value
                    self.statsFailures = 0
                    self.statsUnavailable = false
                }
            },
            onEnd: { [weak self] in
                Task { @MainActor in
                    // 스스로 끊긴 경우(PC가 꺼짐, SSH 미설정 등): 잠시 뒤에 다시 시도한다.
                    guard let self, self.statsGeneration == generation, self.statsStream != nil else { return }
                    // 계속 실패하면 PC에 부담을 주지 않게 간격을 40초 → 80초 → … 최대 5분으로 늘린다.
                    let gotData = !self.stats.isEmpty
                    self.statsFailures = gotData ? 0 : min(self.statsFailures + 1, 5)
                    self.statsUnavailable = self.statsFailures >= 2
                    self.statsStream = nil
                    self.stats.removeAll()
                    self.statsRetryAfter = Date().addingTimeInterval(min(300, 20 * pow(2, Double(self.statsFailures))))
                }
            })
        if statsStream == nil { statsRetryAfter = Date().addingTimeInterval(30) }
    }

    /// 그래픽카드를 한 번 측정한다 (패널의 "측정" 버튼).
    /// 측정하면 잠들어 있던 그래픽카드가 깨어 팬이 잠깐 돌 수 있어서, 저절로는 하지 않는다.
    func measureGPU() {
        guard !gpuMeasuring, let d = devices.first, status[d.id] == .online else { return }
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            show("PC 명령을 보내려면 설정에서 Windows 사용자 이름을 넣어 주세요.", error: true)
            return
        }
        gpuMeasuring = true
        Task {
            let arguments = sshArguments(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host)
                + ["nvidia-smi --query-gpu=utilization.gpu,temperature.gpu,fan.speed,power.draw --format=csv,noheader,nounits"]
            let result = await runProcess("/usr/bin/ssh", arguments, capture: .stdout, timeout: 20)
            gpuMeasuring = false
            guard devices.first?.id == d.id, status[d.id] == .online else { return }   // 그 사이에 꺼졌으면 버린다
            if result.status == 0, let sample = result.output.split(whereSeparator: \.isNewline).compactMap({ GPUSample(line: String($0)) }).first {
                gpuSample = sample
            } else {
                show("그래픽카드를 측정하지 못했습니다. (NVIDIA 그래픽카드가 아니거나 PC에 연결할 수 없습니다)", error: true)
            }
        }
    }

    func stopStats() {
        guard statsStream != nil || !stats.isEmpty else { return }
        let stream = statsStream
        statsStream = nil
        statsGeneration += 1   // 이미 오고 있던 줄이 지운 상태를 되살리지 않게 한다
        stream?.stop()
        stats.removeAll()
        statsUnavailable = false
        statsFailures = 0
        statsRetryAfter = .distantPast
    }
}
