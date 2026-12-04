// PC 조작 화면의 전원·연결·바로가기와 안내 영역을 모았습니다.
import SwiftUI

/// PC 전원, 원격 연결, 바로가기와 주요 명령을 한 화면에 배치합니다.
struct PCPanel: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        let reach = store.status[device.id] ?? .unknown
        let online = reach == .online
        let connected = online && store.connected[device.id] == true
        let progress = store.busy[device.id]
        let message = progress ?? store.hint ?? (store.comfyBoxRunning ? nil : Self.comfyLine(store.comfy))
        let quiet = message == nil && store.powerQuestion[device.id] == nil && !store.comfyQuitQuestion && !store.tailscaleOff
            && !(store.wakeConnectQuestion && !online) && store.deleteTarget == nil && !(store.screenWarning && online)
            && store.newDevices.isEmpty

        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                PowerIcon(device: device, online: online, known: reach != .unknown,
                          powering: store.powering[device.id], busy: progress != nil)
                LazyVGrid(columns: [GridItem(.fixed(54), spacing: 10), GridItem(.fixed(54))], spacing: 10) {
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
                    ForEach(device.apps) { app in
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
                                if app.isComfyBox { store.showHint("PC가 꺼져 있습니다") } else { store.editingApp = app }
                            } else if boxOn {
                                store.askComfyQuit()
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
                        // 종료하면 생성 중인 작업도 멈추므로 확인 문구에 함께 알린다.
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
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.primary.opacity(quiet ? 0 : 0.045)))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.primary.opacity(quiet ? 0 : 0.07)))
            .animation(.easeOut(duration: 0.2), value: quiet)
            .animation(.easeOut(duration: 0.15), value: store.powerQuestion[device.id])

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
                // 상태를 모르면 잠겼다고 단정하지 않고 잠금 버튼을 쓸 수 있게 둔다.
                Tile(title: store.lockingPC ? "잠그는 중…" : store.screenLocked == true ? "PC 화면 잠김" : "PC 화면 잠그기",
                     icon: "lock.fill", glyph: TileArt.lockGlyph, tint: Color(red: 0.85, green: 0.62, blue: 0.18)) {
                    store.lockPC()
                }
                .disabled(store.screenLocked == true || store.lockingPC)
            }
            .disabled(!online || progress != nil)
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }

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

    private static let comfyIcon: NSImage? = Bundle.main.url(forResource: "comfybox", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    private static let comfyPlate = Color(red: 0.13, green: 0.14, blue: 0.20)

    private static func plate(for name: String) -> Color {
        let palette: [Color] = [.teal, .indigo, .orange, .pink, .green, .purple]
        let sum = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 9973 }
        return palette[sum % palette.count]
    }

    private static func macIcon(_ path: String) -> NSImage? {
        let p = path.trimmed
        return FileManager.default.fileExists(atPath: p) ? NSWorkspace.shared.icon(forFile: p) : nil
    }
}
