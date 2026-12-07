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

        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                PowerIcon(device: device, online: online, known: reach != .unknown,
                          powering: store.powering[device.id], busy: progress != nil)
                LazyVGrid(columns: [GridItem(.fixed(54), spacing: 10), GridItem(.fixed(54))], spacing: 10) {
                    SquareTile(symbol: connected ? "macwindow.on.rectangle" : "macwindow.and.cursorarrow",
                               text: nil, style: .primary, dimmed: reach == .offline,
                               help: connected ? "PC 화면을 이 모니터로 가져오기" : online ? "원격 접속" : "PC가 꺼져 있습니다 · 누르면 켜고 접속할지 묻습니다") {
                        if connected { store.bringSessionHere() } else if online { store.connect(device) } else { store.askWakeConnect(device) }
                    }
                    .disabled(progress != nil || reach == .unknown)
                    if connected {
                        SquareTile(symbol: "xmark", text: nil, style: .danger, help: "원격 접속 끊기") {
                            store.disconnect(device)
                        }
                        .disabled(progress != nil)
                    }
                    ForEach(device.apps) { app in
                        Group {
                            if app.isNAS {
                                NASShortcutTile(app: app, device: device, tint: Self.plate(for: app.name))
                            } else {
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
                            }
                        }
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

            PanelMessageRow(device: device)

            if online, store.comfyBoxRunning, store.comfyBoxApp != nil {
                ComfyBoxPanel()
            }

            Divider()

            ActionTiles(device: device)
                .disabled(!online || progress != nil)
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 14)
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
