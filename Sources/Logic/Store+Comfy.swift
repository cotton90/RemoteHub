// ComfyBox 연동: 생성 상태 받기, 원격 화면 없이 요청 보내기

import SwiftUI

extension Store {
    // MARK: 상태 받기

    /// 바로가기에 넣어 둔 ComfyBox (없으면 nil)
    var comfyBoxApp: FavoriteApp? { devices.first?.apps.first { $0.isComfyBox } }

    /// ComfyBox가 바로가기에 있고 PC가 켜져 있는 동안, 생성 상태용 SSH 연결을 하나 열어 둔다.
    /// 창을 닫아 두어도 유지해서, 생성이 끝나면 알림을 보낼 수 있게 한다.
    func syncComfy() {
        guard let d = devices.first, let app = comfyBoxApp, status[d.id] == .online,
              !d.username.trimmed.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            if comfyStream != nil || comfy != nil {
                let stream = comfyStream
                comfyStream = nil
                comfyGeneration += 1   // 이미 오고 있던 줄이 지운 상태를 되살리지 않게 한다
                stream?.stop()
                comfy = nil
                comfyBox = nil
                screenLocked = nil
                screenWarning = false
                comfySeenFinished = nil
                comfyRetryAfter = .distantPast
            }
            return
        }
        guard comfyStream == nil, Date() >= comfyRetryAfter,
              let script = PCSetup.comfyScript(exePath: app.path.trimmed) else { return }
        comfyGeneration += 1
        let generation = comfyGeneration
        let arguments = sshArguments(key: keyPath, knownHosts: knownHostsPath, user: d.username.trimmed, host: d.host) + [remoteScriptCommand]
        comfyStream = LineStream(
            arguments: arguments, input: Data(script.utf8),
            onLine: { [weak self] line in
                if line.hasPrefix("SCREEN|") {
                    let locked = line.trimmed == "SCREEN|1"
                    Task { @MainActor in
                        guard let self, self.comfyGeneration == generation else { return }
                        // 잠겨 있다가(또는 모르다가) 열린 것을 알게 된 순간 한 번 묻는다. 다시 잠기면 질문도 거둔다.
                        if !locked, self.screenLocked != false { self.screenWarning = true }
                        if locked { self.screenWarning = false }
                        self.screenLocked = locked
                    }
                    return
                }
                if let box = ComfyBoxState(line: line) {
                    Task { @MainActor in
                        guard let self, self.comfyGeneration == generation else { return }
                        self.comfyBox = box
                    }
                    return
                }
                guard let value = ComfyState(line: line) else { return }
                Task { @MainActor in
                    guard let self, self.comfyGeneration == generation else { return }
                    self.receive(value)
                }
            },
            onEnd: { [weak self] in
                Task { @MainActor in
                    guard let self, self.comfyGeneration == generation, self.comfyStream != nil else { return }
                    self.comfyStream = nil
                    self.comfy = nil
                    self.comfyBox = nil
                    self.screenLocked = nil
                    self.screenWarning = false
                    self.comfyRetryAfter = Date().addingTimeInterval(30)
                }
            })
        if comfyStream == nil { comfyRetryAfter = Date().addingTimeInterval(60) }
    }

    // MARK: 요청 보내기

    /// ComfyBox에 요청 하나를 보낸다: start(ComfyUI 켜기), stop(끄기), adjust(횟수 늘리기·줄이기),
    /// planone·planeach(연속 생성), planstop, whendone(모두 끝나면 PC 끄기), stopall(전체 중단), quit(ComfyBox 종료).
    /// 실제로 켜고 생성하는 것은 ComfyBox라서, PC의 ComfyBox에 진행·결과·기록이 그대로 남는다.
    func comfyDo(_ action: String, flow: ComfyFlow? = nil, count: Int = 1) {
        guard comfyBusy == nil else { return }
        Task { await sendComfy(action, flow: flow, count: count) }
    }

    /// 요청을 보내고 답을 기다린다. 답에 딸려 온 ComfyBox 상태는 바로 반영한다.
    func sendComfy(_ action: String, flow: ComfyFlow?, count: Int) async {
        guard let d = devices.first, let app = comfyBoxApp,
              let script = PCSetup.comfyActionScript(action, count: count, exePath: app.path.trimmed, flow: flow?.id ?? "") else { return }
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        comfyBusy = action
        // 종료는 ComfyUI가 꺼지기를 기다리느라 PC 쪽에서 4분 가까이 걸릴 수 있다. 그보다 먼저 포기하지 않는다.
        let result = await runRemoteScript(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host, script: script,
                                           timeout: action == "quit" ? 270 : 60)
        comfyBusy = nil
        // PC는 줄 끝을 \r\n으로 보낸다. 이것은 Swift에서 글자 하나라서 "\n"으로는 나뉘지 않는다.
        let lines = result.output.split(whereSeparator: \.isNewline).map { String($0).trimmed }
        let answer = lines.last { $0.hasPrefix("OK") || $0.hasPrefix("ERR") } ?? ""
        let ok = answer.hasPrefix("OK")
        if let box = lines.compactMap({ ComfyBoxState(line: $0) }).last { comfyBox = box }
        if action == "quit", ok { comfyBox = ComfyBoxState(line: "BOX|0||") }
        // 횟수 조절과 끝나면 끄기는 잘 됐으면 조용히 넘어간다 (화면이 바로 바뀌므로).
        if ok, action == "adjust" || action == "whendone" { return }
        var message = Self.comfyMessage(action: action, answer: answer, count: count)
        if answer.isEmpty {
            // 답이 아예 없을 때: ssh가 남긴 마지막 말과 종료 코드를 붙여 이유를 알 수 있게 한다.
            let reason = lines.last { !$0.isEmpty && !$0.hasPrefix("BOX|") && !$0.hasPrefix("**") }
            message += " (" + (reason.map { String($0.prefix(80)) } ?? "응답 없음") + ", 코드 \(result.status))"
        }
        show(message, error: !ok)
    }

    /// 숫자를 고치는 동안에는 창의 누름을 지켜보다가, 글자 칸 밖을 누르면 고치기를 그만둔다 (바꾸지 않고).
    func syncEditMonitor() {
        if comfyEditingFlow != nil, editMonitor == nil {
            editMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                let hit = event.window?.contentView?.hitTest(event.locationInWindow)
                if !(hit is NSTextView), !(hit is NSTextField) {
                    MainActor.assumeIsolated { self?.comfyEditingFlow = nil }
                }
                return event
            }
        } else if comfyEditingFlow == nil, let monitor = editMonitor {
            NSEvent.removeMonitor(monitor)
            editMonitor = nil
        }
    }

    /// 화면에 보여줄 남은 횟수: 보내는 중이면 끝났을 때의 값, 거기에 아직 안 보낸 누름을 더한다.
    func shownRuns(_ flow: ComfyFlow) -> Int {
        (comfyInFlight[flow.id] ?? flow.wanted) + (comfyPending[flow.id] ?? 0)
    }

    /// 워크플로우의 남은 횟수를 늘리거나 줄인다 (ComfyBox 생성 탭의 − / + 와 같다).
    /// 여러 번 빠르게 눌러도 한 번에 모아 보낸다.
    func adjustRuns(_ flow: ComfyFlow, by delta: Int) {
        let target = shownRuns(flow) + delta
        guard delta != 0, target >= 0, target <= 99 else { return }
        comfyPending[flow.id, default: 0] += delta
        adjustSeq += 1
        let seq = adjustSeq
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if seq == adjustSeq { await flushAdjust() }   // 그 사이에 또 눌렀으면 그쪽이 보낸다
        }
    }

    /// 남은 횟수를 직접 정한다 (숫자를 두 번 눌러 써넣었을 때).
    func setRuns(_ flow: ComfyFlow, to value: Int) {
        adjustRuns(flow, by: max(0, min(99, value)) - shownRuns(flow))
    }

    func flushAdjust() async {
        guard !adjustFlushing else { return }   // 보내는 중이면 끝나고 나서 남은 것을 이어서 보낸다
        adjustFlushing = true
        defer { adjustFlushing = false }
        while comfyPending.contains(where: { $0.value != 0 }) {
            while comfyBusy != nil { try? await Task.sleep(nanoseconds: 150_000_000) }
            let pending = comfyPending.filter { $0.value != 0 }
            comfyPending = [:]
            let flows = comfyBox?.flows ?? []
            for (id, change) in pending {
                if let flow = flows.first(where: { $0.id == id }) { comfyInFlight[id] = flow.wanted + change }
            }
            for (id, change) in pending {
                if let flow = flows.first(where: { $0.id == id }) {
                    await sendComfy("adjust", flow: flow, count: change)
                }
                comfyInFlight[id] = nil
            }
        }
    }

    /// 연속 생성을 시작한다: 정한 시간 동안 한 워크플로우만, 또는 열린 워크플로우를 차례로.
    func startPlan(minutes: Int) {
        planMenuOpen = false
        let target = comfyBox?.flows.first { $0.id == planTarget && $0.live }
        comfyDo(target == nil ? "planeach" : "planone", flow: target, count: minutes)
    }

    static func comfyMessage(action: String, answer: String, count: Int) -> String {
        if answer.hasPrefix("OK") {
            switch action {
            case "start": return "ComfyBox가 ComfyUI를 켜는 중입니다"
            case "stop": return "ComfyBox가 ComfyUI를 끄는 중입니다"
            case "planone", "planeach": return "연속 생성을 시작했습니다"
            case "planstop": return "연속 생성을 멈췄습니다. 만들고 있는 것은 끝까지 만듭니다."
            case "stopall": return "전체 중단했습니다"
            case "quit": return "ComfyBox를 종료했습니다"
            default: return "완료"
            }
        }
        if answer.contains("plan running") { return "이미 연속 생성 중입니다" }
        if answer.contains("no workflow") { return "ComfyUI에 열린 워크플로우 탭이 없습니다" }
        if answer.contains("not running") { return "ComfyBox가 꺼져 있습니다. ComfyUI 켜기를 누르면 함께 켜집니다." }
        if answer.contains("did not stop") { return "ComfyUI가 꺼지지 않아 ComfyBox를 종료하지 못했습니다" }
        if answer.contains("did not close") { return "ComfyBox가 닫히지 않았습니다. PC에서 확인해 주세요." }
        if answer.contains("did not answer") { return "ComfyBox가 응답하지 않습니다" }
        if answer.contains("busy") { return "ComfyBox가 다른 작업 중입니다. 잠시 뒤 다시 눌러 주세요." }
        if answer.contains("tab closed") { return "ComfyUI에 이 워크플로우 탭이 열려 있지 않습니다" }
        if answer.contains("comfyui off") { return "ComfyUI가 꺼져 있습니다. 먼저 켜 주세요." }
        return answer.isEmpty ? "PC에 명령을 보내지 못했습니다" : "실패: " + answer.dropFirst(4)
    }

    /// 새 상태를 받아 화면에 반영하고, 작업이 새로 끝났으면 알림을 보낸다.
    func receive(_ value: ComfyState) {
        comfy = value
        guard let seen = comfySeenFinished else {
            comfySeenFinished = value.lastFinished   // 처음 받은 값은 기준으로만 삼는다 (예전 작업을 알리지 않도록)
            return
        }
        guard value.lastFinished > seen else { return }
        comfySeenFinished = value.lastFinished
        let left = value.running + value.pending
        notify(title: left > 0 ? "ComfyBox 생성 완료" : "ComfyBox 생성이 모두 끝났습니다",
               body: "\(clockText(value.lastSeconds)) 걸렸습니다" + (left > 0 ? " · 남은 작업 \(left)개" : ""))
    }
}
