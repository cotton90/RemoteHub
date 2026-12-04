// 연결 문제를 단계별로 확인하고 결과를 정리합니다.
import Foundation
import Combine
import AppKit
import ApplicationServices

/// 연결 진단 한 단계의 결과와 다음에 할 일을 담습니다.
struct DiagnosisStep: Identifiable {
    /// 진단 단계가 진행 중인지, 정상인지, 확인이 필요한지 구분합니다.
    enum State { case checking, ok, warning, failed }
    let id: String
    let title: String
    var state: State
    var detail: String
    var suggestedFix: String?
}

/// PC를 깨우거나 설정을 바꾸지 않고 연결 문제를 차례로 확인합니다.
@MainActor
final class Diagnosis: ObservableObject {
    @Published private(set) var steps: [DiagnosisStep] = []
    @Published private(set) var running = false
    private var task: Task<Void, Never>?
    private var generation = UUID()

    private static let checks = [
        ("tailscale", "이 Mac의 Tailscale"), ("peer", "PC의 Tailscale 연결"),
        ("rdp", "원격 화면 통신"), ("ssh", "PC 명령 통신"), ("login", "SSH 로그인"),
        ("helpers", "PC 설정 작업"), ("windows", "Windows App"), ("accessibility", "손쉬운 사용 권한"),
    ]

    deinit { task?.cancel() }

    func run(device: Device) {
        guard !running else { return }
        let token = UUID()
        generation = token
        running = true
        steps = Self.checks.map { DiagnosisStep(id: $0.0, title: $0.1, state: .checking, detail: "확인 순서를 기다리는 중…") }
        task = Task { [weak self] in
            await Self.check(device: device) { [weak self] id, state, detail, fix in
                guard !Task.isCancelled, let self, self.generation == token,
                      let index = self.steps.firstIndex(where: { $0.id == id }) else { return }
                self.steps[index].state = state
                self.steps[index].detail = detail
                self.steps[index].suggestedFix = fix
            }
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.running = false
            self?.task = nil
        }
    }

    // 팝오버를 닫으면 다음 검사를 시작하지 않고, 진행 중인 확인의 결과는 버린다.
    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        running = false
    }

    var plainText: String {
        (["원격 센터 연결 확인"] + steps.map { step in
            let state: String
            switch step.state {
            case .checking: state = "확인 중"
            case .ok: state = "정상"
            case .warning: state = "확인 필요"
            case .failed: state = "실패"
            }
            return "[\(state)] \(step.title): \(step.detail)" + (step.suggestedFix.map { "\n  다음 할 일: " + $0 } ?? "")
        }).joined(separator: "\n")
    }

    /// 이 Mac의 Tailscale 상태와 기기 목록을 읽는 형식입니다.
    private struct Tailnet: Decodable {
        let BackendState: String
        let Peer: [String: PeerInfo]?
    }

    /// 저장한 PC 주소와 Tailscale 기기를 대조할 정보를 담습니다.
    private struct PeerInfo: Decodable {
        let HostName: String?
        let DNSName: String?
        let TailscaleIPs: [String]?
        let Online: Bool?

        func matches(_ host: String) -> Bool {
            func normal(_ value: String) -> String { value.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            let wanted = normal(host), dns = normal(DNSName ?? "")
            guard !wanted.isEmpty else { return false }
            return normal(HostName ?? "") == wanted || dns == wanted
                || (!wanted.contains(".") && dns.split(separator: ".").first.map(String.init) == wanted)
                || (TailscaleIPs ?? []).contains { normal($0) == wanted }
        }
    }

    private static func check(device: Device,
                              update: @escaping (String, DiagnosisStep.State, String, String?) -> Void) async {
        guard !Task.isCancelled else { return }
        let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        var tailnet: Tailnet?
        update("tailscale", .checking, "이 Mac의 연결을 확인하는 중…", nil)
        if !FileManager.default.isExecutableFile(atPath: cli) {
            update("tailscale", .failed, "Tailscale을 찾지 못했습니다.", "Tailscale을 응용 프로그램 폴더에 설치하고 로그인해 주세요.")
        } else {
            let result = await runProcess(cli, ["status", "--json"], capture: .stdout, timeout: 5)
            guard !Task.isCancelled else { return }
            if result.status == 0, let data = result.output.data(using: .utf8),
               let value = try? JSONDecoder().decode(Tailnet.self, from: data) {
                if value.BackendState == "Running" {
                    tailnet = value
                    update("tailscale", .ok, "이 Mac의 Tailscale이 켜져 있습니다.", nil)
                } else {
                    update("tailscale", .failed, "이 Mac의 Tailscale이 연결되어 있지 않습니다.", "Tailscale 앱에서 로그인하고 연결을 켜 주세요.")
                }
            } else {
                update("tailscale", .failed, "Tailscale 상태를 읽지 못했습니다.", "Tailscale 앱을 열어 연결 상태를 확인한 뒤 다시 확인하세요.")
            }
        }

        var peerOnline = false
        if let tailnet {
            let matches = (tailnet.Peer ?? [:]).values.filter { $0.matches(device.host) }
            if matches.count == 1, let peer = matches.first {
                if peer.Online == true {
                    peerOnline = true
                    update("peer", .ok, "PC가 Tailscale에 연결되어 있습니다.", nil)
                } else {
                    update("peer", .warning, "PC의 현재 연결을 확인할 수 없습니다.", "PC 전원과 PC의 Tailscale을 확인하세요. 이 검사에서는 PC를 깨우지 않습니다.")
                }
            } else {
                update("peer", .failed, matches.isEmpty ? "저장한 주소의 PC가 목록에 없습니다." : "같은 이름의 PC가 여러 대 있습니다.",
                       "PC 설정의 주소를 Tailscale에 표시된 PC 주소와 맞춰 저장하세요.")
            }
        } else {
            update("peer", .warning, "Tailscale 연결을 먼저 확인해야 합니다.", nil)
        }
        guard !Task.isCancelled else { return }

        var sshReachable = false
        if peerOnline {
            update("rdp", .checking, "원격 화면 포트에 연결해 보는 중…", nil)
            let rdp = await connectTime(host: device.host, port: device.port, timeout: 3)
            guard !Task.isCancelled else { return }
            update("rdp", rdp == nil ? .failed : .ok, rdp == nil ? "원격 화면 포트에 연결할 수 없습니다." : "원격 화면 포트에 연결할 수 있습니다.",
                   rdp == nil ? "PC의 원격 데스크톱 설정과 저장한 RDP 포트를 확인하세요." : nil)
            // 원격 화면이 막혀도 SSH 명령 통신은 따로 확인할 수 있다.
            update("ssh", .checking, "PC 명령 포트에 연결해 보는 중…", nil)
            sshReachable = await connectTime(host: device.host, port: 22, timeout: 3) != nil
            guard !Task.isCancelled else { return }
            update("ssh", sshReachable ? .ok : .failed, sshReachable ? "PC 명령 포트에 연결할 수 있습니다." : "PC 명령 포트에 연결할 수 없습니다.",
                   sshReachable ? nil : "PC 설정 스크립트를 다시 실행하세요. SSH 서비스와 방화벽을 준비합니다.")
        } else {
            update("rdp", .warning, "PC가 Tailscale에 연결된 뒤 확인할 수 있습니다.", nil)
            update("ssh", .warning, "PC가 Tailscale에 연결된 뒤 확인할 수 있습니다.", nil)
        }

        var loggedIn = false
        if sshReachable {
            update("login", .checking, "이 Mac의 연결 키로 로그인하는 중…", nil)
            let result = await KeySetup.testLogin(device: device)
            guard !Task.isCancelled else { return }
            loggedIn = result.succeeded
            update("login", loggedIn ? .ok : .failed, result.message,
                   loggedIn ? nil : "설정의 ‘새 Mac · 재설치 복구’에서 키와 저장한 사용자 이름을 확인하세요.")
        } else {
            update("login", .warning, "PC 명령 포트가 연결되지 않아 로그인 시험을 건너뛰었습니다.", nil)
        }

        if loggedIn {
            update("helpers", .checking, "PC에 등록한 작업을 확인하는 중…", nil)
            let script = """
            $missing = $false
            foreach ($name in @('RemoteHubMonitorOff', 'RemoteHubGuard')) {
              & schtasks.exe /query /tn $name *> $null
              if ($LASTEXITCODE -ne 0) { $missing = $true }
            }
            if ($missing) { exit 3 }
            exit 0
            """
            let result = await runSSH(key: AppPaths.keyPath, knownHosts: AppPaths.knownHostsPath,
                                      user: device.username.trimmed, host: device.host.trimmed, command: powershellCommand(script))
            guard !Task.isCancelled else { return }
            update("helpers", result.status == 0 ? .ok : .failed,
                   result.status == 0 ? "모니터 끄기와 모니터 지킴이 작업이 등록되어 있습니다." : "필요한 PC 작업을 확인하지 못했습니다.",
                   result.status == 0 ? nil : "PC 설정 스크립트를 다시 실행하세요.")
        } else {
            update("helpers", .warning, "PC 로그인 뒤에 설정 작업을 확인할 수 있습니다.", nil)
        }
        guard !Task.isCancelled else { return }

        // Mac 안의 확인은 PC 연결 실패와 무관하게 할 수 있다.
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: WindowsApp.bundleID) != nil
        update("windows", installed ? .ok : .failed, installed ? "Windows App이 설치되어 있습니다." : "Windows App을 찾지 못했습니다.",
               installed ? nil : "Windows App을 설치하고 원격으로 사용할 PC를 저장해 주세요.")
        let accessible = AXIsProcessTrusted()
        update("accessibility", accessible ? .ok : .failed,
               accessible ? "Windows App을 조작할 권한이 있습니다." : "손쉬운 사용 권한이 꺼져 있습니다.",
               accessible ? nil : "시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 RemoteHub를 켜 주세요.")
    }
}
