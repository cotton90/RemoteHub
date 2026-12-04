// 앱 잠금 화면과 삭제 전 비밀번호 확인 입력 칸입니다.
import SwiftUI

/// 잠긴 앱에서 비밀번호와 필요한 최소 상태만 보여줍니다.
struct LockView: View {
    @EnvironmentObject var store: Store
    @FocusState private var typing: Bool
    @StateObject private var lockHover = PressState()

    var body: some View {
        ZStack {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 300, height: 300)
                .opacity(0.13)
                .blur(radius: 1.5)
            VStack(spacing: 12) {
                Spacer()
                unlockButton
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

    /// 자물쇠를 누르면 (엔터를 친 것처럼) 넣은 비밀번호로 잠금을 푼다.
    private var unlockButton: some View {
        Button {
            store.tryUnlock()
            typing = true
        } label: {
            Group {
                if let glyph = TileArt.lockGlyph {
                    Image(nsImage: glyph).renderingMode(.template).resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName: "lock.fill").resizable().scaledToFit()
                }
            }
            .frame(width: 22, height: 22)
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.85, green: 0.62, blue: 0.18)))
            .scaleEffect(lockHover.hovering ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: lockHover.hovering)
        }
        .buttonStyle(.plain)
        .onHover { lockHover.hover($0, enabled: true) }
        .help("잠금 풀기")
        .accessibilityLabel("잠금 풀기")
    }

    // 잠긴 화면에는 작업 이름을 노출하지 않는다.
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
        // 진행 중인 작업은 이미 지난 만큼 예상 시간에서 뺀다.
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

    private static func span(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s)초" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded()))분" }
        return "\(s / 3600)시간 \(s % 3600 / 60)분"
    }
}

/// 바로가기를 삭제하기 전에 앱 잠금 비밀번호를 확인하는 입력 칸입니다.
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
