import Foundation

/// PC가 보내 준 현재 상태 한 번
struct PCStats: Equatable {
    var cpu: Int            // CPU 사용률 %
    var ramUsedMB: Int
    var ramTotalMB: Int
    var bootedAt: Date?     // PC가 마지막으로 켜진 시각
    var at = Date()

    var ramPercent: Int { ramTotalMB > 0 ? Int((Double(ramUsedMB) / Double(ramTotalMB) * 100).rounded()) : 0 }

    /// `STAT|cpu|ramUsed|ramTotal||bootEpoch` 한 줄을 읽는다. 형식이 다르면 nil
    /// (다섯째 칸은 예전에 그래픽카드 값이 있던 자리다. 지금은 비어 있다.)
    init?(line: String) {
        let parts = line.trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, parts[0] == "STAT",
              let cpu = Int(parts[1]), let used = Int(parts[2]), let total = Int(parts[3]) else { return nil }
        self.cpu = cpu
        self.ramUsedMB = used
        self.ramTotalMB = total
        if parts.count >= 6, let epoch = TimeInterval(parts[5]), epoch > 0 {
            bootedAt = Date(timeIntervalSince1970: epoch)
        }
    }
}

/// 그래픽카드를 한 번 측정한 값.
/// 그래픽카드는 물어보는 것만으로 잠에서 깨어 팬이 돌기 때문에, 계속 받지 않고 "측정"을 누를 때만 읽는다.
struct GPUSample: Equatable {
    var usage: Int          // 사용률 %
    var temperature: Int    // 온도 °C
    var fan: Int?           // 팬 %
    var watts: Double?
    var at = Date()

    /// nvidia-smi가 낸 `사용률, 온도, 팬, 전력` 한 줄을 읽는다. 형식이 다르면 nil
    init?(line: String) {
        let g = line.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmed }
        guard g.count >= 4, let usage = Int(g[0]), let temperature = Int(g[1]) else { return nil }
        self.usage = usage
        self.temperature = temperature
        fan = Int(g[2])
        watts = Double(g[3])
    }
}

/// ComfyBox / ComfyUI의 생성 상태 한 번
struct ComfyState: Equatable {
    var serverUp: Bool        // ComfyUI가 켜져 있는지
    var running: Int          // 지금 생성 중인 작업 수
    var pending: Int          // 대기 중인 작업 수
    var elapsed: Int?         // 지금 작업이 시작된 뒤 지난 시간(초). 모르면 nil
    var lastFinished: Int     // 마지막으로 끝난 작업의 완료 시각 (PC 시계, 유닉스 초). 없으면 0
    var lastSeconds: Int      // 마지막 작업에 걸린 시간(초)
    var averageSeconds: Int   // 최근 작업들의 평균 소요 시간(초)
    var madeSinceStart = 0    // ComfyBox가 켜진 뒤 만든 결과 수
    var at = Date()

    var isGenerating: Bool { running > 0 }

    /// 평균 소요 시간에 비춰 본 진행 정도 (0~1). 알 수 없으면 nil
    var progress: Double? {
        guard isGenerating, let elapsed, averageSeconds > 0 else { return nil }
        return min(0.98, Double(elapsed) / Double(averageSeconds))
    }

    /// `COMFY|up|running|pending|now|started|lastFinished|lastSeconds|average` 한 줄을 읽는다.
    init?(line: String) {
        let p = line.trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count >= 9, p[0] == "COMFY", let up = Int(p[1]), let run = Int(p[2]), let pend = Int(p[3]),
              let now = Int(p[4]), let started = Int(p[5]), let last = Int(p[6]),
              let lastSec = Int(p[7]), let avg = Int(p[8]) else { return nil }
        serverUp = up == 1
        running = run
        pending = pend
        elapsed = started > 0 ? max(0, now - started) : nil
        lastFinished = last
        lastSeconds = lastSec
        averageSeconds = avg
        if p.count >= 10 { madeSinceStart = Int(p[9]) ?? 0 }
    }
}

/// ComfyBox 생성 탭의 워크플로우 하나 (ComfyBox가 직접 알려 준 것)
struct ComfyFlow: Identifiable, Equatable {
    var id: String            // ComfyBox가 붙인 id
    var name: String
    var averageSeconds: Int   // 한 번 만드는 데 걸린 평균 시간(초). 모르면 0
    var live: Bool            // ComfyUI에 탭이 열려 있어 지금 생성할 수 있는지
    var wanted: Int           // 아직 남은 생성 횟수
    var queued: Int           // 그중 ComfyUI 대기열에 들어가 있는 수
    var asked = 0             // 이번 묶음에서 요청한 수
    var got = 0               // 그중 만들어진 수
    var running = false       // 지금 이 워크플로우를 만들고 있는지
}

/// ComfyBox 자체의 상태 (ComfyBox에 물어서 받은 답)
struct ComfyBoxState: Equatable {
    var running: Bool         // ComfyBox가 PC에서 켜져 있는지
    var answered: Bool        // 켜져 있고 물음에 답했는지
    var comfyUI: String       // ComfyBox가 아는 ComfyUI 상태: idle, starting, running, stopping
    var flows: [ComfyFlow]
    var planUntil = 0         // 연속 생성이 끝나는 시각 (PC 시계, 유닉스 초). 연속 생성 중이 아니면 0
    var planMode = ""         // 연속 생성 방식: one(한 워크플로우만), each(차례로) 등
    var percent = 0           // 지금 만들고 있는 것의 진행률(%)
    var done = 0              // 이번 묶음에서 끝난 수
    var whenDone = ""         // 모두 끝나면 할 일: 비어 있음(그대로 둠), sleep(절전), shutdown(종료)

    /// 남은 생성이 하나라도 있는지
    var hasWork: Bool { flows.contains { $0.wanted > 0 || $0.queued > 0 } }

    /// `BOX|0 꺼짐, 1 답함, 2 켜졌지만 답 없음|ComfyUI 상태|워크플로우들|연속 생성 끝 시각|방식|진행률|끝난 수` 한 줄을 읽는다.
    /// 워크플로우 하나는 `id,이름,평균,열림,남은 횟수,대기,요청,완료,생성 중` (id와 이름은 base64). 이 줄이 아니면 nil.
    init?(line: String) {
        let p = line.trimmed.split(separator: "|", omittingEmptySubsequences: false)
        guard p.count >= 4, p[0] == "BOX" else { return nil }
        func plain(_ s: Substring) -> String? { Data(base64Encoded: String(s)).flatMap { String(data: $0, encoding: .utf8) } }
        running = p[1] != "0"
        answered = p[1] == "1"
        comfyUI = String(p[2])
        flows = p[3].split(separator: ";").compactMap { item in
            let f = item.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 6, let id = plain(f[0]), let name = plain(f[1]) else { return nil }
            var flow = ComfyFlow(id: id, name: name, averageSeconds: Int(f[2]) ?? 0, live: f[3] == "1",
                                 wanted: Int(f[4]) ?? 0, queued: Int(f[5]) ?? 0)
            if f.count >= 9 {
                flow.asked = Int(f[6]) ?? 0
                flow.got = Int(f[7]) ?? 0
                flow.running = f[8] == "1"
            }
            return flow
        }
        if p.count >= 8 {
            planUntil = Int(p[4]) ?? 0
            planMode = String(p[5])
            percent = Int(p[6]) ?? 0
            done = Int(p[7]) ?? 0
            if p.count >= 9 { whenDone = String(p[8]) }
        }
    }
}

/// 초를 "12:34" 또는 "1:02:03"으로
func clockText(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// PC에 SSH 연결 하나를 열어 두고, PC의 스크립트가 주기적으로 보내는 줄을 받는다.
/// 명령을 매번 새로 실행하지 않고 연결 하나를 유지하므로 PC에 주는 부담이 작다.
final class LineStream {
    private let process = Process()
    private let pipe = Pipe()
    private var buffer = Data()

    /// - input: 원격 명령의 표준 입력으로 넘길 내용 (실행할 스크립트)
    /// - onLine: 한 줄을 받을 때마다 (백그라운드 스레드에서) 불린다
    /// - onEnd: 연결이 끝나면 한 번 불린다
    init?(arguments: [String], input: Data, onLine: @escaping @Sendable (String) -> Void, onEnd: @escaping @Sendable () -> Void) {
        let inputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        process.standardInput = inputPipe
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.buffer.append(data)
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                let line = String(data: self.buffer[self.buffer.startIndex..<newline], encoding: .utf8) ?? ""
                self.buffer.removeSubrange(self.buffer.startIndex...newline)
                onLine(line)
            }
        }
        process.terminationHandler = { [pipe] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            onEnd()
        }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        inputPipe.fileHandleForWriting.write(input)
        try? inputPipe.fileHandleForWriting.close()
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }

    deinit { stop() }
}
