import SwiftUI
import UserNotifications
import CryptoKit
import ServiceManagement

/// 앱의 상태와 동작 전부: PC 상태 확인, 켜기, 화면 연결·해제, PC 명령
@MainActor
final class Store: ObservableObject {
    @Published var devices: [Device] = [] { didSet { save() } }
    @Published var status: [UUID: Reach] = [:]      // PC가 켜져 있는지
    @Published var connected: [UUID: Bool] = [:]    // PC 화면이 열려 있는지
    @Published var busy: [UUID: String] = [:] {     // 진행 중인 작업의 안내 문구 (있는 동안 버튼을 잠근다)
        didSet {
            // 작업이 시작된 시각을 적어 둔다 (오래 걸리면 중단 버튼을 보여주기 위해).
            for id in busy.keys where busySince[id] == nil { busySince[id] = Date() }
            for id in busySince.keys where busy[id] == nil { busySince[id] = nil; powering[id] = nil }
        }
    }
    private(set) var busySince: [UUID: Date] = [:]
    /// 전원이 바뀌는 중인지 (아이콘 애니메이션용). true = 켜지는 중, false = 꺼지는 중
    @Published var powering: [UUID: Bool] = [:]
    /// 아이콘 아래에 잠깐 보여주는 한 줄 안내
    @Published var hint: String?
    private var hintTask: Task<Void, Never>?
    @Published var stats: [UUID: PCStats] = [:]     // PC가 보내 주는 CPU·램·그래픽카드 상태
    @Published var statsUnavailable = false         // 상태를 받아오지 못하고 있는지
    @Published var latencyMs: [UUID: Double] = [:]  // PC까지 연결에 걸린 시간 (응답 속도)
    @Published var route: String?                   // Tailscale 경로: 직접 연결 / 중계 서버 경유
    /// 이 Mac의 Tailscale이 꺼져 있는지. 꺼져 있으면 PC가 켜져 있어도 "꺼짐"으로 보이므로 따로 알려준다.
    @Published var tailscaleOff = false
    /// Tailscale에 새로 들어온, 아직 "확인"을 누르지 않은 기기들
    @Published var newDevices: [TailnetDevice] = []
    /// 한 번 확인한 기기의 ID. 다시 알리지 않는다. (nil = 아직 한 번도 살펴보지 않았다)
    private var knownDevices: Set<String>? = (UserDefaults.standard.array(forKey: "knownTailscaleDevices") as? [String]).map(Set.init)
    private var announcedDevices: Set<String> = []
    /// 예약 절전 시각 (없으면 nil)과 그 선택 창이 열려 있는지
    @Published var sleepAt: Date? = (UserDefaults.standard.object(forKey: "sleepAt") as? Date).flatMap { $0 > Date() ? $0 : nil } {
        didSet { UserDefaults.standard.set(sleepAt, forKey: "sleepAt") }
    }
    @Published var sleepMenuOpen = false
    private var refreshCount = 0
    /// 오른쪽 상태 패널을 펼쳤는지. 펼쳐 둔 동안만 PC에서 상태를 받아 온다. PC가 꺼지면 접힌다.
    @Published var showStats = false { didSet { syncStats() } }
    /// 설정: PC가 켜지면 상태 패널을 자동으로 펼칠지 (기본은 펼치지 않음)
    @Published var autoOpenStats = UserDefaults.standard.bool(forKey: "autoOpenStats") {
        didSet { UserDefaults.standard.set(autoOpenStats, forKey: "autoOpenStats") }
    }
    // 앱 잠금: 비밀번호를 정해 두면 앱을 켤 때와 자물쇠를 눌렀을 때 잠긴다. 몇 번을 틀려도 다시 넣을 수 있다.
    /// 비밀번호가 정해져 있는지, 지금 잠겨 있는지
    @Published var hasLock = UserDefaults.standard.string(forKey: "lockHash") != nil
    @Published var locked = UserDefaults.standard.string(forKey: "lockHash") != nil
    /// 잠금 화면에 치고 있는 글자와, 방금 틀렸는지
    @Published var lockInput = ""
    @Published var lockWrong = false
    /// 설정에서 새로 정하려고 치고 있는 비밀번호 두 칸과, 잘못 넣었을 때의 안내
    @Published var lockNew = ""
    @Published var lockConfirm = ""
    @Published var lockNote = ""
    /// 이 시간(분) 동안 앱을 만지지 않으면 잠근다. 0이면 자동으로 잠그지 않는다.
    @Published var autoLockMinutes = UserDefaults.standard.integer(forKey: "autoLockMinutes") {
        didSet { UserDefaults.standard.set(autoLockMinutes, forKey: "autoLockMinutes") }
    }
    /// 창을 닫으면 잠근다.
    @Published var lockOnClose = UserDefaults.standard.bool(forKey: "lockOnClose") {
        didSet { UserDefaults.standard.set(lockOnClose, forKey: "lockOnClose") }
    }
    /// 마지막으로 앱을 만진 때 (자동 잠금용)
    private var lastActivity = Date()
    private var activityMonitor: Any?

    /// 창 맨 아래 작은 줄에 보여줄 오류 (없으면 nil)
    @Published var toast: String?
    @Published var editing: Device?
    /// 추가하거나 고치고 있는 즐겨찾는 프로그램 (PC 설정과는 별개의 작은 창)
    @Published var editingApp: FavoriteApp?
    /// 모니터를 눌렀을 때 그 아래에 띄우는 확인: true = "켤까요?", false = "끌까요?"
    @Published var powerQuestion: [UUID: Bool] = [:]
    private var questionTask: Task<Void, Never>?
    /// 설정: Dock에 아이콘을 보이지 않게 하고 메뉴 막대 아이콘으로만 쓴다.
    @Published var hideFromDock = UserDefaults.standard.bool(forKey: "hideFromDock") {
        didSet {
            UserDefaults.standard.set(hideFromDock, forKey: "hideFromDock")
            applyDockVisibility()
        }
    }

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var toastTask: Task<Void, Never>?
    private var placingWindow = false

    /// 메인 창이 보이는지. 창이 닫혀 있으면 PC 상태를 받아 오지 않는다.
    var windowVisible = false {
        didSet {
            guard windowVisible != oldValue else { return }
            syncStats()
            if !windowVisible, lockOnClose { lockNow() }
        }
    }
    private var statsStream: LineStream?

    /// ComfyBox 생성 상태 (ComfyBox를 바로가기에 넣어 둔 경우에만 받아 온다)
    @Published var comfy: ComfyState?
    /// ComfyBox 자체의 상태와 생성 탭의 워크플로우 (ComfyBox에 물어서 받는다)
    @Published var comfyBox: ComfyBoxState?
    /// PC 앞의 화면이 잠겨 있는지 (PC가 직접 알려 준다). 아직 모르면 nil.
    @Published var screenLocked: Bool?
    @Published var lockingPC = false
    /// 모니터 아래에 "PC 화면이 열려 있습니다. 잠글까요?"를 띄우고 있는지 (화면이 열린 것을 알게 된 순간 뜬다)
    @Published var screenWarning = false
    /// 모니터 아래 ComfyBox 상자를 펴 두었는지 (상자는 ComfyBox가 켜져 있는 동안 늘 있고, 접을 수 있다)
    @Published var comfyBoxExpanded = true
    /// 모니터 아래에 "ComfyBox를 종료할까요?"를 띄우고 있는지
    @Published var comfyQuitQuestion = false
    /// 모니터 아래에 "켜고 바로 원격 접속할까요?"를 띄우고 있는지 (PC가 꺼져 있을 때 원격 버튼을 누르면)
    @Published var wakeConnectQuestion = false
    /// PC에서 ComfyBox가 켜져 있는지
    var comfyBoxRunning: Bool { comfyBox?.running == true }
    private var comfyStream: LineStream?
    private var comfyGeneration = 0
    private var comfyRetryAfter = Date.distantPast
    private var comfySeenFinished: Int?   // 알림을 이미 보낸 마지막 완료 시각
    private var statsGeneration = 0
    private var statsRetryAfter = Date.distantPast
    private var statsFailures = 0   // 한 줄도 못 받고 끊긴 횟수 (다시 시도하는 간격을 늘리는 데 쓴다)
    private var savedFrame: CGRect?

    /// 설정, SSH 키, 접속 기록을 두는 폴더 (~/Library/Application Support/RemoteHub)
    private let dir: URL
    private var devicesFile: URL { dir.appendingPathComponent("devices.json") }
    private var keyPath: String { dir.appendingPathComponent("id_ed25519").path }
    private var knownHostsPath: String { dir.appendingPathComponent("known_hosts").path }
    private static let frameKey = "sessionFrame"

    init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RemoteHub", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: devicesFile),
           let list = try? JSONDecoder().decode([Device].self, from: data) {
            devices = list
        }
        if let text = UserDefaults.standard.string(forKey: Self.frameKey) {
            let rect = NSRectFromString(text)
            if rect.width > 300, rect.height > 300 { savedFrame = rect }
        }
        if hideFromDock { DispatchQueue.main.async { [weak self] in self?.applyDockVisibility() } }
        // 앱 안에서 누르거나 치면 "만진 때"를 새로 적는다 (자동 잠금용).
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.lastActivity = Date() }
            return event
        }
        // 앱이 비정상 종료돼 주인 없이 남은 예전 SSH 연결을 정리하고, 정상 종료 때는 열어 둔 연결을 닫는다.
        Task.detached { _ = await runProcess("/usr/bin/pkill", ["-P", "1", "-f", "RemoteHub/id_ed25519"], capture: .stdout, timeout: 5) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeStreams() }
        }
        // 5초마다 상태를 다시 확인한다.
        // (Store는 앱이 떠 있는 동안 계속 살아 있으므로 따로 멈추지 않는다.)
        Task { [weak self] in
            while let self {
                await self.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(devices) {
            try? data.write(to: devicesFile, options: .atomic)
        }
    }

    /// 아래쪽 안내 줄에 5초 동안 메시지를 보여준다.
    /// 안내는 모니터 아래 한 줄에 잠깐, 오류는 창 맨 아래의 작은 줄에 조금 더 오래 보여준다.
    /// (두 자리 모두 늘 같은 높이라 창 크기가 바뀌지 않는다.)
    func show(_ message: String, error: Bool = false) {
        guard error else { return showHint(message) }
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    /// 아이콘 아래에 2.5초 동안 한 줄 안내를 보여준다.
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

    private func applyDockVisibility() {
        NSApp?.setActivationPolicy(hideFromDock ? .accessory : .regular)
        // 숨기는 순간 창이 뒤로 밀리지 않게 다시 앞으로 가져온다.
        NSApp?.activate(ignoringOtherApps: true)
    }

    /// 이 Mac의 Tailscale을 켜고 PC 상태를 다시 확인한다. 명령으로 안 켜지면 Tailscale 앱을 연다.
    func startTailscale() {
        show("Tailscale을 켜는 중…")
        Task {
            if await tailscaleUp() {
                tailscaleOff = false
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await refresh()
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
                show("Tailscale 앱에서 직접 켜 주세요.", error: true)
            }
        }
    }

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

    // MARK: 즐겨찾는 프로그램

    func saveApp(_ app: FavoriteApp) {
        guard var d = devices.first else { return }
        if let i = d.apps.firstIndex(where: { $0.id == app.id }) { d.apps[i] = app } else { d.apps.append(app) }
        upsert(d)
    }

    /// 지우려는 바로가기 (잠금 비밀번호를 확인받는 중), 거기에 치고 있는 글자, 방금 틀렸는지
    @Published var deleteTarget: FavoriteApp?
    @Published var deleteInput = ""
    @Published var deleteWrong = false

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

    private func deleteApp(_ app: FavoriteApp) {
        guard var d = devices.first else { return }
        d.apps.removeAll { $0.id == app.id }
        upsert(d)
    }

    func upsert(_ d: Device) {
        if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = d } else { devices.append(d) }
        Task { await refresh() }
    }

    /// 진행 중인 작업을 멈추고 버튼 잠금을 푼다. PC에 이미 보낸 명령은 취소되지 않는다.
    func cancel(_ d: Device) {
        tasks[d.id]?.cancel()
        tasks[d.id] = nil
        busy[d.id] = nil
    }

    // MARK: 상태 확인

    private func isUp(_ d: Device) async -> Bool {
        await connectTime(host: d.host, port: d.port) != nil
    }

    func refresh() async {
        // 자동 잠금: 정한 시간 동안 앱을 만지지 않았으면 잠근다.
        if hasLock, !locked, autoLockMinutes > 0, Date().timeIntervalSince(lastActivity) >= Double(autoLockMinutes * 60) {
            lockNow()
        }
        for d in devices {
            let wasOnline = status[d.id] == .online
            let connect = await connectTime(host: d.host, port: d.port)
            let isOnline = connect != nil
            status[d.id] = isOnline ? .online : .offline
            latencyMs[d.id] = connect
            // 연결 경로는 상태 패널을 펼쳤을 때만, 15초에 한 번 확인한다.
            if isOnline, showStats, refreshCount % 3 == 0 { route = await tailscaleRoute(to: d.host) }
            if !isOnline { route = nil }
            // PC가 안 보일 때는 이 Mac의 Tailscale이 꺼져 있어서인지 확인한다.
            if isOnline { tailscaleOff = false } else if let running = await tailscaleIsRunning() { tailscaleOff = !running }
            // 예약 절전: 시각이 지났거나 PC가 꺼졌으면 지운다.
            if let at = sleepAt, at < Date() || (!isOnline && wasOnline) { sleepAt = nil }
            // 켜지는 순간 상태 패널을 (설정에 따라) 펼치고, 꺼지면 접는다.
            if isOnline, !wasOnline, autoOpenStats { showStats = true }
            if !isOnline, showStats { showStats = false }

            let wasConnected = connected[d.id] == true
            let isConnected = WindowsApp.isConnected(to: d.host)
            connected[d.id] = isConnected
            guard busy[d.id] == nil else { continue }
            // 연결돼 있다가 끊겼으면(창을 직접 닫은 경우 포함) Windows App도 내린다.
            if wasConnected, !isConnected { WindowsApp.quitIfIdle() }
            // PC 화면 창의 위치·크기를 기억해 두었다가 다음 연결 때 되살린다.
            if isConnected, !placingWindow, let frame = WindowsApp.desktopFrame(of: d.host), frame != savedFrame {
                savedFrame = frame
                UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
            }
        }
        // Tailscale에 새 기기가 들어왔는지는 1분에 한 번 확인한다.
        if refreshCount % 12 == 0 { await checkNewDevices() }
        refreshCount += 1
        syncStats()
        syncComfy()
    }

    // MARK: Tailscale에 새로 들어온 기기 알림

    /// Tailscale 네트워크의 기기 목록을 보고, 전에 없던 기기가 있으면 알린다.
    /// 처음 살펴볼 때 있던 기기들은 모두 아는 기기로 친다.
    private func checkNewDevices() async {
        guard let devices = await tailscaleDevices() else { return }
        guard let known = knownDevices else {
            rememberDevices(Set(devices.map(\.id)))
            return
        }
        let fresh = devices.filter { !known.contains($0.id) }
        for device in fresh where !announcedDevices.contains(device.id) {
            announcedDevices.insert(device.id)
            notify(title: "Tailscale에 새 기기가 들어왔습니다", body: "원격 센터에서 확인하세요.")
        }
        if fresh != newDevices { newDevices = fresh }
    }

    private func rememberDevices(_ ids: Set<String>) {
        knownDevices = ids
        UserDefaults.standard.set(Array(ids).sorted(), forKey: "knownTailscaleDevices")
    }

    /// "확인": 이 기기는 아는 기기로 적어 두고 다시 알리지 않는다.
    func acknowledge(_ device: TailnetDevice) {
        rememberDevices((knownDevices ?? []).union([device.id]))
        newDevices.removeAll { $0.id == device.id }
    }

    /// Tailscale 관리 화면의 기기 목록을 브라우저로 연다 (모르는 기기를 지울 때).
    func openTailscaleMachines() {
        if let url = URL(string: "https://console.tailscale.com/admin/machines") { NSWorkspace.shared.open(url) }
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
        Register-ScheduledTask -TaskName 'RemoteHubLaunch' -Action $a -Principal $p -Force | Out-Null
        Start-ScheduledTask -TaskName 'RemoteHubLaunch'
        """
        lockingPC = true
        Task {
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            lockingPC = false
            if result.status == 0 { show("PC 화면을 잠갔습니다") }
            else { show("PC 화면을 잠그지 못했습니다: " + (result.output.lastLine ?? "PC에 연결할 수 없습니다"), error: true) }
        }
    }

    // MARK: Mac을 켤 때 자동 실행

    /// 로그인할 때 이 앱이 저절로 켜지게 해 두었는지 (시스템 설정 > 일반 > 로그인 항목에도 보인다)
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            show("자동 실행을 바꾸지 못했습니다: " + error.localizedDescription, error: true)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: 앱 잠금

    /// 비밀번호는 저장하지 않고, 소금을 쳐서 여러 번 섞은 값만 저장한다.
    private static func lockDigest(_ password: String, salt: String) -> String {
        var data = Data((salt + password).utf8)
        for _ in 0..<50_000 { data = Data(SHA256.hash(data: data)) }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    /// 설정에서 "잠금 저장"을 눌렀을 때: 두 칸이 같으면 그 비밀번호로 정한다.
    func saveLock() {
        guard !lockNew.isEmpty else { lockNote = "비밀번호를 넣어 주세요"; return }
        guard lockNew == lockConfirm else { lockNote = "두 칸이 서로 다릅니다"; return }
        let salt = UUID().uuidString
        UserDefaults.standard.set(salt, forKey: "lockSalt")
        UserDefaults.standard.set(Self.lockDigest(lockNew, salt: salt), forKey: "lockHash")
        hasLock = true
        lockNew = ""; lockConfirm = ""
        lockNote = ""
    }

    func removeLock() {
        UserDefaults.standard.removeObject(forKey: "lockSalt")
        UserDefaults.standard.removeObject(forKey: "lockHash")
        hasLock = false
        lockNew = ""; lockConfirm = ""
        lockNote = ""
    }

    func lockNow() {
        guard hasLock else { return }
        lockInput = ""; lockWrong = false
        editing = nil; editingApp = nil
        cancelDelete()
        showStats = false
        locked = true
    }

    /// 잠금 화면에서 Return을 눌렀을 때. 틀려도 횟수 제한 없이 다시 넣을 수 있다.
    /// 넣은 글자가 잠금 비밀번호와 같은지 (잠금이 없으면 늘 참)
    private func matchesLock(_ input: String) -> Bool {
        let salt = UserDefaults.standard.string(forKey: "lockSalt") ?? ""
        let stored = UserDefaults.standard.string(forKey: "lockHash")
        return stored == nil || Self.lockDigest(input, salt: salt) == stored
    }

    func tryUnlock() {
        if matchesLock(lockInput) {
            locked = false
            lockWrong = false
            lastActivity = Date()
        } else {
            lockWrong = true
        }
        lockInput = ""
    }

    /// 열어 둔 SSH 연결을 모두 닫는다 (앱을 끝낼 때).
    func closeStreams() {
        comfyStream?.stop()
        comfyStream = nil
        statsStream?.stop()
        statsStream = nil
    }

    // MARK: ComfyBox 연동

    /// 바로가기에 넣어 둔 ComfyBox (없으면 nil)
    var comfyBoxApp: FavoriteApp? { devices.first?.apps.first { $0.isComfyBox } }

    /// ComfyBox가 바로가기에 있고 PC가 켜져 있는 동안, 생성 상태용 SSH 연결을 하나 열어 둔다.
    /// 창을 닫아 두어도 유지해서, 생성이 끝나면 알림을 보낼 수 있게 한다.
    private func syncComfy() {
        guard let d = devices.first, let app = comfyBoxApp, status[d.id] == .online,
              !d.username.trimmed.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            if comfyStream != nil || comfy != nil {
                let stream = comfyStream
                comfyStream = nil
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
        // 알림 권한은 연동을 처음 시작할 때 한 번 묻는다.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: ComfyBox에 요청 보내기 (원격 화면에 들어가지 않고)

    /// 지금 보내고 있는 요청 (보내는 동안 버튼을 잠근다)
    @Published var comfyBusy: String?
    /// − / + 를 눌렀지만 아직 ComfyBox에 보내지 않은 횟수 (워크플로우 id별). 잠깐 모았다가 한 번에 보낸다.
    @Published var comfyPending: [String: Int] = [:]
    /// 보내는 중인 횟수 조절이 끝났을 때의 값 (워크플로우 id별). 답이 올 때까지 이 값을 보여 줘서 숫자가 되돌아갔다 오지 않게 한다.
    @Published var comfyInFlight: [String: Int] = [:]
    private var adjustSeq = 0
    private var adjustFlushing = false
    /// 숫자를 두 번 눌러 직접 고치고 있는 워크플로우와 그 글자
    @Published var comfyEditingFlow: String? { didSet { syncEditMonitor() } }
    private var editMonitor: Any?
    @Published var comfyEditingText = ""
    /// 연속 생성을 고르는 작은 창과, 거기서 고른 대상 (비어 있으면 열린 워크플로우를 차례로)
    @Published var planMenuOpen = false
    @Published var planTarget = ""

    /// ComfyBox에 요청 하나를 보낸다: start(ComfyUI 켜기), stop(끄기), adjust(횟수 늘리기·줄이기),
    /// planone·planeach(연속 생성), planstop, whendone(모두 끝나면 PC 끄기), stopall(전체 중단), quit(ComfyBox 종료).
    /// 실제로 켜고 생성하는 것은 ComfyBox라서, PC의 ComfyBox에 진행·결과·기록이 그대로 남는다.
    func comfyDo(_ action: String, flow: ComfyFlow? = nil, count: Int = 1) {
        guard comfyBusy == nil else { return }
        Task { await sendComfy(action, flow: flow, count: count) }
    }

    /// 요청을 보내고 답을 기다린다. 답에 딸려 온 ComfyBox 상태는 바로 반영한다.
    private func sendComfy(_ action: String, flow: ComfyFlow?, count: Int) async {
        guard let d = devices.first, let app = comfyBoxApp,
              let script = PCSetup.comfyActionScript(action, count: count, exePath: app.path.trimmed, flow: flow?.id ?? "") else { return }
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        comfyBusy = action
        let result = await runRemoteScript(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host, script: script)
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
    private func syncEditMonitor() {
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

    private func flushAdjust() async {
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

    private static func comfyMessage(action: String, answer: String, count: Int) -> String {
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
    private func receive(_ value: ComfyState) {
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

    /// Mac 알림을 보낸다. 작업 이름이나 파일 이름은 넣지 않는다 (잠금 화면에도 보이므로).
    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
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

    func cancelSleep(_ d: Device) {
        sleepMenuOpen = false
        let script = "Unregister-ScheduledTask -TaskName 'RemoteHubSleep' -Confirm:$false -ErrorAction SilentlyContinue"
        sendToPC(d, script: script) { [weak self] in
            self?.sleepAt = nil
            self?.show("절전 예약을 취소했습니다")
        }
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
        Task {
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            switch result.status {
            case 0: show("\(app.name)을(를) PC에서 실행했습니다")
            case 3: show("\(app.name)은(는) PC에서 이미 실행 중입니다")
            default: show("실행하지 못했습니다: " + (result.output.lastLine ?? "PC에 연결할 수 없습니다"), error: true)
            }
        }
    }

    private static func durationText(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)분" : minutes % 60 == 0 ? "\(minutes / 60)시간" : "\(minutes / 60)시간 \(minutes % 60)분"
    }

    /// PowerShell 스크립트를 PC에서 실행하고, 성공하면 onSuccess를 부른다.
    private func sendToPC(_ d: Device, script: String, onSuccess: @escaping @MainActor () -> Void) {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else {
            show("PC 명령을 보내려면 설정에서 Windows 사용자 이름을 넣어 주세요.", error: true)
            return
        }
        Task {
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: powershellCommand(script))
            if result.status == 0 {
                onSuccess()
            } else {
                show("PC에 명령을 보내지 못했습니다: " + (result.output.lastLine ?? "연결할 수 없습니다"), error: true)
            }
        }
    }

    // MARK: PC 상태 (CPU·램·그래픽카드)

    /// 창이 보이고, 상태 패널을 펼쳤고, PC가 켜져 있는 동안만 상태용 SSH 연결을 하나 열어 둔다.
    /// PC에서는 작은 스크립트가 3초마다 한 줄씩 보내 주고, 연결이 끊기면 그 스크립트도 끝난다.
    private func syncStats() {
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
                    // 계속 실패하면 PC에 부담을 주지 않게 간격을 20초 → 40초 → … 최대 5분으로 늘린다.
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

    private func stopStats() {
        guard statsStream != nil || !stats.isEmpty else { return }
        let stream = statsStream
        statsStream = nil
        stream?.stop()
        stats.removeAll()
        statsUnavailable = false
        statsFailures = 0
        statsRetryAfter = .distantPast
    }

    // MARK: 화면 연결

    func connect(_ d: Device) {
        guard busy[d.id] == nil else { return }   // 연결 중에 또 누르는 것 방지
        busy[d.id] = "연결하는 중…"
        tasks[d.id] = Task {
            let wasConnected = WindowsApp.isConnected(to: d.host)
            let outcome = await WindowsApp.connect(to: d.host)
            if case .cancelled = outcome { return }   // 취소가 이미 잠금을 풀었다
            busy[d.id] = nil
            switch outcome {
            case .connected:
                connected[d.id] = true
                monitorOffAfterEntering(d)
                if !wasConnected, let target = savedFrame {
                    placingWindow = true
                    await WindowsApp.placeDesktop(of: d.host, at: target)
                    placingWindow = false
                }
            case .needsAccessibility:
                show("처음 한 번만: 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 RemoteHub를 켠 뒤 다시 눌러 주세요.", error: true)
            case .failed(let message):
                show(message, error: true)
            case .cancelled:
                break
            }
        }
    }

    /// 원격으로 들어갈 때마다: PC 화면이 뜨고 5초 뒤에 PC의 모니터를 한 번 끈다.
    private func monitorOffAfterEntering(_ d: Device) {
        Task {
            guard await WindowsApp.waitForDesktop(of: d.host) else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await monitorOffQuietly(d)
        }
    }

    /// PC의 모니터를 조용히 한 번 끈다. 안내도 오류도 띄우지 않는다.
    private func monitorOffQuietly(_ d: Device) async {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        _ = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                         command: PCAction.monitorOff.command)
    }

    func disconnect(_ d: Device) {
        guard busy[d.id] == nil else { return }
        busy[d.id] = "연결을 끊는 중…"
        Task {
            let closed = await WindowsApp.disconnect(from: d.host)
            busy[d.id] = nil
            connected[d.id] = WindowsApp.isConnected(to: d.host)
            if closed {
                WindowsApp.quitIfIdle()
            } else if connected[d.id] == true {
                show("연결을 끊지 못했습니다. PC 화면 창을 직접 닫아 주세요.", error: true)
            }
        }
    }

    // MARK: 켜기

    /// 켜기 신호를 보낸다. 성공하면 nil, 실패하면 안내 문구.
    /// 중계 공유기가 설정돼 있으면 공유기에 SSH로 접속해 그쪽 랜에서 신호를 보내고,
    /// 없으면 이 Mac이 있는 네트워크에 직접 뿌린다.
    private func sendWake(_ d: Device) async -> String? {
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
    private func powerOn(_ d: Device, thenConnect: Bool) {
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
                    status[d.id] = .online
                    busy[d.id] = nil
                    Task { await monitorOffQuietly(d) }   // 켜진 것이 확인되면 바로 PC 모니터를 끈다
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
        Task {
            let result = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                                      command: action.command)
            let error = result.output
            let neverConnected = ["Permission denied", "refused", "Could not resolve", "Operation timed out",
                                  "No route", "Host key verification"].contains { error.contains($0) }
            // 절전은 PC가 잠들면서 연결이 끊기므로, 접속만 됐으면 성공으로 본다.
            let sent = result.status == 0 || (action == .sleep && result.status != -1 && !neverConnected)
            if sent {
                show("\(d.title): '\(action.label)' 명령을 보냈습니다")
                if action.powersDown { trackPower(d, restart: action == .restart) }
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
    private func trackPower(_ d: Device, restart: Bool) {
        tasks[d.id]?.cancel()
        busy[d.id] = restart ? "재시작하는 중…" : "끄는 중…"
        powering[d.id] = false
        tasks[d.id] = Task {
            // 1) 내려갈 때까지 (최대 90초)
            let down = Date()
            while !Task.isCancelled, Date().timeIntervalSince(down) < 90 {
                if !(await isUp(d)) { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            // 2) 재시작이면 다시 올라올 때까지 (최대 5분)
            if restart, !Task.isCancelled {
                busy[d.id] = "다시 켜지는 중…"
                powering[d.id] = true
                let up = Date()
                while !Task.isCancelled, Date().timeIntervalSince(up) < 300 {
                    if await isUp(d) { break }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
            if !Task.isCancelled {
                busy[d.id] = nil
                await refresh()
            }
        }
    }

    /// PC의 관리자 PowerShell에 붙여넣을 설정 스크립트를 클립보드에 복사한다.
    func copySetupScript() {
        let publicKeyFile = dir.appendingPathComponent("id_ed25519.pub")
        guard let key = (try? String(contentsOf: publicKeyFile, encoding: .utf8))?.trimmed, !key.isEmpty else {
            show("원격 센터용 SSH 키가 없습니다.", error: true)
            return
        }
        guard let script = PCSetup.script(publicKey: key) else {
            show("설정 스크립트를 찾을 수 없습니다. 앱을 다시 설치해 주세요.", error: true)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(script, forType: .string)
        show("PC 설정 스크립트를 복사했습니다. PC의 관리자 PowerShell에 붙여넣으세요.")
    }
}
