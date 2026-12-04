// 메인 창의 화면 구성과 오른쪽 위 도구 버튼을 모았습니다.
import SwiftUI

/// 잠금 상태에 따라 메인 화면을 바꾸고 보조 패널을 배치합니다.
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
        .fixedSize(horizontal: false, vertical: true)
        .ignoresSafeArea(.container, edges: .top)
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
        .preferredColorScheme(pcIsOn ? .light : .dark)
        .background(AppearanceFade(light: pcIsOn))
        .background(WindowDragFix())
    }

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
                // 오류가 없어도 자리를 남겨 창 높이가 흔들리지 않게 한다.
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

            // 연결 진단은 PC가 안 보일 때도 필요하다.
            if store.showStats {
                Divider()
                StatsPanel()
                    .frame(width: 210)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
    }

    private var cornerButtons: some View {
            HStack(spacing: 8) {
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
                if store.hasLock {
                    CornerButton(symbol: "lock", glow: .yellow, help: "지금 잠그기", label: "잠그기") { store.lockNow() }
                }
                CornerButton(symbol: "gearshape", glow: Color(white: 0.62), help: "PC 설정", label: "설정") {
                    store.editing = store.devices.first ?? Device()
                }
                CornerButton(symbol: "waveform.path.ecg", glow: .mint,
                             help: store.showStats ? "PC 상태와 도구 접기" : "PC 상태와 도구 펼치기",
                             label: "PC 상태") {
                    withAnimation(.easeInOut(duration: 0.2)) { store.showStats.toggle() }
                }
            }
            .padding(.trailing, 11)
            .padding(.top, 6)
            .ignoresSafeArea(.container, edges: .top)
    }

    private var pcIsOn: Bool {
        store.devices.first.map { store.status[$0.id] == .online } ?? false
    }
}

/// 메인 창 오른쪽 위에 놓는 작은 도구 버튼입니다.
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
