// 앱 설정: 앱 잠금, 로그인 시 자동 실행, Dock 숨기기, PC 설정 스크립트

import SwiftUI
import CryptoKit
import ServiceManagement

extension Store {
    // MARK: 앱 잠금

    /// 비밀번호는 저장하지 않고, 소금을 쳐서 여러 번 섞은 값만 저장한다.
    static func lockDigest(_ password: String, salt: String) -> String {
        var data = Data((salt + password).utf8)
        for _ in 0..<50_000 { data = Data(SHA256.hash(data: data)) }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    /// 설정에서 "잠금 저장"을 눌렀을 때: 두 칸이 같으면 그 비밀번호로 정한다.
    func saveLock() {
        guard !lockNew.isEmpty else { lockNote = "비밀번호를 넣어 주세요"; return }
        guard lockNew == lockConfirm else { lockNote = "두 칸이 서로 다릅니다"; return }
        let salt = UUID().uuidString
        UserDefaults.standard.set(salt, forKey: "lockSalt")
        UserDefaults.standard.set(Self.lockDigest(lockNew, salt: salt), forKey: "lockHash")
        hasLock = true
        lockNew = ""; lockConfirm = ""
        lockNote = ""
    }

    func removeLock() {
        UserDefaults.standard.removeObject(forKey: "lockSalt")
        UserDefaults.standard.removeObject(forKey: "lockHash")
        hasLock = false
        lockNew = ""; lockConfirm = ""
        lockNote = ""
    }

    func lockNow() {
        guard hasLock else { return }
        lockInput = ""; lockWrong = false
        editing = nil; editingApp = nil
        cancelDelete()
        showStats = false
        diagnosisOpen = false; logOpen = false
        comfyEditingFlow = nil
        locked = true
    }

    /// 잠금 화면에서 Return을 눌렀을 때. 틀려도 횟수 제한 없이 다시 넣을 수 있다.
    /// 넣은 글자가 잠금 비밀번호와 같은지 (잠금이 없으면 늘 참)
    func matchesLock(_ input: String) -> Bool {
        let salt = UserDefaults.standard.string(forKey: "lockSalt") ?? ""
        let stored = UserDefaults.standard.string(forKey: "lockHash")
        return stored == nil || Self.lockDigest(input, salt: salt) == stored
    }

    func tryUnlock() {
        if matchesLock(lockInput) {
            locked = false
            lockWrong = false
            lastActivity = Date()
        } else {
            lockWrong = true
        }
        lockInput = ""
    }

    // MARK: Mac을 켤 때 자동 실행

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            show("자동 실행을 바꾸지 못했습니다: " + error.localizedDescription, error: true)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Dock · PC 설정 스크립트

    func applyDockVisibility() {
        NSApp?.setActivationPolicy(hideFromDock ? .accessory : .regular)
        // 숨기는 순간 창이 뒤로 밀리지 않게 다시 앞으로 가져온다.
        NSApp?.activate(ignoringOtherApps: true)
    }

    /// PC의 관리자 PowerShell에 붙여넣을 설정 스크립트를 클립보드에 복사한다.
    func copySetupScript() {
        guard let key = (try? String(contentsOfFile: AppPaths.publicKeyPath, encoding: .utf8))?.trimmed, !key.isEmpty else {
            show("원격 센터용 SSH 키가 없습니다.", error: true)
            return
        }
        guard let script = PCSetup.script(publicKey: key) else {
            show("설정 스크립트를 찾을 수 없습니다. 앱을 다시 설치해 주세요.", error: true)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(script, forType: .string)
        show("PC 설정 스크립트를 복사했습니다. PC의 관리자 PowerShell에 붙여넣으세요.")
    }
}
