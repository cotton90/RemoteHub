// PC 설정과 바로가기 편집 화면 및 편집 중인 값을 보관합니다.
import SwiftUI

/// 저장하기 전까지 PC 설정 창의 편집값을 보관합니다.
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

/// PC 연결 정보와 앱 사용 설정을 편집하는 창입니다.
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
                NASSettingsSection()
                RecoverySection()
            }
            .formStyle(.grouped)
            Divider()
            HStack {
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

/// 저장하기 전까지 바로가기의 편집값을 보관합니다.
@MainActor
final class AppEditorModel: ObservableObject {
    @Published var app: FavoriteApp
    init(app: FavoriteApp) { self.app = app }
}

/// PC 프로그램·웹 주소·Mac 앱 바로가기를 편집하는 창입니다.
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
                        // 비밀번호 확인은 편집 창을 닫은 뒤 메인 창에서 받는다.
                        store.requestDelete(m.app)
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
        // 탐색기의 ‘경로로 복사’가 붙인 따옴표는 실행 경로에서 뺀다.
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
