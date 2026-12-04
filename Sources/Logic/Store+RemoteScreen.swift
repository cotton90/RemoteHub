// 원격 화면: Windows App으로 접속·해제, PC 화면 창의 자리 기억

import SwiftUI

extension Store {
    // MARK: 화면 연결

    func connect(_ d: Device) {
        guard busy[d.id] == nil else { return }   // 연결 중에 또 누르는 것 방지
        busy[d.id] = "연결하는 중…"
        tasks[d.id] = Task {
            let wasConnected = WindowsApp.isConnected(to: d.host)
            let outcome = await WindowsApp.connect(to: d.host)
            if case .cancelled = outcome { return }   // 취소가 이미 잠금을 풀었다
            busy[d.id] = nil
            switch outcome {
            case .connected:
                connected[d.id] = true
                monitorOffAfterEntering(d)
                if !wasConnected, let target = rememberedFrame() {
                    placingWindow = true
                    await WindowsApp.placeDesktop(of: d.host, at: target)
                    placingWindow = false
                }
            case .needsAccessibility:
                show("처음 한 번만: 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 RemoteHub를 켠 뒤 다시 눌러 주세요.", error: true)
            case .failed(let message):
                show(message, error: true)
            case .cancelled:
                break
            }
        }
    }

    /// 원격으로 들어갈 때마다: PC 화면이 뜨고 5초 뒤에 PC의 모니터를 한 번 끈다.
    func monitorOffAfterEntering(_ d: Device) {
        Task {
            guard await WindowsApp.waitForDesktop(of: d.host) else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            // 그 5초 사이에 접속을 끊었으면 보내지 않는다 (PC 앞에 앉은 사람의 화면을 끄지 않게).
            guard WindowsApp.isConnected(to: d.host) else { return }
            await monitorOffQuietly(d)
        }
    }

    // MARK: PC 화면 창의 자리

    /// 지금 모니터 배치에서 기억해 둔 PC 화면 창의 자리. 없거나, 그 자리가 화면 밖이면 nil
    func rememberedFrame() -> CGRect? {
        guard let text = savedFrames[Displays.layoutKey] else { return nil }
        let rect = NSRectFromString(text)
        return rect.width > 300 && rect.height > 300 && Displays.isReachable(rect) ? rect : nil
    }

    /// PC 화면 창의 자리를 지금 모니터 배치의 것으로 적어 둔다. 화면 밖에 있는 자리는 적지 않는다.
    func rememberFrame(_ frame: CGRect) {
        guard frame.width > 300, frame.height > 300, Displays.isReachable(frame) else { return }
        let text = NSStringFromRect(frame)
        guard savedFrames[Displays.layoutKey] != text else { return }
        savedFrames[Displays.layoutKey] = text
        UserDefaults.standard.set(savedFrames, forKey: "sessionFrames")
    }

    /// PC 화면 창을 원격 센터 창이 있는 모니터로 가져온다 (접속 중에 원격 접속 타일을 누르면).
    /// 모니터를 뽑은 뒤 창이 안 보이는 곳에 남았을 때 쓴다.
    func bringSessionHere() {
        guard let d = devices.first, let area = Displays.areaOfAppWindow,
              let size = WindowsApp.sessionSize(of: d.host) else {
            show("원격 화면이 열려 있지 않습니다")
            return
        }
        placingWindow = true
        defer { placingWindow = false }
        switch WindowsApp.moveDesktop(of: d.host, to: Displays.fit(size, into: area)) {
        case .moved: show("PC 화면을 이 모니터로 가져왔습니다")
        case .fullScreen: show("전체 화면에서는 옮길 수 없습니다. 전체 화면을 푼 뒤 다시 눌러 주세요.")
        case .noWindow: show("원격 화면이 열려 있지 않습니다")
        case .refused: show("PC 화면 창을 옮기지 못했습니다. 창을 직접 끌어 옮겨 주세요.", error: true)
        }
    }

    /// PC의 모니터를 조용히 한 번 끈다. 안내도 오류도 띄우지 않는다.
    func monitorOffQuietly(_ d: Device) async {
        let user = d.username.trimmed
        guard !user.isEmpty, FileManager.default.fileExists(atPath: keyPath) else { return }
        _ = await runSSH(key: keyPath, knownHosts: knownHostsPath, user: user, host: d.host,
                         command: PCAction.monitorOff.command)
    }

    func disconnect(_ d: Device) {
        guard busy[d.id] == nil else { return }
        busy[d.id] = "연결을 끊는 중…"
        Task {
            let closed = await WindowsApp.disconnect(from: d.host)
            busy[d.id] = nil
            connected[d.id] = WindowsApp.isConnected(to: d.host)
            if closed {
                WindowsApp.quitIfIdle()
            } else if connected[d.id] == true {
                show("연결을 끊지 못했습니다. PC 화면 창을 직접 닫아 주세요.", error: true)
            }
        }
    }
}
