// 키 복구·PC 재설치 안내 화면과 그 화면의 진행 상태입니다.
import SwiftUI

/// 복구 화면의 진행 상태와 결과를 보관합니다.
@MainActor
private final class RecoveryModel: ObservableObject {
    @Published var status = KeySetup.status
    @Published var busy = false
    @Published var result: KeySetup.Outcome?
    @Published var confirming = false

    func perform(_ operation: @escaping () async -> KeySetup.Outcome) {
        guard !busy else { return }
        busy = true
        result = nil
        Task { [weak self] in
            let result = await operation()
            self?.status = KeySetup.status
            self?.result = result
            self?.busy = false
            ActivityLog.shared.add(result.message, isError: !result.succeeded)
        }
    }
}

/// 설정 창에서 새 Mac이나 Windows 재설치 뒤의 복구를 안내합니다.
@MainActor
struct RecoverySection: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = RecoveryModel()

    var body: some View {
        Section {
            Label(KeySetup.statusText, systemImage: model.status == .ok ? "checkmark.shield" : "key")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            if model.status == .missing {
                if KeySetup.hasPrivateKey, !KeySetup.hasPublicKey {
                    Button("공개 키 복구") { model.perform { await KeySetup.restorePublicKey() } }
                } else {
                    Button("키 만들기") { model.perform { await KeySetup.generate() } }.disabled(!KeySetup.canGenerate)
                }
            }
            if model.status == .wrongPermissions {
                Button("키 권한 고치기") { model.perform { KeySetup.fixPermissions() } }
            }
            Button("PC 설정 스크립트 복사") { store.copySetupScript() }
                .disabled(model.status != .ok)
            Button("연결 시험") {
                if let device = store.devices.first { model.perform { await KeySetup.testLogin(device: device) } }
            }
            .disabled(store.devices.first == nil || model.status != .ok)
            Button("PC를 다시 설치했을 때…") { model.confirming = true }
                .disabled(store.devices.first?.host.trimmed.isEmpty != false)
            if model.busy { ProgressView("확인하는 중…").controlSize(.small) }
            if let result = model.result {
                Text(result.message).font(.caption)
                    .foregroundStyle(result.succeeded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("새 Mac · 재설치 복구")
        } footer: {
            Text("키를 만든 뒤 스크립트를 PC의 관리자 PowerShell에서 실행하세요. 주소나 사용자 이름을 바꿨다면 먼저 저장하고 다시 열어 연결을 시험하세요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.busy)
        .onAppear { model.status = KeySetup.status }
        .alert("PC를 직접 다시 설치했나요?", isPresented: $model.confirming) {
            Button("예전 PC 신원 기록 지우기", role: .destructive) {
                if let device = store.devices.first { model.perform { await KeySetup.forgetHostKey(host: device.host) } }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("저장한 PC 주소의 예전 신원 기록만 지웁니다. 다음 연결 때 새 신원을 받아들이므로, Windows를 직접 다시 설치한 경우에만 사용하세요. 이 Mac의 연결 키는 그대로 둡니다.")
        }
    }
}
