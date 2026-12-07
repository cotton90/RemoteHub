// PC와 NAS의 질문·진행 안내를 한 자리에 모아 우선순위를 유지합니다.
import SwiftUI

/// PC의 확인 질문을 먼저 보여 주고, 남은 자리에 NAS 상태나 평소 물결을 표시합니다.
struct PanelMessageRow: View {
    @EnvironmentObject var store: Store
    let device: Device

    var body: some View {
        let reach = store.status[device.id] ?? .unknown
        let online = reach == .online
        let connected = online && store.connected[device.id] == true
        let progress = store.busy[device.id]
        let visibleProgress = progress ?? store.nasBusy
        let message = visibleProgress ?? store.hint ?? (store.comfyBoxRunning ? nil : Self.comfyLine(store.comfy))
        let quiet = message == nil && store.powerQuestion[device.id] == nil && !store.comfyQuitQuestion && !store.tailscaleOff
            && !(store.wakeConnectQuestion && !online) && store.deleteTarget == nil && !(store.screenWarning && online)
            && store.newDevices.isEmpty && !store.nasQuestion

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
            } else if store.nasQuestion {
                HStack(spacing: 10) {
                    Text("NAS를 켤까요?").font(.callout.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Button("예") { store.answerNASWake(yes: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("아니요") { store.answerNASWake(yes: false) }
                        .keyboardShortcut(.cancelAction)
                }
                .controlSize(.small)
                .transition(.opacity)
            } else if store.tailscaleOff, progress == nil, store.nasBusy == nil {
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
                        if visibleProgress != nil { ProgressView().controlSize(.small) }
                        Text(message)
                            .font(.callout.weight(visibleProgress != nil ? .medium : .regular))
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
        .animation(.easeOut(duration: 0.15), value: store.nasQuestion)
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
}
