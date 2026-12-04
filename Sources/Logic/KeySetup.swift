// 앱 저장 경로와 SSH 연결 키의 생성·복구·확인을 담당합니다.
import Foundation

/// 설정과 키가 서로 다른 곳에 생기지 않도록 공통 저장 경로를 제공합니다.
enum AppPaths {
    static let dir: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RemoteHub", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }()
    static var keyPath: String { dir.appendingPathComponent("id_ed25519").path }
    static var publicKeyPath: String { dir.appendingPathComponent("id_ed25519.pub").path }
    static var knownHostsPath: String { dir.appendingPathComponent("known_hosts").path }
}

/// 기존 키를 보존하면서 연결 키 생성·복구·로그인 확인을 돕습니다.
enum KeySetup {
    /// 키의 준비 여부와 파일 권한 상태를 구분합니다.
    enum Status { case missing, ok, wrongPermissions }
    /// 복구 작업의 성공 여부와 사용자에게 보여줄 설명을 담습니다.
    struct Outcome {
        let succeeded: Bool
        let message: String
    }

    private static func exists(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    static var hasPrivateKey: Bool { exists(AppPaths.keyPath) }
    static var hasPublicKey: Bool { exists(AppPaths.publicKeyPath) }
    static var canGenerate: Bool { !hasPrivateKey && !hasPublicKey }

    static var status: Status {
        guard hasPrivateKey else { return .missing }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: AppPaths.keyPath),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600 else { return .wrongPermissions }
        return hasPublicKey ? .ok : .missing
    }

    static var statusText: String {
        switch status {
        case .ok: return "이 Mac의 연결 키가 준비되어 있습니다."
        case .wrongPermissions: return "연결 키의 파일 권한을 고쳐야 합니다."
        case .missing:
            if hasPrivateKey { return "연결 키는 있고, PC에 등록할 공개 키 파일만 없습니다. 아래에서 복구할 수 있습니다." }
            if hasPublicKey { return "공개 키만 남아 있습니다. 기존 키를 덮어쓰지 않으므로, 예전 Mac이나 백업에서 연결 키를 복원해야 합니다." }
            return "이 Mac의 연결 키가 없습니다. 먼저 키를 만들어 주세요."
        }
    }

    static func generate() async -> Outcome {
        guard canGenerate else { return Outcome(succeeded: false, message: "이미 키 파일이 있어 새 키로 바꾸지 않았습니다.") }
        let fm = FileManager.default
        let temporary = AppPaths.dir.appendingPathComponent(".key-" + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return Outcome(succeeded: false, message: "키를 저장할 폴더를 만들지 못했습니다.") }
        defer { try? fm.removeItem(at: temporary) }
        let key = temporary.appendingPathComponent("id_ed25519").path
        let result = await runProcess("/usr/bin/ssh-keygen", ["-t", "ed25519", "-N", "", "-C", "RemoteHub", "-f", key],
                                      capture: .both, timeout: 15)
        guard result.status == 0 else { return Outcome(succeeded: false, message: "연결 키를 만들지 못했습니다. 다시 시도해 주세요.") }
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key)
            // 하드 링크는 목적지에 파일이 있으면 실패하므로 기존 키를 덮어쓰지 않는다.
            try fm.linkItem(atPath: key, toPath: AppPaths.keyPath)
            try fm.linkItem(atPath: key + ".pub", toPath: AppPaths.publicKeyPath)
            return Outcome(succeeded: true, message: "키를 만들었습니다. PC 설정 스크립트를 복사해 PC에서 실행해 주세요.")
        } catch {
            return Outcome(succeeded: false, message: "키 파일을 모두 저장하지 못했습니다. 기존 키는 덮어쓰지 않았습니다. 키 상태를 확인해 주세요.")
        }
    }

    static func fixPermissions() -> Outcome {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: AppPaths.keyPath),
              attrs[.type] as? FileAttributeType == .typeRegular else {
            return Outcome(succeeded: false, message: "수정할 연결 키 파일을 찾지 못했습니다.")
        }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: AppPaths.keyPath)
            return Outcome(succeeded: true, message: "이 Mac의 사용자만 연결 키를 읽고 쓸 수 있게 고쳤습니다.")
        } catch { return Outcome(succeeded: false, message: "키 파일 권한을 고치지 못했습니다.") }
    }

    // 공개 키만 없어졌다면 개인 키를 바꾸지 않고 원래 키에서 되살린다.
    static func restorePublicKey() async -> Outcome {
        guard hasPrivateKey, !hasPublicKey else { return Outcome(succeeded: false, message: "공개 키를 복구할 상태가 아닙니다.") }
        let result = await runProcess("/usr/bin/ssh-keygen", ["-y", "-P", "", "-f", AppPaths.keyPath], capture: .stdout, timeout: 10)
        guard result.status == 0, result.output.trimmed.hasPrefix("ssh-ed25519 ") else {
            return Outcome(succeeded: false, message: "공개 키를 복구하지 못했습니다. 기존 연결 키는 그대로 두었습니다.")
        }
        do {
            try Data((result.output.trimmed + "\n").utf8).write(to: URL(fileURLWithPath: AppPaths.publicKeyPath), options: .withoutOverwriting)
            return Outcome(succeeded: true, message: "기존 연결 키의 공개 키를 복구했습니다.")
        } catch { return Outcome(succeeded: false, message: "공개 키 파일을 저장하지 못했습니다. 기존 파일은 덮어쓰지 않았습니다.") }
    }

    static func forgetHostKey(host: String) async -> Outcome {
        let host = host.trimmed
        guard !host.isEmpty else { return Outcome(succeeded: false, message: "먼저 PC 주소를 저장해 주세요.") }
        guard exists(AppPaths.knownHostsPath) else { return Outcome(succeeded: true, message: "이 Mac에 저장된 PC 신원 기록이 없습니다.") }
        let result = await runProcess("/usr/bin/ssh-keygen", ["-R", host, "-f", AppPaths.knownHostsPath], capture: .both, timeout: 10)
        return Outcome(succeeded: result.status == 0, message: result.status == 0
                       ? "이 PC의 예전 신원 기록을 지웠습니다. PC 설정을 마친 뒤 연결 시험을 눌러 주세요."
                       : "PC 신원 기록을 지우지 못했습니다. 연결 키는 그대로 두었습니다.")
    }

    static func testLogin(device: Device) async -> Outcome {
        guard !device.host.trimmed.isEmpty, !device.username.trimmed.isEmpty else {
            return Outcome(succeeded: false, message: "먼저 PC 주소와 Windows 사용자 이름을 저장해 주세요.")
        }
        guard status == .ok else {
            return Outcome(succeeded: false, message: status == .wrongPermissions ? "먼저 키 파일 권한을 고쳐 주세요." : "먼저 연결 키를 만들거나 복구해 주세요.")
        }
        let result = await runSSH(key: AppPaths.keyPath, knownHosts: AppPaths.knownHostsPath,
                                  user: device.username.trimmed, host: device.host.trimmed, command: "echo ok")
        return Outcome(succeeded: result.status == 0,
                       message: result.status == 0 ? "PC에 로그인했습니다. PC 명령을 보낼 수 있습니다." : loginFailure(result.output))
    }

    // 오류 원문에 사용자 이름과 경로가 있을 수 있어 복사할 진단에는 짧은 설명만 넣는다.
    static func loginFailure(_ output: String) -> String {
        let text = output.lowercased()
        if text.contains("host key verification") || text.contains("host identification has changed") {
            return "PC의 신원이 예전과 다릅니다. 직접 Windows를 다시 설치했다면 설정의 ‘새 Mac · 재설치 복구’를 사용하세요."
        }
        if text.contains("permission denied") { return "PC가 연결 키를 받지 않았습니다. 사용자 이름과 PC 설정 스크립트 실행 여부를 확인해 주세요." }
        if text.contains("unprotected private key") || text.contains("bad permissions") { return "연결 키의 파일 권한을 고쳐 주세요." }
        if text.contains("resolve hostname") { return "PC 주소를 찾지 못했습니다. 저장한 주소와 Tailscale 연결을 확인해 주세요." }
        return "PC에 로그인하지 못했습니다. PC가 켜져 있는지, Tailscale과 PC 설정이 준비됐는지 확인해 주세요."
    }
}
