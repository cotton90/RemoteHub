import SwiftUI

@main
struct RemoteHubApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        Window("원격 센터", id: "main") {
            ContentView().environmentObject(store)
        }
        .windowStyle(.hiddenTitleBar)       // 제목 막대 대신 오른쪽 위에 버튼만 둔다
        .windowResizability(.contentSize)

        MenuBarExtra("원격 센터", systemImage: "desktopcomputer") {
            MenuBarContent().environmentObject(store)
        }
    }
}

// MARK: - 메인 창

struct ContentView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if store.locked {
                LockView()
            } else {
                unlocked
            }
        }
        .fixedSize(horizontal: false, vertical: true)   // 창 높이를 내용에 딱 맞춘다 (위아래로 비지 않게)
        .ignoresSafeArea(.container, edges: .top)   // 제목 막대 자리까지 화면으로 쓴다
        // 오른쪽 위 버튼들: (오래 걸릴 때만) 중단 · 잠금 · 설정 · PC 상태. 잠겨 있을 때는 없다.
        .overlay(alignment: .topTrailing) {
            if !store.locked { cornerButtons }
        }
        .sheet(item: $store.editing) { device in
            DeviceEditor(device: device)
        }
        .sheet(item: $store.editingApp) { app in
            AppEditor(app: app, isNew: !(store.devices.first?.apps.contains { $0.id == app.id } ?? false))
        }
        .onAppear { store.windowVisible = true }
        .onDisappear { store.windowVisible = false }
        // PC가 켜져 있으면 앱 전체를 라이트 모드로, 꺼져 있으면 다크 모드로 (부드럽게 전환)
        .preferredColorScheme(pcIsOn ? .light : .dark)
        .background(AppearanceFade(light: pcIsOn))
        .background(WindowDragFix())
    }

    /// 잠겨 있지 않을 때의 화면: 왼쪽 본문과, 펼쳤으면 오른쪽 PC 상태 패널
    @ViewBuilder private var unlocked: some View {
            VStack(spacing: 0) {
                if let pc = store.devices.first {
                    PCPanel(device: pc)
                } else {
                    ContentUnavailableView {
                        Label("PC가 설정되지 않았습니다", systemImage: "desktopcomputer")
                    } description: {
                        Text("원격으로 켜고 접속할 PC 정보를 넣어 주세요.")
                    } actions: {
                        Button("PC 설정") { store.editing = Device() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                // 맨 아래 작은 줄: 오류가 있을 때만 글자가 뜬다. 자리는 늘 같은 높이라 창 크기가 바뀌지 않는다.
                Divider()
                Text(store.toast ?? " ")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(height: 22)
                    .help(store.toast ?? "")
            }
            .frame(width: 410)

            // 오른쪽으로 펼치는 PC 상태 패널
            if store.showStats, pcIsOn {
                Divider()
                StatsPanel()
                    .frame(width: 210)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
    }

    private var cornerButtons: some View {
            HStack(spacing: 8) {
                // 기다림이 30초를 넘으면 나타나는 중단 버튼
                if let pc = store.devices.first, store.isStuck(pc) {
                    Button { store.cancel(pc) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                    }
                    .help("기다리기를 멈춥니다. PC에 이미 보낸 명령은 취소되지 않습니다.")
                    .accessibilityLabel("기다리기 중단")
                    .transition(.scale.combined(with: .opacity))
                }
                // 올리면 빛난다: 잠금은 노란색, 설정은 회색, PC 상태는 청록색 (PC가 꺼져 있으면 반응 없음)
                if store.hasLock {
                    CornerButton(symbol: "lock", glow: .yellow, help: "지금 잠그기", label: "잠그기") { store.lockNow() }
                }
                CornerButton(symbol: "gearshape", glow: Color(white: 0.62), help: "PC 설정", label: "설정") {
                    store.editing = store.devices.first ?? Device()
                }
                CornerButton(symbol: "waveform.path.ecg", glow: .mint,
                             help: !pcIsOn ? "PC가 켜져 있을 때 볼 수 있습니다" : store.showStats ? "PC 상태 접기" : "PC 상태 펼치기",
                             label: "PC 상태") {
                    withAnimation(.easeInOut(duration: 0.2)) { store.showStats.toggle() }
                }
                .disabled(!pcIsOn)
            }
            .padding(.trailing, 11)
            .padding(.top, 6)
            .ignoresSafeArea(.container, edges: .top)
    }

    private var pcIsOn: Bool {
        store.devices.first.map { store.status[$0.id] == .online } ?? false
    }
}

/// 라이트/다크 모드가 바뀌는 순간, 제목 막대까지 포함한 창 전체에 페이드를 걸어 서서히 넘어가게 한다.
struct AppearanceFade: NSViewRepresentable {
    let light: Bool

    final class Coordinator { var last: Bool? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.last = light
        return NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.last != light else { return }
        context.coordinator.last = light
        guard let frame = view.window?.contentView?.superview else { return }
        frame.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.8
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        frame.layer?.add(fade, forKey: "appearance")
    }
}

/// 창을 다른 모니터로 끌어 옮길 때 창이 커서에서 떨어지는 것을 바로잡는다.
///
/// 배율이 다른 모니터(예: MacBook 화면 2배 ↔ 외장 모니터 1배)의 경계를 넘는 순간, 창이 "그 모니터에서
/// 마지막으로 알려진 자리"로 튀고 끌기는 그 어긋난 채로 이어진다. 그래서 끌기 시작할 때 커서가 창의 어디를
/// 잡았는지 적어 두고, 끄는 동안 창이 그 자리에서 벗어나면 다시 커서 밑으로 가져온다.
/// (`defaults write local.remotehub windowLog -bool true` 이면 창의 움직임을 window.log에 적는다. 진단용)
struct WindowDragFix: NSViewRepresentable {
    final class Tracker: NSView {
        private var tokens: [NSObjectProtocol] = []
        private var monitor: Any?
        /// 끌기 시작할 때 커서가 잡은 곳: 창의 왼쪽 위 모서리에서 오른쪽·아래로 얼마나 떨어져 있는지
        private var grab: CGPoint?
        private var fixing = false
        private let logging = UserDefaults.standard.bool(forKey: "windowLog")
        private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RemoteHub/window.log")

        deinit {
            tokens.forEach(NotificationCenter.default.removeObserver)
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else { return }
            // 창 맨 위의 띠(제목 막대 자리)를 누르면 끌기가 시작된다. 그때 잡은 곳을 적어 둔다.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self, weak window] event in
                guard let self, let window, event.window === window else { return event }
                if event.type == .leftMouseDown {
                    let f = window.frame, m = NSEvent.mouseLocation
                    let spot = CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
                    self.grab = (0...f.width).contains(spot.x) && (0...32).contains(spot.y) ? spot : nil
                } else {
                    self.grab = nil
                }
                return event
            }
            let names: [(String, Notification.Name)] = [
                ("move", NSWindow.didMoveNotification), ("resize", NSWindow.didResizeNotification),
                ("screen", NSWindow.didChangeScreenNotification), ("backing", NSWindow.didChangeBackingPropertiesNotification),
            ]
            for (label, name) in names {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] n in
                    guard let self, let w = n.object as? NSWindow else { return }
                    self.note(label, w)
                    self.keepUnderCursor(w)
                })
            }
        }

        /// 끄는 중인데 창이 잡은 자리에서 벗어나 있으면 다시 커서 밑으로 옮긴다.
        private func keepUnderCursor(_ w: NSWindow) {
            guard let grab, !fixing else { return }
            guard NSEvent.pressedMouseButtons & 1 == 1 else { self.grab = nil; return }
            let f = w.frame, m = NSEvent.mouseLocation
            let wanted = CGPoint(x: m.x - grab.x, y: m.y + grab.y - f.height)
            guard abs(wanted.x - f.minX) > 3 || abs(wanted.y - f.minY) > 3 else { return }
            fixing = true
            w.setFrameOrigin(wanted)
            fixing = false
            note("fix", w)
        }

        private func note(_ label: String, _ w: NSWindow) {
            guard logging else { return }
            let f = w.frame, m = NSEvent.mouseLocation
            let line = String(format: "%.3f %@ frame=(%.1f,%.1f %.1fx%.1f) mouse=(%.1f,%.1f) grab=(%.1f,%.1f) want=(%.1f,%.1f) btn=%d screen=%@ scale=%.1f\n",
                              Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 10000), label,
                              f.minX, f.minY, f.width, f.height, m.x, m.y, m.x - f.minX, f.maxY - m.y,
                              grab?.x ?? -1, grab?.y ?? -1,
                              NSEvent.pressedMouseButtons, w.screen?.localizedName ?? "-", w.backingScaleFactor)
            if let h = try? FileHandle(forWritingTo: file) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }

    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) {}
}

/// 바로가기를 지울 때 잠금 비밀번호를 넣는 칸. 뜨자마자 칠 수 있고, Return으로 확인한다.
struct DeletePasswordField: View {
    @EnvironmentObject var store: Store
    @FocusState private var typing: Bool

    var body: some View {
        SecureField(store.deleteWrong ? "다시 넣어 주세요" : "잠금 비밀번호", text: $store.deleteInput)
            .textFieldStyle(.roundedBorder)
            .frame(width: 110)
            .focused($typing)
            .onAppear { typing = true }
            .onSubmit { store.confirmDelete(); typing = true }
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.red.opacity(store.deleteWrong ? 0.8 : 0), lineWidth: 1))
    }
}

/// 오른쪽 위의 작은 버튼: 마우스를 올리면 제 색으로 빛난다. 누를 수 없을 때는 아무 반응이 없다.
struct CornerButton: View {
    let symbol: String
    let glow: Color
    let help: String
    let label: String
    let action: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: state.hovering ? .semibold : .regular))
                .foregroundStyle(state.hovering ? AnyShapeStyle(glow) : AnyShapeStyle(.secondary))
                .shadow(color: glow.opacity(state.hovering ? 0.9 : 0), radius: 5)
                .shadow(color: glow.opacity(state.hovering ? 0.5 : 0), radius: 2)
                .scaleEffect(state.hovering ? 1.15 : 1)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: state.hovering)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { state.hover($0, enabled: isEnabled) }
        .help(help)
        .accessibilityLabel(label)
    }
}

/// 잠금 화면: 흐린 앱 아이콘을 바탕으로 비밀번호 칸 하나, 아래에는 꼭 필요한 것만.
/// ComfyBox가 생성 중이면 몇 개 중 몇 개가 됐고 대략 얼마 남았는지, 아니면 PC가 켜져 있는지만 보여준다.
struct LockView: View {
    @EnvironmentObject var store: Store
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 300, height: 300)
                .opacity(0.13)
                .blur(radius: 1.5)
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "lock.fill").font(.system(size: 24)).foregroundStyle(.secondary)
                SecureField("비밀번호", text: $store.lockInput)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .frame(width: 190)
                    .focused($typing)
                    .onSubmit { store.tryUnlock(); typing = true }
                    .onAppear { typing = true }
                Text(store.lockWrong ? "비밀번호가 다릅니다. 다시 넣어 주세요." : " ")
                    .font(.caption).foregroundStyle(.red)
                Spacer()
                VStack(spacing: 3) {
                    Text(status.title).font(.callout.weight(.medium)).monospacedDigit()
                    Text(status.detail.isEmpty ? " " : status.detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.bottom, 28)
            }
        }
        .frame(width: 410, height: 440)
    }

    /// 잠금 화면 아래 두 줄. 워크플로우 이름은 보여주지 않는다.
    private var status: (title: String, detail: String) {
        let pc = store.devices.first
        let reach = pc.flatMap { store.status[$0.id] } ?? .unknown
        guard reach == .online else {
            return (reach == .unknown ? "확인하는 중…" : "PC 꺼져 있음", "")
        }
        guard let box = store.comfyBox, box.running, box.hasWork || box.planUntil > 0 || store.comfy?.isGenerating == true else {
            return ("PC 켜져 있음", "")
        }
        let asked = box.flows.reduce(0) { $0 + $1.asked }
        let got = box.flows.reduce(0) { $0 + $1.got }
        // 남은 시간: 워크플로우마다 (남은 횟수 × 개당 평균), 지금 만들고 있는 것은 진행된 만큼 뺀다.
        var seconds = 0.0
        var known = true
        for flow in box.flows where flow.wanted > 0 {
            if flow.averageSeconds <= 0 { known = false; continue }
            seconds += Double(flow.wanted * flow.averageSeconds)
            if flow.running { seconds -= Double(flow.averageSeconds) * Double(min(100, max(0, box.percent))) / 100 }
        }
        var detail = known && seconds > 0 ? "약 " + Self.span(seconds) + " 남음" : ""
        if box.planUntil > 0 {
            let until = Date(timeIntervalSince1970: TimeInterval(box.planUntil)).formatted(date: .omitted, time: .shortened)
            detail = "연속 생성 중 · " + until + "까지"
        }
        return (asked > 0 ? "생성 \(asked)개 중 \(got)개 완료" : "생성 중", detail)
    }

    /// 초를 "45초", "12분", "1시간 20분"으로
    private static func span(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s)초" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded()))분" }
        return "\(s / 3600)시간 \(s % 3600 / 60)분"
    }
}

/// PC 한 대의 화면: 전원 아이콘(모니터 그림), 그 옆의 원격 버튼, 진행 안내, 명령 버튼
struct PCPanel: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        let reach = store.status[device.id] ?? .unknown
        let online = reach == .online
        let connected = online && store.connected[device.id] == true
        let progress = store.busy[device.id]
        // 모니터 아래 띠에 띄울 안내 (없으면 nil), 그리고 띄울 것이 아무것도 없는지
        let message = progress ?? store.hint ?? (store.comfyBoxRunning ? nil : Self.comfyLine(store.comfy))
        let quiet = message == nil && store.powerQuestion[device.id] == nil && !store.comfyQuitQuestion && !store.tailscaleOff
            && !(store.wakeConnectQuestion && !online) && store.deleteTarget == nil && !(store.screenWarning && online)
            && store.newDevices.isEmpty

        VStack(spacing: 12) {
            // 왼쪽: 모니터 그림(전원 버튼). 오른쪽: 원격 접속과 즐겨찾는 프로그램
            HStack(alignment: .center, spacing: 12) {
                PowerIcon(device: device, online: online, known: reach != .unknown,
                          powering: store.powering[device.id], busy: progress != nil)
                LazyVGrid(columns: [GridItem(.fixed(54), spacing: 10), GridItem(.fixed(54))], spacing: 10) {
                    // 원격 접속: 켜져 있으면 바로 접속(접속 중이면 그 화면을 앞으로).
                    // 꺼져 있으면 켜고 바로 접속할지 아래에서 먼저 묻는다. 켜졌는지 아직 모를 때는 누를 수 없다.
                    SquareTile(symbol: connected ? "macwindow.on.rectangle" : "macwindow.and.cursorarrow",
                               text: nil, style: .primary, dimmed: reach == .offline,
                               help: connected ? "PC 화면 보기" : online ? "원격 접속" : "PC가 꺼져 있습니다 · 누르면 켜고 접속할지 묻습니다") {
                        if online { store.connect(device) } else { store.askWakeConnect(device) }
                    }
                    .disabled(progress != nil || reach == .unknown)
                    if connected {
                        SquareTile(symbol: "xmark", text: nil, style: .danger, help: "원격 접속 끊기") {
                            store.disconnect(device)
                        }
                        .disabled(progress != nil)
                    }
                    // 즐겨찾는 프로그램: PC가 켜져 있을 때 누르면 PC에서 실행된다.
                    ForEach(device.apps) { app in
                        // 웹 주소와 이 Mac의 앱은 언제든 열린다. PC 프로그램은 PC가 켜져 있을 때만 실행되고,
                        // 꺼져 있을 때 누르면 고치는 창이 열린다. 오른쪽 클릭으로도 고치거나 지울 수 있다.
                        let usable = app.opensOnMac || online
                        let boxOn = app.isComfyBox && online && store.comfyBoxRunning
                        SquareTile(symbol: app.icon?.trimmed.isEmpty == false ? app.icon?.trimmed : nil, text: app.initials,
                                   style: app.isComfyBox ? .solid(Self.comfyPlate) : app.isMacItem ? .bare : .solid(Self.plate(for: app.name)),
                                   dimmed: !usable,
                                   badge: app.isLink ? "arrow.up.right" : nil,
                                   image: app.isComfyBox ? Self.comfyIcon : app.isMacItem ? Self.macIcon(app.path) : nil,
                                   progress: app.isComfyBox && store.comfy?.isGenerating == true ? (store.comfy?.progress ?? 0.05) : nil,
                                   glow: boxOn,
                                   help: app.opensOnMac ? "\(app.name) 열기 (오른쪽 클릭: 편집)"
                                       : boxOn ? "\(app.name) 켜져 있음 · 누르면 종료할지 묻습니다"
                                       : online ? "\(app.name) 실행 (오른쪽 클릭: 편집)"
                                       : app.isComfyBox ? "\(app.name) · PC가 꺼져 있습니다"
                                       : "\(app.name) · PC가 꺼져 있습니다 (누르면 편집)") {
                            if !usable {
                                // ComfyBox는 눌러서는 고치는 창을 띄우지 않는다 (고치기는 오른쪽 클릭 메뉴에서).
                                if app.isComfyBox { store.showHint("PC가 꺼져 있습니다") } else { store.editingApp = app }
                            } else if boxOn {
                                store.askComfyQuit()   // 켜져 있는 ComfyBox를 다시 누르면 종료할지 묻는다
                            } else {
                                store.launch(app, on: device)
                            }
                        }
                        .disabled(!app.opensOnMac && progress != nil)
                        .contextMenu {
                            Button("편집…") { store.editingApp = app }
                            Button("삭제", role: .destructive) { store.requestDelete(app) }
                            if device.apps.count < Device.maxApps {
                                Divider()
                                Button("바로가기 추가…") { store.editingApp = FavoriteApp() }
                            }
                        }
                    }
                }
                .frame(width: 118)
            }

            // 모니터 아래 한 줄: 전원 확인(예/아니요) > 진행 안내 > 잠깐 뜨는 도움말 > 연결 상태
            Group {
                if let turnOn = store.powerQuestion[device.id], progress == nil {
                    HStack(spacing: 10) {
                        Text(turnOn ? "PC를 켤까요?" : "PC를 끌까요?").font(.callout.weight(.medium))
                        Button("예") { store.answerPower(device, yes: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(turnOn ? .accentColor : .red)
                            .keyboardShortcut(.defaultAction)
                        Button("아니요") { store.answerPower(device, yes: false) }
                            .keyboardShortcut(.cancelAction)
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if let target = store.deleteTarget {
                    // 바로가기 삭제: 잠금 비밀번호를 넣어야 지워진다.
                    HStack(spacing: 8) {
                        Text("'\(target.name)' 삭제").font(.callout.weight(.medium)).lineLimit(1)
                        DeletePasswordField()
                        Button("삭제") { store.confirmDelete() }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        Button("취소") { store.cancelDelete() }
                            .keyboardShortcut(.cancelAction)
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if let fresh = store.newDevices.first, progress == nil {
                    // Tailscale 네트워크에 전에 없던 기기가 들어왔을 때. "확인"을 누르면 그 기기는 다시 알리지 않는다.
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.red)
                        Text("Tailscale에 새 기기: \(fresh.name)" + (fresh.os.isEmpty ? "" : " (\(fresh.os))"))
                            .font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            .help("내 기기가 맞으면 확인을 누르세요. 모르는 기기면 관리 화면에서 지우세요.")
                        Button("확인") { store.acknowledge(fresh) }
                            .buttonStyle(.borderedProminent)
                        Button("관리 화면") { store.openTailscaleMachines() }
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if store.screenWarning, online, progress == nil {
                    // PC 앞의 화면에 바탕화면이 그대로 보이고 있을 때
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("PC 화면이 열려 있습니다. 지금 잠글까요?").font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        Button("예") { store.answerScreenWarning(yes: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                        Button("아니요") { store.answerScreenWarning(yes: false) }
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if store.wakeConnectQuestion, progress == nil, !online {
                    HStack(spacing: 10) {
                        Text("PC가 꺼져 있습니다. 켜고 바로 원격 접속할까요?").font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        Button("예") { store.answerWakeConnect(device, yes: true) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                        Button("아니요") { store.answerWakeConnect(device, yes: false) }
                            .keyboardShortcut(.cancelAction)
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if store.comfyQuitQuestion, progress == nil {
                    HStack(spacing: 10) {
                        // ComfyBox가 닫힐 때 묻는 것과 같게: 남은 생성이 있으면 전체 중단됨을, ComfyUI가 켜져 있으면 함께 꺼짐을 알린다.
                        Text(store.comfy?.isGenerating == true || store.comfyBox?.hasWork == true
                             ? "생성 중인 작업이 있어요. 전체 중단하고 ComfyUI까지 끄고 종료할까요?"
                             : store.comfy?.serverUp == true || (store.comfyBox?.comfyUI ?? "idle") != "idle"
                             ? "ComfyUI까지 끄고 ComfyBox를 종료할까요?"
                             : "ComfyBox를 종료할까요?")
                            .font(.callout.weight(.medium))
                            .lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Button("예") { store.answerComfyQuit(yes: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        Button("아니요") { store.answerComfyQuit(yes: false) }
                            .keyboardShortcut(.cancelAction)
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                } else if store.tailscaleOff, progress == nil {
                    // PC가 꺼진 게 아니라 이 Mac의 Tailscale이 꺼져 있어 안 보이는 경우
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("이 Mac의 Tailscale이 꺼져 있습니다").font(.callout)
                        Button("켜기") { store.startTailscale() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                } else {
                    if let message {
                        HStack(spacing: 8) {
                            if progress != nil { ProgressView().controlSize(.small) }
                            Text(message)
                                .font(.callout.weight(progress != nil ? .medium : .regular))
                                .monospacedDigit()
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    } else {
                        // 띄울 것이 없을 때: 물결 장식. 가운데 구슬이 상태를 겸한다
                        // (켜져 있으면 제 색, 원격 접속 중이면 더 밝게, 꺼져 있으면 색이 빠지고 흐려진다).
                        if let ornament = TileArt.ornament {
                            Image(nsImage: ornament).resizable().interpolation(.high).scaledToFit()
                                .frame(height: 40)
                                .padding(.vertical, -8)
                                .saturation(online ? 1 : 0)
                                .opacity(online ? 1 : reach == .unknown ? 0.55 : 0.4)
                                .brightness(connected ? 0.06 : 0)
                                .shadow(color: connected ? Color.accentColor.opacity(0.5) : .clear, radius: 6)
                                .help(connected ? "원격 접속 중" : online ? "PC 켜져 있음" : reach == .unknown ? "확인하는 중" : "PC 꺼져 있음")
                                .animation(.easeInOut(duration: 0.6), value: online)
                        }
                    }
                }
            }
            // 메시지 자리: 질문·진행·안내가 뜰 때만 둥근 띠가 나타난다. 높이는 늘 같다.
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.primary.opacity(quiet ? 0 : 0.045)))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.primary.opacity(quiet ? 0 : 0.07)))
            .animation(.easeOut(duration: 0.2), value: quiet)
            .animation(.easeOut(duration: 0.15), value: store.powerQuestion[device.id])

            // 모니터와 아래 버튼 사이의 상자: 켜져 있는 프로그램의 화면이 여기에 뜬다 (지금은 ComfyBox). 접을 수 있다.
            if online, store.comfyBoxRunning, store.comfyBoxApp != nil {
                ComfyBoxPanel()
            }

            Divider()

            HStack(spacing: 6) {
                ForEach(PCAction.allCases) { action in
                    if action.needsConfirm {
                        // 재시작·종료는 실수로 눌리지 않게 길게 눌러야 실행된다.
                        HoldTile(title: action.label, icon: action.icon, tint: action.tint) {
                            store.run(action, on: device)
                        } onShortPress: {
                            store.showHint("길게 누르면 \(action.label)합니다")
                        }
                    } else {
                        Tile(title: action.label, icon: action.icon, tint: action.tint) { store.run(action, on: device) }
                    }
                    if action == .sleep {
                        // 예약 절전: 누르면 시간을 고르는 작은 창이 뜬다. 예약돼 있으면 그 시각을 보여준다.
                        Tile(title: store.sleepAt.map { $0.formatted(date: .omitted, time: .shortened) + "에 절전" } ?? "예약 절전",
                             icon: store.sleepAt == nil ? "timer" : "clock.badge.checkmark",
                             caption: store.sleepAt.map { $0.formatted(date: .omitted, time: .shortened) }, tint: .teal) {
                            store.sleepMenuOpen.toggle()
                        }
                        .popover(isPresented: $store.sleepMenuOpen, arrowEdge: .top) {
                            SleepMenu(device: device)
                        }
                    }
                }
                // 맨 오른쪽: PC 화면 잠그기. PC 앞의 화면이 열려 있을 때만 누를 수 있고, 이미 잠겨 있으면 흐리게 둔다.
                Tile(title: store.screenLocked == false ? (store.lockingPC ? "잠그는 중…" : "PC 화면 잠그기") : "PC 화면 잠김",
                     icon: "lock.fill", glyph: TileArt.lockGlyph, tint: Color(red: 0.85, green: 0.62, blue: 0.18)) {
                    store.lockPC()
                }
                .disabled(store.screenLocked != false || store.lockingPC)
            }
            .disabled(!online || progress != nil)
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }

    /// ComfyBox가 생성 중일 때 모니터 아래에 보여줄 한 줄: "생성 중 12:34 / 약 24:40 · 대기 2"
    private static func comfyLine(_ comfy: ComfyState?) -> String? {
        guard let comfy, comfy.isGenerating else { return nil }
        var text = "생성 중"
        if let elapsed = comfy.elapsed {
            text += " " + clockText(elapsed)
            if comfy.averageSeconds > 0 { text += " / 약 " + clockText(comfy.averageSeconds) }
        }
        if comfy.pending > 0 { text += " · 대기 \(comfy.pending)" }
        return text
    }

    /// ComfyBox 아이콘과 그 바탕색
    private static let comfyIcon: NSImage? = Bundle.main.url(forResource: "comfybox", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    private static let comfyPlate = Color(red: 0.13, green: 0.14, blue: 0.20)

    /// 아이콘이 없는 바로가기의 바탕색: 이름마다 늘 같은 색
    private static func plate(for name: String) -> Color {
        let palette: [Color] = [.teal, .indigo, .orange, .pink, .green, .purple]
        let sum = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 9973 }
        return palette[sum % palette.count]
    }

    /// 이 Mac에 있는 앱의 실제 아이콘 (없으면 nil → 이름 글자를 보여준다)
    private static func macIcon(_ path: String) -> NSImage? {
        let p = path.trimmed
        return FileManager.default.fileExists(atPath: p) ? NSWorkspace.shared.icon(forFile: p) : nil
    }
}

// MARK: - 버튼 부품

/// 마우스가 올라와 있는지, 누르고 있는지 (이 SDK에서는 @State 대신 관찰 객체로 둔다)
@MainActor
final class PressState: ObservableObject {
    @Published var hovering = false
    @Published var pressing = false
    var fired = false
    /// 길게 누르기가 실행되기까지의 시간(초)
    static let holdDuration = 1.0

    /// 마우스가 올라오면 손가락 커서로 바꾼다.
    func hover(_ inside: Bool, enabled: Bool) {
        let now = inside && enabled
        guard now != hovering else { return }
        hovering = now
        if now { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}

/// 모니터 옆의 네모 타일: 아이콘이나 글자 하나. 마우스를 올리면 밝아지고 살짝 커진다.
struct SquareTile: View {
    /// primary: 강조색 바탕. solid: 정해 준 색 바탕(흰 글자·그림). bare: 바탕 없이 그림만(자체 바탕이 있는 앱 아이콘용).
    enum Style: Equatable { case primary, danger, plain, empty, solid(Color), bare }

    let symbol: String?
    let text: String?
    let style: Style
    var dimmed = false   // 누를 수는 있지만 지금은 쓸 수 없는 상태 (예: PC가 꺼져 있을 때의 프로그램)
    var badge: String?   // 오른쪽 위 구석의 작은 표시 (예: 웹 주소면 ↗)
    var image: NSImage?  // 있으면 글자 대신 이 그림을 보여준다 (예: Mac 앱의 아이콘)
    var progress: Double?  // 있으면 테두리를 따라 진행 정도를 그린다 (예: ComfyBox 생성 중)
    var glow = false       // 켜져 있음을 알리는 빛나는 테두리
    let help: String
    let action: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                shape.fill(fill)
                if style == .empty {
                    shape.strokeBorder(Color.primary.opacity(state.hovering ? 0.45 : 0.25),
                                       style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if glow { GlowRing(shape: shape) }
                if let image {
                    // 앱 아이콘은 자체 여백이 있어 조금 키워 타일 크기에 맞춘다. 로고 그림은 바탕 안쪽에 둔다.
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .padding(style == .bare ? 0 : 10)
                        .scaleEffect(style == .bare ? 1.2 : 1)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: style == .empty ? 15 : 20, weight: .medium))
                } else if let text {
                    Text(text).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                }
                if let progress {
                    shape.inset(by: 1.5)
                        .trim(from: 0, to: max(0.03, min(1, progress)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .animation(.easeOut(duration: 0.6), value: progress)
                }
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(foreground.opacity(0.8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(6)
                }
            }
            .foregroundStyle(foreground)
            .frame(width: 54, height: 54)
            .scaleEffect(state.hovering ? 1.06 : 1)
            .animation(.easeOut(duration: 0.12), value: state.hovering)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled && !dimmed ? 1 : 0.4)
        .onHover { state.hover($0, enabled: isEnabled) }
        .help(help)
        .accessibilityLabel(help)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    private var fill: Color {
        switch style {
        case .primary: return Color.accentColor.opacity(state.hovering ? 0.85 : 1)
        case .danger: return Color.red.opacity(state.hovering ? 0.26 : 0.15)
        case .plain: return Color.primary.opacity(state.hovering ? 0.16 : 0.08)
        case .empty: return Color.primary.opacity(state.hovering ? 0.06 : 0)
        case .solid(let color): return color.opacity(state.hovering ? 0.85 : 1)
        case .bare: return .clear
        }
    }

    private var foreground: Color {
        switch style {
        case .primary: return .white
        case .danger: return .red
        case .plain: return .primary
        case .empty: return .secondary
        case .solid, .bare: return .white
        }
    }
}

/// 아래 줄의 명령 버튼 모양: 아이콘 + 이름. 마우스를 올리면 밝아진다.
/// 앱에 넣어 둔 그림
@MainActor
enum TileArt {
    /// ComfyBox 로고
    static let comfyLogo: NSImage? = Bundle.main.url(forResource: "comfybox", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    /// PC 화면 잠그기 버튼의 자물쇠 그림
    static let lockGlyph: NSImage? = Bundle.main.url(forResource: "glyph-lock", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    /// 메시지 자리가 비어 있을 때 보여주는 물결 장식
    static let ornament: NSImage? = Bundle.main.url(forResource: "deco-wave", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
}

/// 아래 명령 버튼의 얼굴: 위쪽 타일과 같은 모양(색 바탕의 둥근 네모 + 흰 기호).
/// 마우스를 올리면 기호가 유리 너머처럼 흐려지면서 이름이 뜬다.
private struct TileFace: View {
    let title: String
    let icon: String
    var glyph: NSImage?    // 있으면 기호 대신 이 그림을 흰색으로 그린다 (따로 만든 아이콘)
    var caption: String?   // 올리지 않아도 늘 보이는 작은 글자 (예: 예약된 절전 시각)
    let tint: Color
    let hovering: Bool
    let fill: CGFloat      // 길게 누르는 동안 아래에서 차오르는 정도 (0~1)
    var disabledOpacity = 0.4
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        ZStack {
            Group {
                if let glyph {
                    Image(nsImage: glyph).renderingMode(.template).resizable().interpolation(.high).scaledToFit().frame(width: 27, height: 27)
                } else {
                    Image(systemName: icon).font(.system(size: 25, weight: .semibold))
                }
            }
                .blur(radius: hovering ? 6 : 0)
                .opacity(hovering ? 0.45 : 1)
                .scaleEffect(hovering ? 1.15 : 1)
            if hovering {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            } else if let caption {
                Text(caption)
                    .font(.system(size: 9, weight: .bold)).monospacedDigit()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 5)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .background {
            ZStack(alignment: .bottom) {
                shape.fill(LinearGradient(colors: [tint.opacity(0.82), tint], startPoint: .top, endPoint: .bottom))
                Rectangle().fill(Color.black.opacity(0.35)).frame(maxHeight: fill > 0 ? .infinity : 0)
            }
            .clipShape(shape)
        }
        .scaleEffect(hovering ? 1.04 : 1)
        .opacity(isEnabled ? 1 : disabledOpacity)
        .contentShape(Rectangle())
        .help(title)
        .accessibilityLabel(title)
    }
}

extension PCAction {
    /// 아래 버튼의 색
    var tint: Color {
        switch self {
        case .monitorOff: return Color(red: 0.36, green: 0.40, blue: 0.52)   // 차분한 청회색
        case .sleep: return .indigo
        case .restart: return .orange
        case .shutdown: return Color(red: 0.90, green: 0.26, blue: 0.24)
        }
    }
}

/// 한 번 누르면 실행되는 명령 버튼
struct Tile: View {
    let title: String
    let icon: String
    var glyph: NSImage?
    var caption: String?
    let tint: Color
    let action: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            // 비활성화된 Button은 내용물을 이미 흐리게 그리므로, 여기서는 덜 흐리게 해서 옆 버튼과 맞춘다.
            TileFace(title: title, icon: icon, glyph: glyph, caption: caption, tint: tint, hovering: state.hovering, fill: 0, disabledOpacity: 0.8)
                .animation(.easeOut(duration: 0.18), value: state.hovering)
        }
        .buttonStyle(.plain)
        .onHover { state.hover($0, enabled: isEnabled) }
    }
}

/// 1초 동안 누르고 있어야 실행되는 명령 버튼. 누르는 동안 빨간색이 아래에서 차오른다.
struct HoldTile: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void
    let onShortPress: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TileFace(title: title, icon: icon, tint: tint, hovering: state.hovering, fill: state.pressing ? 1 : 0)
            .animation(state.pressing ? .linear(duration: PressState.holdDuration) : .easeOut(duration: 0.15), value: state.pressing)
            .animation(.easeOut(duration: 0.18), value: state.hovering)
            .onHover { state.hover($0, enabled: isEnabled) }
            .onLongPressGesture(minimumDuration: PressState.holdDuration, maximumDistance: 40) {
                state.fired = true
                action()
            } onPressingChanged: { pressing in
                if pressing { state.fired = false } else if !state.fired { onShortPress() }
                state.pressing = pressing
            }
            .help("\(title): 1초 동안 길게 누르세요")
            .accessibilityLabel("\(title) (길게 누르기)")
            .accessibilityAddTraits(.isButton)
    }
}

/// 예약 절전 시간을 고르는 작은 창
struct SleepMenu: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let at = store.sleepAt {
                Text("\(at.formatted(date: .omitted, time: .shortened))에 절전 예약됨")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                row("예약 취소", role: .destructive) { store.cancelSleep(device) }
                Divider().padding(.vertical, 2)
            }
            Text(store.sleepAt == nil ? "언제 절전할까요?" : "다른 시간으로 바꾸기")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            ForEach([30, 60, 120, 240], id: \.self) { minutes in
                row(minutes < 60 ? "\(minutes)분 뒤" : "\(minutes / 60)시간 뒤") { store.scheduleSleep(device, minutes: minutes) }
            }
        }
        .padding(10)
        .frame(width: 190)
    }

    private func row(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.accessoryBar)
    }
}

// MARK: - 전원 아이콘

/// 모니터 그림이자 전원 버튼. 그림 어디를 눌러도 된다.
/// 누르면 그 아래에 "켤까요?" / "끌까요?"가 뜨고, "예"를 눌러야 실행된다.
/// 마우스를 올리면 살짝 커지고 뒤에 빛이 돌아서, 누를 수 있는 곳임을 알려준다.
/// 켜지는·꺼지는 동안에는 화면이 숨 쉬듯 밝아졌다 어두워진다.
struct PowerIcon: View {
    @EnvironmentObject var store: Store
    let device: Device
    let online: Bool
    let known: Bool
    let powering: Bool?   // true 켜지는 중, false 꺼지는 중, nil 변화 없음
    let busy: Bool
    @StateObject private var state = PressState()

    private static let size: CGFloat = 198
    private static let onImage = image("pc-on")
    private static let offImage = image("pc-off")
    private static let loadingImage = image("pc-loading")   // 빈 화면: 켜지는·꺼지는 동안 보여준다
    private static func image(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }

    private var usable: Bool { known && !busy }

    var body: some View {
        // 누르면 바로 실행하지 않고, 모니터 아래에 "켤까요?" / "끌까요?"를 띄운다.
        // (비활성화하면 그림이 흐려져 켜지는 애니메이션이 죽으므로, 누를 수 없을 땐 그냥 무시한다.)
        Button {
            if usable { store.askPower(device, turnOn: !online) }
        } label: {
            artwork
        }
        .buttonStyle(.plain)
        .onHover { state.hover($0, enabled: usable) }
        .help(online ? "누르면 PC를 끌지 묻습니다" : "누르면 PC를 켤지 묻습니다")
        .accessibilityLabel(online ? "PC 끄기" : "PC 켜기")
    }

    /// 그림: 빈 화면(로딩용)을 바닥에 깔고, 상태에 맞는 그림 하나만 그 위에 올린다.
    /// 전원이 바뀌는 동안에는 빈 화면 위에 돌아가는 고리만 보여서, 달과 해가 겹쳐 보이지 않는다.
    private var artwork: some View {
        let changing = powering != nil
        return ZStack {
            // 마우스를 올렸을 때 뒤에 도는 빛
            Circle()
                .fill(RadialGradient(colors: [(online ? Color.red : Color.accentColor).opacity(0.28), .clear],
                                     center: .center, startRadius: 30, endRadius: Self.size * 0.56))
                .frame(width: Self.size * 1.1, height: Self.size * 1.1)
                .opacity(state.hovering ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: state.hovering)

            if let off = Self.offImage, let on = Self.onImage {
                ZStack {
                    picture(Self.loadingImage ?? off)
                    picture(off)
                        .opacity(!changing && !online ? 1 : 0)
                        .animation(.easeInOut(duration: 0.35), value: changing)
                        .animation(.easeInOut(duration: 0.35), value: online)
                    picture(on)
                        .opacity(!changing && online ? 1 : 0)
                        .animation(.easeInOut(duration: 0.6), value: changing)
                        .animation(.easeInOut(duration: 0.6), value: online)
                    if changing {
                        // 화면 한가운데에서 도는 고리
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            Circle()
                                .trim(from: 0, to: 0.28)
                                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .frame(width: 26, height: 26)
                                .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1.0) * 360))
                        }
                        .offset(y: -Self.size * 0.09)   // 그림 속 화면의 가운데
                        .transition(.opacity)
                    }
                }
                .opacity(known ? 1 : 0.5)
                .scaleEffect(state.hovering ? 1.04 : 1)
                .animation(.easeOut(duration: 0.15), value: state.hovering)
            } else {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 90))
                    .foregroundStyle(online ? .green : .red)
            }
        }
        .frame(width: Self.size + 14, height: Self.size + 14)
        .contentShape(Rectangle())   // 그림 둘레의 빈 곳까지 포함해 어디를 눌러도 된다
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: Self.size, height: Self.size)
    }
}

// MARK: - PC 상태 패널

/// 창 오른쪽에 펼치는 패널: CPU · 램 · 그래픽카드 사용률과 온도
struct StatsPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let device = store.devices.first
        let online = device.map { store.status[$0.id] == .online } ?? false
        let stats = device.flatMap { store.stats[$0.id] }.flatMap { Date().timeIntervalSince($0.at) < 12 ? $0 : nil }

        VStack(alignment: .leading, spacing: 18) {
            Text("PC 상태").font(.headline)
            if online, let device {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "가동 시간", value: stats?.bootedAt.map(Self.uptime) ?? "–")
                    InfoRow(label: "연결", value: Self.connection(route: store.route, ms: store.latencyMs[device.id]))
                }
            }
            if let s = stats {
                Meter(label: "CPU", value: "\(s.cpu)%", fraction: Double(s.cpu) / 100,
                      color: Self.level(s.cpu, warn: 60, hot: 85), detail: nil)
                Meter(label: "램", value: "\(s.ramPercent)%", fraction: Double(s.ramPercent) / 100,
                      color: Self.level(s.ramPercent, warn: 75, hot: 90),
                      detail: String(format: "%.1f / %.1f GB", Double(s.ramUsedMB) / 1024, Double(s.ramTotalMB) / 1024))
                if let gpu = s.gpu {
                    Meter(label: "그래픽카드", value: "\(gpu)%", fraction: Double(gpu) / 100,
                          color: Self.level(gpu, warn: 60, hot: 85),
                          detail: s.gpuWatts.map { String(format: "%.0f W", $0) })
                }
                if let temp = s.gpuTemp {
                    Meter(label: "온도", value: "\(temp)°C", fraction: Double(temp) / 100,
                          color: Self.level(temp, warn: 70, hot: 85),
                          detail: "그래픽카드" + (s.gpuFan.map { " · 팬 \($0)%" } ?? ""))
                }
            } else {
                Text(!online ? "PC가 꺼져 있습니다."
                     : store.statsUnavailable ? "상태를 읽지 못했습니다. PC 설정 스크립트를 실행했는지, 사용자 이름이 맞는지 확인하세요."
                     : "불러오는 중…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 값이 높아질수록 초록 → 주황 → 빨강
    private static func level(_ value: Int, warn: Int, hot: Int) -> Color {
        value >= hot ? .red : value >= warn ? .orange : .green
    }

    /// 켜진 뒤 지난 시간: "12분", "3시간 12분", "2일 5시간"
    private static func uptime(since boot: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(boot) / 60))
        if minutes < 60 { return "\(minutes)분" }
        if minutes < 60 * 24 { return "\(minutes / 60)시간 \(minutes % 60)분" }
        return "\(minutes / 1440)일 \(minutes % 1440 / 60)시간"
    }

    /// 연결 품질: "직접 연결 · 7ms"
    private static func connection(route: String?, ms: Double?) -> String {
        let speed = ms.map { "\(Int($0.rounded()))ms" }
        return [route, speed].compactMap { $0 }.joined(separator: " · ").isEmpty ? "–"
            : [route, speed].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 원격 화면에 들어가지 않고 ComfyUI를 조작하는 버튼들
/// 켜져 있는 프로그램의 타일 둘레에서 천천히 밝아졌다 어두워지는 빛
@MainActor
final class GlowState: ObservableObject {
    @Published var bright = false
}

struct GlowRing: View {
    let shape: RoundedRectangle
    @StateObject private var state = GlowState()
    private static let color = Color(red: 0.45, green: 0.78, blue: 1.0)

    var body: some View {
        shape
            .stroke(Self.color, lineWidth: 2.5)
            .shadow(color: Self.color.opacity(state.bright ? 0.95 : 0.45), radius: state.bright ? 9 : 4)
            .shadow(color: Self.color.opacity(state.bright ? 0.6 : 0.2), radius: state.bright ? 5 : 2)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { state.bright = true }
            }
    }
}

/// 모니터 아래 상자에 뜨는 ComfyBox 화면: 상태 한 줄(누르면 접고 편다), ComfyUI 조작, 워크플로우 목록.
/// ComfyBox가 켜져 있는 동안 늘 있고, 종료하면 사라진다.
struct ComfyBoxPanel: View {
    @EnvironmentObject var store: Store
    // ComfyBox 로고의 두 색 (하늘색, 연보라)
    private static let sky = Color(red: 0.45, green: 0.78, blue: 1.0)
    private static let lilac = Color(red: 0.69, green: 0.62, blue: 0.93)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let generating = store.comfy?.isGenerating == true
        VStack(alignment: .leading, spacing: 10) {
            Button { store.comfyBoxExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    if let logo = TileArt.comfyLogo {
                        Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(width: 18, height: 18)
                    }
                    Text("ComfyBox").font(.subheadline.weight(.semibold))
                    Text(store.comfyBox?.answered == false ? "응답 기다리는 중…" : Self.status(store.comfy))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    // ComfyBox를 켠 뒤 지금까지 만든 수
                    Text("총 \(store.comfy?.madeSinceStart ?? 0)개")
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .help("ComfyBox를 켠 뒤 만든 결과 수")
                    Image(systemName: store.comfyBoxExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(store.comfyBoxExpanded ? "접기" : "펴기")
            // 생성 중이면 머리줄 아래에 가는 진행 막대
            if generating {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Self.sky, Self.lilac], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geo.size.width * CGFloat(min(100, max(0, store.comfyBox?.percent ?? 0))) / 100))
                    }
                }
                .frame(height: 3)
            }
            if store.comfyBoxExpanded, let comfy = store.comfy {
                ComfyControls(comfy: comfy)
            }
        }
        .padding(14)
        .background {
            ZStack {
                shape.fill(.regularMaterial)
                shape.fill(LinearGradient(colors: [Self.sky.opacity(0.14), Self.lilac.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: [Self.sky.opacity(0.45), Self.lilac.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        // 접고 펼 때는 움직임을 넣지 않는다: 창 높이는 한 번에 바뀌는데 안쪽만 따로 움직이면 통통 튀어 보인다.
        .transaction { $0.animation = nil }
    }

    /// "ComfyUI 꺼짐", "쉬는 중 · 최근 23:59", "생성 중 12:34 / 약 24:40 · 대기 2"
    private static func status(_ comfy: ComfyState?) -> String {
        guard let comfy else { return "불러오는 중…" }
        if !comfy.serverUp { return "ComfyUI 꺼짐" }
        guard comfy.isGenerating else {
            return "쉬는 중" + (comfy.lastFinished > 0 && comfy.lastSeconds > 0 ? " · 최근 " + clockText(comfy.lastSeconds) : "")
        }
        var text = "생성 중"
        if let elapsed = comfy.elapsed {
            text += " " + clockText(elapsed)
            if comfy.averageSeconds > 0 { text += " / 약 " + clockText(comfy.averageSeconds) }
        }
        if comfy.pending > 0 { text += " · 대기 \(comfy.pending)" }
        return text
    }
}

struct ComfyControls: View {
    @EnvironmentObject var store: Store
    let comfy: ComfyState

    var body: some View {
        let box = store.comfyBox
        // ComfyBox가 아는 ComfyUI 상태. ComfyBox가 켠 것이어야 생성이 ComfyBox에 잡힌다.
        let boxState = box?.answered == true ? box?.comfyUI ?? "idle" : "idle"
        let flows = (box?.flows ?? []).filter { $0.live || $0.wanted > 0 || $0.queued > 0 || $0.asked > 0 }

        VStack(alignment: .leading, spacing: 8) {
            if boxState == "starting" {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("ComfyUI 켜는 중…").font(.caption).foregroundStyle(.secondary)
                }
            } else if boxState != "running" {
                // ComfyUI가 꺼져 있거나, 켜져 있어도 ComfyBox가 모르는 상태: ComfyBox에게 켜라고 한다
                // (이미 켜져 있으면 ComfyBox가 그것을 넘겨받는다).
                Button { store.comfyDo("start") } label: { label(comfy.serverUp ? "ComfyBox에 연결" : "ComfyUI 켜기", "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .help(box?.answered == true ? "ComfyBox가 ComfyUI를 켭니다" : "ComfyBox를 실행하고 ComfyUI를 켭니다")
            } else {
                // ComfyBox 생성 탭의 간략판: ComfyUI에 열려 있는 탭마다 이름, 만든 수 / 요청한 수, − 남은 횟수 +
                if flows.isEmpty {
                    Text("ComfyUI에 열린 워크플로우 탭을 읽는 중이거나 없습니다").font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(flows) { flow in
                            FlowRow(flow: flow, percent: box?.percent ?? 0)
                            if flow.id != flows.last?.id { Divider() }
                        }
                    }
                }
                HStack(spacing: 6) {
                    if let until = box?.planUntil, until > 0 {
                        ConfirmButton(title: Self.clock(until) + "까지", icon: "repeat") { store.comfyDo("planstop") }
                            .help("연속 생성 중 · 누르면 멈춥니다 (만들고 있는 것은 끝까지 만듭니다)")
                    } else {
                        Button { store.planMenuOpen.toggle() } label: { label("연속 생성", "repeat") }
                            .disabled(!flows.contains { $0.live })
                            .popover(isPresented: $store.planMenuOpen, arrowEdge: .top) { PlanMenu(flows: flows.filter { $0.live }) }
                    }
                    ConfirmButton(title: "전체 중단", icon: "stop.fill") { store.comfyDo("stopall") }
                        .disabled(box?.hasWork != true && (box?.planUntil ?? 0) == 0)
                    ConfirmButton(title: "ComfyUI 끄기", icon: "power", tint: .red) { store.comfyDo("stop") }
                }
                // 걸어 둔 생성이 모두 끝나면 PC를 절전하거나 끈다 (ComfyBox가 PC에서 직접 하므로 이 Mac이 꺼져 있어도 된다)
                HStack(spacing: 6) {
                    Text("모두 끝나면").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    choice("그대로", value: "", count: 0, tint: .gray, current: box?.whenDone ?? "")
                    choice("절전", value: "sleep", count: 2, tint: .purple, current: box?.whenDone ?? "")
                    choice("종료", value: "shutdown", count: 1, tint: .red, current: box?.whenDone ?? "")
                }
                .help("생성이 모두 끝나면 PC를 절전(최대 절전)하거나 끕니다. 종료는 Windows가 1분 뒤 꺼집니다. 손으로 전체 중단했을 때는 하지 않습니다.")
            }
        }
        .controlSize(.small)
        .disabled(store.comfyBusy != nil && store.comfyBusy != "adjust" && store.comfyBusy != "whendone")
    }

    private func label(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).frame(maxWidth: .infinity)
    }

    /// "모두 끝나면"의 선택 단추 하나. 고른 것은 색으로 채운다.
    private func choice(_ title: String, value: String, count: Int, tint: Color, current: String) -> some View {
        let selected = current == value
        return Button { if !selected { store.comfyDo("whendone", count: count) } } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 50, height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.08))))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// PC 시계의 시각(유닉스 초)을 "오후 3:20" 또는 날짜가 다르면 "12-02 03:20"으로
    private static func clock(_ unix: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(unix))
        return Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
    }
}

/// 워크플로우 한 줄: 이름과 현황(만든 수 / 요청한 수, 생성 중이면 진행률, 개당 평균), 오른쪽에 − 남은 횟수 +
/// 숫자를 두 번 누르면 직접 써넣을 수 있다.
struct FlowRow: View {
    @EnvironmentObject var store: Store
    let flow: ComfyFlow
    let percent: Int
    @FocusState private var typing: Bool

    var body: some View {
        let wanted = store.shownRuns(flow)
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(flow.name).font(.caption).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption2).monospacedDigit().foregroundStyle(flow.running ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 4)
            step("minus", help: "한 번 줄이기", disabled: wanted <= 0) { store.adjustRuns(flow, by: -1) }
            if store.comfyEditingFlow == flow.id {
                // 평소 숫자와 같은 자리, 같은 너비, 같은 글자로 둬서 누르는 순간 밀려 보이지 않게 한다.
                TextField("", text: $store.comfyEditingText)
                    .textFieldStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .frame(width: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.18)).padding(.vertical, -2))
                    .focused($typing)
                    .onAppear { typing = true }
                    .onSubmit { commit() }
                    .onExitCommand { store.comfyEditingFlow = nil }
            } else {
                Text("\(wanted)").font(.callout.weight(wanted > 0 ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(wanted > 0 ? .primary : .secondary)
                    .frame(width: 26)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard flow.live else { return }
                        store.comfyEditingText = "\(wanted)"
                        store.comfyEditingFlow = flow.id
                    }
                    .help("두 번 누르면 숫자를 직접 써넣습니다 (Return으로 정하고, 다른 곳을 누르면 그만둡니다)")
            }
            step("plus", help: "한 번 더 생성", disabled: !flow.live || wanted >= 99) { store.adjustRuns(flow, by: 1) }
        }
        .padding(.vertical, 4)
    }

    /// 써넣은 숫자를 남은 횟수로 정한다 (0~99). 숫자가 아니면 그대로 둔다.
    private func commit() {
        if let value = Int(store.comfyEditingText.trimmed) { store.setRuns(flow, to: value) }
        store.comfyEditingFlow = nil
    }

    /// 테두리 없는 작은 − / + 단추
    private func step(_ symbol: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
        .disabled(disabled)
        .help(help)
    }

    /// "2/5 완료 · 생성 중 37% · 개당 1:19"
    private var detail: String {
        var parts: [String] = []
        if flow.asked > 0 { parts.append("\(flow.got)/\(flow.asked) 완료") }
        if flow.running { parts.append("생성 중 \(percent)%") }
        else if flow.queued > 0 { parts.append("대기 \(flow.queued)") }
        if flow.averageSeconds > 0 { parts.append("개당 " + clockText(flow.averageSeconds)) }
        if !flow.live { parts.append("탭 닫힘") }
        return parts.isEmpty ? "아직 만든 적 없음" : parts.joined(separator: " · ")
    }
}

/// 연속 생성을 고르는 작은 창: 무엇을(한 워크플로우만 / 열린 것을 차례로), 얼마 동안
struct PlanMenu: View {
    @EnvironmentObject var store: Store
    let flows: [ComfyFlow]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("무엇을 계속 만들까요?").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            row("열린 워크플로우를 차례로", checked: store.planTarget.isEmpty || !flows.contains { $0.id == store.planTarget }) { store.planTarget = "" }
            ForEach(flows) { flow in
                row(flow.name, checked: store.planTarget == flow.id) { store.planTarget = flow.id }
            }
            Divider().padding(.vertical, 2)
            Text("얼마 동안?").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            HStack(spacing: 4) {
                ForEach([1, 2, 4, 8, 12], id: \.self) { hours in
                    Button("\(hours)시간") { store.startPlan(minutes: hours * 60) }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 8)
        }
        .padding(10)
        .frame(width: 270)
    }

    private func row(_ title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(checked ? 1 : 0)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
        }
        .buttonStyle(.accessoryBar)
    }
}

/// 한 번 누르면 "정말요?"로 바뀌고, 다시 눌러야 실행되는 버튼 (되돌릴 수 없는 동작용). 4초 뒤 원래대로 돌아간다.
@MainActor
final class ConfirmState: ObservableObject {
    @Published var armed = false
    private var task: Task<Void, Never>?

    func arm() {
        armed = true
        task?.cancel()
        task = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { armed = false }
        }
    }

    func disarm() {
        task?.cancel()
        armed = false
    }
}

struct ConfirmButton: View {
    let title: String
    let icon: String
    var tint: Color?   // 평소에도 입혀 둘 색 (예: 끄기 버튼의 빨간색)
    let action: () -> Void
    @StateObject private var state = ConfirmState()

    var body: some View {
        Button {
            if state.armed {
                state.disarm()
                action()
            } else {
                state.arm()
            }
        } label: {
            Label(state.armed ? "정말요? 한 번 더" : title, systemImage: state.armed ? "exclamationmark.triangle.fill" : icon)
                .frame(maxWidth: .infinity)
        }
        .tint(state.armed ? .red : tint)
        .foregroundStyle(tint != nil && !state.armed ? AnyShapeStyle(tint!) : AnyShapeStyle(.primary))
    }
}

/// 이름과 값만 있는 한 줄
struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline).monospacedDigit()
        }
    }
}

/// 이름, 값, 막대 한 줄
struct Meter: View {
    let label: String
    let value: String
    let fraction: Double
    let color: Color
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Text(value)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: max(0, min(1, fraction)))
                .tint(color)
                .animation(.easeOut(duration: 0.6), value: fraction)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 설정 창

/// 설정 창이 편집하는 값 (이 SDK에서는 @State 대신 관찰 객체로 둔다)
@MainActor
final class EditorModel: ObservableObject {
    @Published var device: Device
    @Published var portText: String
    @Published var note: String?
    init(device: Device) {
        self.device = device
        self.portText = device.port == 3389 ? "" : String(device.port)
    }
}

struct DeviceEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m: EditorModel

    init(device: Device) {
        _m = StateObject(wrappedValue: EditorModel(device: device))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("이름", text: $m.device.name, prompt: Text("예: 집 데스크톱"))
                    TextField("주소", text: $m.device.host, prompt: Text("Windows App에 저장한 PC 이름"))
                    TextField("RDP 포트", text: $m.portText, prompt: Text("3389"))
                    TextField("사용자 이름", text: $m.device.username, prompt: Text("Windows 계정 · PC 명령에 필요"))
                } footer: {
                    footnote("주소는 Windows App에 저장해 둔 PC의 이름과 같아야 합니다.")
                }
                Section {
                    Toggle("PC가 켜지면 상태 패널 자동으로 열기", isOn: $store.autoOpenStats)
                    Toggle("Dock에서 숨기기 (메뉴 막대 아이콘으로만 사용)", isOn: $store.hideFromDock)
                    Toggle("Mac을 켤 때 자동으로 실행", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
                }
                Section {
                    SecureField(store.hasLock ? "새 비밀번호" : "비밀번호", text: $store.lockNew)
                    SecureField("한 번 더", text: $store.lockConfirm)
                    HStack {
                        Button(store.hasLock ? "비밀번호 바꾸기" : "잠금 저장") { store.saveLock() }
                        if store.hasLock {
                            Button("잠금 없애기", role: .destructive) { store.removeLock() }
                        }
                        Spacer()
                        if !store.lockNote.isEmpty {
                            Text(store.lockNote).font(.caption).foregroundStyle(.red)
                        }
                    }
                    Picker("자동 잠금", selection: $store.autoLockMinutes) {
                        Text("안 함").tag(0)
                        Text("1분 뒤").tag(1)
                        Text("5분 뒤").tag(5)
                        Text("10분 뒤").tag(10)
                        Text("30분 뒤").tag(30)
                    }
                    .disabled(!store.hasLock)
                    Toggle("창을 닫으면 잠그기", isOn: $store.lockOnClose)
                        .disabled(!store.hasLock)
                } header: {
                    Text("앱 잠금")
                }
                Section {
                    TextField("MAC 주소", text: $m.device.mac, prompt: Text("AA:BB:CC:DD:EE:FF"))
                    TextField("중계 공유기", text: $m.device.wolRelay, prompt: Text("선택 · 예: 192.168.8.1"))
                } header: {
                    Text("켜기 (Wake-on-LAN)")
                } footer: {
                    footnote(m.note ?? "중계 공유기를 넣으면 그 공유기가 PC에 켜기 신호를 보냅니다. 비워 두면 이 Mac이 있는 네트워크에 직접 보냅니다.")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("PC 설정 스크립트 복사") { store.copySetupScript() }
                    .help("PC의 관리자 PowerShell에 붙여넣어 한 번 실행합니다")
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("저장") { saveAndClose() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(m.device.host.trimmed.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 360)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func saveAndClose() {
        m.device.host = m.device.host.trimmed
        m.device.username = m.device.username.trimmed
        m.device.wolRelay = m.device.wolRelay.trimmed
        m.device.port = Int(m.portText.trimmed).flatMap { (1...65535).contains($0) ? $0 : nil } ?? 3389
        if !m.device.mac.trimmed.isEmpty {
            guard let formatted = WoL.formatMAC(m.device.mac) else {
                m.note = "MAC 주소 형식이 올바르지 않습니다. 예: AA:BB:CC:DD:EE:FF"
                return
            }
            m.device.mac = formatted
        } else {
            m.device.mac = ""
        }
        store.upsert(m.device)
        dismiss()
    }
}

// MARK: - 즐겨찾는 프로그램 창

/// 프로그램 하나를 추가하거나 고치는 작은 창 (PC 설정과는 따로 뜬다)
@MainActor
final class AppEditorModel: ObservableObject {
    @Published var app: FavoriteApp
    init(app: FavoriteApp) { self.app = app }
}

struct AppEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m: AppEditorModel
    let isNew: Bool

    init(app: FavoriteApp, isNew: Bool) {
        _m = StateObject(wrappedValue: AppEditorModel(app: app))
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("이름", text: $m.app.name, prompt: Text("예: comfybox, NAS"))
                    TextField("경로", text: $m.app.path, prompt: Text("C:\\…\\프로그램.exe, https://…, /Applications/…"))
                } header: {
                    Text(isNew ? "바로가기 추가" : "바로가기 편집")
                } footer: {
                    Text("PC 프로그램이면 PC에서의 경로를 넣습니다 (탐색기에서 Shift + 오른쪽 클릭 → \"경로로 복사\"). 웹 주소(https://…)는 이 Mac의 브라우저로, /Applications/앱이름.app 은 이 Mac의 앱으로 엽니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew {
                    Button("삭제", role: .destructive) {
                        store.requestDelete(m.app)   // 잠금이 있으면 창을 닫은 뒤 모니터 아래에서 비밀번호를 묻는다
                        dismiss()
                    }
                }
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "추가" : "저장") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(m.app.path.trimmed.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 340)
    }

    private func save() {
        var app = m.app
        // 붙여넣은 경로의 따옴표를 떼고, 이름을 비워 두면 파일 이름(확장자 제외)을 쓴다.
        app.path = app.path.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        app.name = app.name.trimmed
        if app.name.isEmpty {
            if app.isLink, let host = URL(string: app.path)?.host {
                app.name = host
            } else if app.isMacItem {
                app.name = URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent
            } else {
                let file = app.path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? app.path
                app.name = file.split(separator: ".").first.map(String.init) ?? file
            }
        }
        store.saveApp(app)
        dismiss()
    }
}

// MARK: - 메뉴 막대

struct MenuBarContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let d = store.devices.first {
            let online = store.status[d.id] == .online
            let connected = online && store.connected[d.id] == true
            let idle = store.busy[d.id] == nil
            Text("\(d.title) · \(store.locked ? "잠김" : store.busy[d.id] ?? (connected ? "화면 연결됨" : online ? "켜짐" : "꺼짐"))")
            Group {
                if connected {
                    Button("PC 화면 보기") { store.connect(d) }
                    Button("연결 해제") { store.disconnect(d) }
                } else if online {
                    Button("화면 연결") { store.connect(d) }
                } else {
                    Button("켜고 연결") { store.wakeAndConnect(d) }
                    Button("켜기만") { store.wake(d) }
                }
                if online {
                    Divider()
                    ForEach(PCAction.allCases) { action in
                        Button(action.label + (action.needsConfirm ? "…" : "")) { store.run(action, on: d, confirm: true) }
                    }
                }
            }
            .disabled(!idle || store.locked)   // 잠겨 있으면 메뉴 막대에서도 조작할 수 없다
            Divider()
        }
        Toggle("Dock에서 숨기기", isOn: $store.hideFromDock)
        Button("원격 센터 열기") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
