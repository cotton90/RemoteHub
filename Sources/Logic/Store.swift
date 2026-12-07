// 앱의 중심: 화면이 보여 주는 상태를 모두 갖고 있고, 5초마다 PC 상태를 확인한다.
// 기능별 동작은 같은 폴더의 Store+….swift 파일들에 나뉘어 있다.

import SwiftUI
import UserNotifications
import ServiceManagement

@MainActor
final class Store: ObservableObject {

    // MARK: PC와 연결 상태

    @Published var devices: [Device] = [] { didSet { save() } }
    @Published var status: [UUID: Reach] = [:]      // PC가 켜져 있는지
    @Published var connected: [UUID: Bool] = [:]    // 원격 화면이 열려 있는지
    @Published var latencyMs: [UUID: Double] = [:]  // PC까지의 응답 속도
    @Published var route: String?                   // Tailscale 경로: 직접 연결 / 중계 서버 경유
    /// PC가 연달아 응답하지 않은 횟수. 이만큼 쌓여야 꺼진 것으로 본다 (5초 간격이므로 약 15초).
    var misses: [UUID: Int] = [:]
    static let missesUntilOffline = 3
    var refreshCount = 0
    /// 상태 확인이 겹쳐 돌지 않게 한다.
    var refreshing = false

    // MARK: 진행 중인 작업과 안내 문구

    /// 진행 중인 작업의 안내 문구. 있는 동안 버튼을 잠근다.
    @Published var busy: [UUID: String] = [:] {
        didSet {
            // 시작한 시각을 적어 둔다 (오래 걸리면 중단 버튼을 보여주기 위해).
            for id in busy.keys where busySince[id] == nil { busySince[id] = Date() }
            for id in busySince.keys where busy[id] == nil { busySince[id] = nil; powering[id] = nil }
        }
    }
    var busySince: [UUID: Date] = [:]
    var tasks: [UUID: Task<Void, Never>] = [:]
    /// 모니터 아래에 잠깐 뜨는 한 줄 안내, 창 맨 아래에 뜨는 오류
    @Published var hint: String?
    @Published var toast: String?
    var hintTask: Task<Void, Never>?
    var toastTask: Task<Void, Never>?
    /// PC에 보내는 명령을 한 줄로 세운다. 겹쳐 보내면 PC의 예약 작업이 서로 덮어쓴다.
    var pcQueue: Task<Void, Never>?

    // MARK: 전원

    /// 전원이 바뀌는 중인지 (아이콘 애니메이션용). true = 켜지는 중, false = 꺼지는 중
    @Published var powering: [UUID: Bool] = [:]
    /// 모니터 아래의 질문: true = "켤까요?", false = "끌까요?"
    @Published var powerQuestion: [UUID: Bool] = [:]
    /// "켜고 바로 원격 접속할까요?"를 띄우고 있는지
    @Published var wakeConnectQuestion = false
    var questionTask: Task<Void, Never>?
    /// 전원 명령의 번호. "기다리기 중단"을 누르면 바뀌어, 아직 보내지 않은 명령은 버려진다.
    var powerTicket: [UUID: Int] = [:]

    // MARK: 예약 절전

    @Published var sleepAt: Date? = (UserDefaults.standard.object(forKey: "sleepAt") as? Date).flatMap { $0 > Date() ? $0 : nil } {
        didSet { UserDefaults.standard.set(sleepAt, forKey: "sleepAt") }
    }
    @Published var sleepMenuOpen = false
    /// PC에 남은 예약을 다음에 다시 확인할 때 (nil이면 이미 확인했다)
    var sleepCheckAfter: Date? = .distantPast

    // MARK: 원격 화면 창

    /// PC 화면 창의 자리. 모니터 배치(외장 모니터를 꽂았는지)마다 따로 기억한다.
    var savedFrames: [String: String] = UserDefaults.standard.dictionary(forKey: "sessionFrames") as? [String: String] ?? [:]
    var placingWindow = false

    // MARK: 오른쪽 패널 (PC 상태와 도구)

    /// 패널을 펼쳤는지. 펼쳐 둔 동안, PC가 켜져 있으면 CPU·램 상태를 받아 온다.
    @Published var showStats = false { didSet { syncStats() } }
    @Published var autoOpenStats = UserDefaults.standard.bool(forKey: "autoOpenStats") {
        didSet { UserDefaults.standard.set(autoOpenStats, forKey: "autoOpenStats") }
    }
    @Published var stats: [UUID: PCStats] = [:]
    @Published var statsUnavailable = false
    var statsStream: LineStream?
    var statsGeneration = 0
    var statsRetryAfter = Date.distantPast
    var statsFailures = 0
    /// 그래픽카드는 "측정"을 눌렀을 때만 읽는다 (읽는 것만으로 팬이 돈다).
    @Published var gpuSample: GPUSample?
    @Published var gpuMeasuring = false
    /// 본체 불빛이 꺼져 있는지. PC가 알려 주는 값을 따른다 (Store+PCStatus)
    @Published var lightsDark = false
    @Published var lightsBusy = false
    @Published var diagnosisOpen = false
    @Published var logOpen = false
    /// 메인 창이 보이는지. 닫혀 있으면 PC 상태를 받아 오지 않는다.
    var windowVisible = false {
        didSet {
            guard windowVisible != oldValue else { return }
            syncStats()
            if !windowVisible, lockOnClose { lockNow() }
        }
    }

    // MARK: Tailscale

    /// 이 Mac의 Tailscale이 꺼져 있는지. 꺼져 있으면 PC가 켜져 있어도 "꺼짐"으로 보인다.
    @Published var tailscaleOff = false

    // NAS (동작은 Store+NAS.swift)
    @Published var nas = NASConfig.load() { didSet { nas.save() } }
    @Published var nasReach: Reach = .unknown    // NAS가 켜져 있는지
    @Published var nasBusy: String?              // 켜는 중일 때의 안내 문구
    @Published var nasQuestion = false           // 모니터 아래의 질문: "NAS를 켤까요?"
    var nasMisses = 0
    var nasChecking = false
    var nasTask: Task<Void, Never>?
    var nasQuestionTask: Task<Void, Never>?      // NAS 질문만의 타이머 (PC 질문의 타이머와 서로 끄지 않게 따로 둔다)
    /// 새로 들어온, 아직 "확인"을 누르지 않은 기기들
    @Published var newDevices: [TailnetDevice] = []
    /// 확인을 마친 기기의 ID (nil = 아직 한 번도 살펴보지 않았다)
    var knownDevices: Set<String>? = (UserDefaults.standard.array(forKey: "knownTailscaleDevices") as? [String]).map(Set.init)
    var announcedDevices: Set<String> = []

    // MARK: 바로가기와 PC 화면 잠금

    @Published var editingApp: FavoriteApp?
    /// 지우려는 바로가기 (앱 잠금 비밀번호를 확인받는 중)
    @Published var deleteTarget: FavoriteApp?
    @Published var deleteInput = ""
    @Published var deleteWrong = false
    /// PC 앞의 화면이 잠겨 있는지. 아직 모르면 nil
    @Published var screenLocked: Bool?
    @Published var lockingPC = false
    /// PC의 모니터가 꺼져 있는지. 아직 모르면 nil
    @Published var monitorOff: Bool?
    /// "PC 화면이 열려 있습니다. 잠글까요?"를 띄우고 있는지
    @Published var screenWarning = false

    // MARK: 설정과 앱 잠금

    @Published var editing: Device?
    @Published var hideFromDock = UserDefaults.standard.bool(forKey: "hideFromDock") {
        didSet {
            UserDefaults.standard.set(hideFromDock, forKey: "hideFromDock")
            applyDockVisibility()
        }
    }
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// 비밀번호가 정해져 있는지, 지금 잠겨 있는지
    @Published var hasLock = UserDefaults.standard.string(forKey: "lockHash") != nil
    @Published var locked = UserDefaults.standard.string(forKey: "lockHash") != nil
    @Published var lockInput = ""
    @Published var lockWrong = false
    /// 설정에서 새로 정하려고 치고 있는 비밀번호 두 칸과 안내
    @Published var lockNew = ""
    @Published var lockConfirm = ""
    @Published var lockNote = ""
    /// 이 시간(분) 동안 앱을 만지지 않으면 잠근다. 0이면 잠그지 않는다.
    @Published var autoLockMinutes = UserDefaults.standard.integer(forKey: "autoLockMinutes") {
        didSet { UserDefaults.standard.set(autoLockMinutes, forKey: "autoLockMinutes") }
    }
    @Published var lockOnClose = UserDefaults.standard.bool(forKey: "lockOnClose") {
        didSet { UserDefaults.standard.set(lockOnClose, forKey: "lockOnClose") }
    }
    var lastActivity = Date()
    var activityMonitor: Any?

    /// PC 상태(잠김·불빛·모니터)를 받는 연결. Store+PCStatus 참고
    var pcStatusStream: LineStream?
    var pcStatusGeneration = 0
    var pcStatusRetryAfter = Date.distantPast

    // MARK: ComfyBox

    @Published var comfy: ComfyState?         // 생성 상태
    @Published var comfyBox: ComfyBoxState?   // ComfyBox 자체의 상태와 워크플로우
    var comfyBoxRunning: Bool { comfyBox?.running == true }
    @Published var comfyBoxExpanded = true
    @Published var comfyQuitQuestion = false
    var comfyStream: LineStream?
    var comfyGeneration = 0
    var comfyRetryAfter = Date.distantPast
    /// 알림을 이미 보낸 마지막 완료 시각
    var comfySeenFinished: Int?
    /// 지금 보내고 있는 요청 (보내는 동안 버튼을 잠근다)
    @Published var comfyBusy: String?
    /// − / + 를 눌렀지만 아직 보내지 않은 횟수 (워크플로우 id별). 잠깐 모았다가 한 번에 보낸다.
    @Published var comfyPending: [String: Int] = [:]
    /// 보내는 중인 조절이 끝났을 때의 값. 답이 올 때까지 이 값을 보여 줘서 숫자가 되돌아갔다 오지 않게 한다.
    @Published var comfyInFlight: [String: Int] = [:]
    var adjustSeq = 0
    var adjustFlushing = false
    /// 숫자를 직접 고치고 있는 워크플로우와 그 글자
    @Published var comfyEditingFlow: String? { didSet { syncEditMonitor() } }
    @Published var comfyEditingText = ""
    var editMonitor: Any?
    /// 연속 생성을 고르는 작은 창과 거기서 고른 대상
    @Published var planMenuOpen = false
    @Published var planTarget = ""

    // MARK: 파일 위치 (~/Library/Application Support/RemoteHub)

    let dir = AppPaths.dir
    var devicesFile: URL { dir.appendingPathComponent("devices.json") }
    var keyPath: String { AppPaths.keyPath }
    var knownHostsPath: String { AppPaths.knownHostsPath }

    // MARK: 시작

    init() {
        if let data = try? Data(contentsOf: devicesFile) {
            if let list = try? JSONDecoder().decode([Device].self, from: data) {
                devices = list
            } else if !data.isEmpty {
                // 설정 파일을 읽지 못했다. 새로 저장하며 덮어쓰기 전에 옆에 남겨 둔다.
                try? data.write(to: dir.appendingPathComponent("devices.broken.json"), options: .atomic)
                ActivityLog.shared.add("설정 파일을 읽지 못해 처음 상태로 시작했습니다. 예전 파일은 devices.broken.json으로 남겨 두었습니다.", isError: true)
            }
        }
        // 예전에는 창 자리를 하나만 기억했다. 그 값을 지금 모니터 배치의 자리로 옮긴다.
        if savedFrames.isEmpty, let text = UserDefaults.standard.string(forKey: "sessionFrame") {
            rememberFrame(NSRectFromString(text))
            UserDefaults.standard.removeObject(forKey: "sessionFrame")
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if hideFromDock { DispatchQueue.main.async { [weak self] in self?.applyDockVisibility() } }
        // 앱 안에서 누르거나 치면 "만진 때"를 새로 적는다 (자동 잠금용).
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.lastActivity = Date() }
            return event
        }
        // 지난번에 비정상 종료돼 주인 없이 남은 SSH 연결을 정리하고, 정상 종료 때는 열어 둔 연결을 닫는다.
        Task.detached { _ = await runProcess("/usr/bin/pkill", ["-P", "1", "-f", "RemoteHub/id_ed25519"], capture: .stdout, timeout: 5) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeStreams() }
        }
        // 앱이 떠 있는 동안 5초마다 상태를 확인한다.
        Task { [weak self] in
            while let self {
                await self.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(devices) {
            try? data.write(to: devicesFile, options: .atomic)
        }
    }

    // MARK: 안내 문구

    /// 안내는 모니터 아래에 잠깐, 오류는 창 맨 아래에 조금 더 오래 보여준다. 둘 다 "최근 기록"에 남는다.
    func show(_ message: String, error: Bool = false) {
        ActivityLog.shared.add(message, isError: error)
        guard error else { return showHint(message) }
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    func showHint(_ message: String) {
        hint = message
        hintTask?.cancel()
        hintTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { hint = nil }
        }
    }

    /// 진행 중인 작업이 seconds초 넘게 이어지고 있는지
    func isStuck(_ d: Device, after seconds: TimeInterval = 30) -> Bool {
        busySince[d.id].map { Date().timeIntervalSince($0) > seconds } ?? false
    }

    // MARK: 상태 확인 (5초마다)

    func isUp(_ d: Device) async -> Bool {
        await connectTime(host: d.host, port: d.port) != nil
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        // 자동 잠금: 정한 시간 동안 앱을 만지지 않았으면 잠근다.
        if hasLock, !locked, autoLockMinutes > 0, Date().timeIntervalSince(lastActivity) >= Double(autoLockMinutes * 60) {
            lockNow()
        }
        for d in devices {
            let wasOnline = status[d.id] == .online
            let connect = await connectTime(host: d.host, port: d.port)
            // 켜져 있던 PC가 한두 번 응답하지 않은 것은 (와이파이가 잠깐 끊긴 것일 수 있으므로) 꺼진 것으로 치지 않는다.
            misses[d.id] = connect != nil ? 0 : (misses[d.id] ?? 0) + 1
            let isOnline = connect != nil || (wasOnline && (misses[d.id] ?? 0) < Self.missesUntilOffline)
            status[d.id] = isOnline ? .online : .offline
            if connect != nil || !isOnline { latencyMs[d.id] = connect }
            // 연결 경로는 상태 패널을 펼쳤을 때만, 15초에 한 번 확인한다.
            if isOnline, showStats, refreshCount % 3 == 0 { route = await tailscaleRoute(to: d.host) }
            if !isOnline { route = nil; lightsDark = false }
            // PC가 안 보일 때는 이 Mac의 Tailscale이 꺼져 있어서인지 확인한다.
            if isOnline { tailscaleOff = false } else if let running = await tailscaleIsRunning() { tailscaleOff = !running }
            // 예약 절전: 시각이 지났으면 지운다. PC가 안 보인다고 지우지는 않는다
            // (예약은 PC에 남아 있으므로, 표시와 취소 버튼이 사라지면 안 된다).
            if let at = sleepAt, at < Date() { sleepAt = nil }
            // PC에 실제로 남아 있는 예약을 읽어 와 맞춘다: 켜진 것을 알게 됐을 때 한 번, 못 읽었으면 1분 뒤에 다시.
            if !isOnline { sleepCheckAfter = .distantPast }
            if isOnline, let after = sleepCheckAfter, Date() >= after {
                sleepCheckAfter = Date().addingTimeInterval(60)
                enqueuePC { [weak self] in await self?.reconcileSleep(d) }
            }
            // 켜지는 순간 패널을 (설정에 따라) 펼친다. 꺼져도 접지 않는다 (연결 진단은 꺼져 있을 때 더 필요하다).
            if isOnline, !wasOnline, autoOpenStats { showStats = true }
            if !isOnline { gpuSample = nil }

            let wasConnected = connected[d.id] == true
            let isConnected = WindowsApp.isConnected(to: d.host)
            connected[d.id] = isConnected
            guard busy[d.id] == nil else { continue }
            // 연결돼 있다가 끊겼으면(창을 직접 닫은 경우 포함) Windows App도 내린다.
            if wasConnected, !isConnected { WindowsApp.quitIfIdle() }
            // PC 화면 창의 위치·크기를 기억해 두었다가 다음 연결 때 되살린다.
            if isConnected, !placingWindow, let frame = WindowsApp.desktopFrame(of: d.host) { rememberFrame(frame) }
        }
        // Tailscale에 새 기기가 들어왔는지는 10초에 한 번 확인한다 (이 Mac의 Tailscale에 묻는 것이라 가볍다).
        if refreshCount % 2 == 0 { await checkNewDevices() }
        refreshCount += 1
        // NAS는 PC 확인을 늦추지 않게 따로, 10초에 한 번 확인한다 (ping 한 번이라 NAS의 디스크는 건드리지 않는다).
        if refreshCount % 2 == 1 || nasReach == .unknown { Task { await refreshNAS() } }
        syncStats()
        syncPCStatus()
        syncComfy()
    }

    // MARK: PC에 명령 보내기

    /// PC에 보내는 일을 앞의 것이 끝난 뒤에 실행한다 (한 번에 하나씩).
    func enqueuePC(_ work: @escaping @MainActor () async -> Void) {
        let previous = pcQueue
        pcQueue = Task {
            await previous?.value
            await work()
        }
    }

    /// PowerShell 스크립트를 PC에서 실행하고, 성공하면 onSuccess를 부른다.
    func sendToPC(_ d: Device, script: String, onSuccess: @escaping @MainActor () -> Void) {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            show("PC 명령을 보내려면 설정에서 Windows 사용자 이름을 넣어 주세요.", error: true)
            return
        }
        enqueuePC { [weak self] in
            guard let self else { return }
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            if result.status == 0 {
                onSuccess()
            } else {
                show("PC에 명령을 보내지 못했습니다: " + (result.output.lastLine ?? "연결할 수 없습니다"), error: true)
            }
        }
    }

    // MARK: 공통

    func upsert(_ d: Device) {
        if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = d } else { devices.append(d) }
        Task { await refresh() }
    }

    /// 진행 중인 작업을 멈추고 버튼 잠금을 푼다. PC에 이미 보낸 명령은 취소되지 않는다.
    func cancel(_ d: Device) {
        tasks[d.id]?.cancel()
        tasks[d.id] = nil
        powerTicket[d.id, default: 0] += 1
        busy[d.id] = nil
    }

    /// Mac 알림을 보낸다. 작업 이름이나 파일 이름은 넣지 않는다 (잠금 화면에도 보이므로).
    func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// 열어 둔 SSH 연결을 모두 닫는다 (앱을 끝낼 때).
    func closeStreams() {
        comfyStream?.stop()
        comfyStream = nil
        pcStatusStream?.stop()
        pcStatusStream = nil
        statsStream?.stop()
        statsStream = nil
    }
}
