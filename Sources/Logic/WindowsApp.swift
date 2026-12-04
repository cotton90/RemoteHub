import AppKit
import ApplicationServices

/// Microsoft "Windows App"을 대신 조작한다.
///
/// Windows App은 저장해 둔 PC(계정 포함)를 다른 앱에서 여는 방법을 제공하지 않는다.
/// 그래서 손쉬운 사용(Accessibility)으로 목록 창의 PC 타일에 "누르기"를 보내 접속을 시작하고,
/// 접속 창의 위치·크기를 읽고 맞추고, 닫아서 연결을 끊는다.
/// 저장된 PC의 설정(전체 화면 여부)은 Windows App에 들어 있는 명령줄(--script)로 바꾼다.
@MainActor
enum WindowsApp {
    static let bundleID = "com.microsoft.rdc.macos"
    private static let listWindowTitle = "Windows App"

    enum Outcome { case connected, cancelled, needsAccessibility, failed(String) }

    // MARK: 손쉬운 사용 기본 도구

    private static func string(_ el: AXUIElement, _ attribute: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success else { return "" }
        return (value as? String) ?? ""
    }

    private static func elements(_ el: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    private static func element(_ el: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success, let v = value,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func bool(_ el: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success && (value as? Bool) == true
    }

    /// 제목이 있으면 제목, 없으면 설명
    private static func label(_ el: AXUIElement) -> String {
        let title = string(el, kAXTitleAttribute)
        return title.isEmpty ? string(el, kAXDescriptionAttribute) : title
    }

    /// root 아래에서 역할과 이름표가 맞는 첫 요소를 찾는다.
    private static func find(_ root: AXUIElement, role: String, label wanted: String, depth: Int = 0) -> AXUIElement? {
        if string(root, kAXRoleAttribute) == role, label(root).caseInsensitiveCompare(wanted) == .orderedSame { return root }
        guard depth < 24 else { return nil }
        for child in elements(root, kAXChildrenAttribute) {
            if let found = find(child, role: role, label: wanted, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func frame(_ el: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &size) == .success,
              let p = position, let s = size,
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &extent)
        return CGRect(origin: point, size: extent)
    }

    private static func setSize(_ el: AXUIElement, _ size: CGSize) {
        var s = size
        if let value = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, value) }
    }

    private static func setPosition(_ el: AXUIElement, _ point: CGPoint) {
        var p = point
        if let value = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, value) }
    }

    private static func press(_ el: AXUIElement) {
        AXUIElementPerformAction(el, kAXPressAction as CFString)
    }

    private static func setMinimized(_ window: AXUIElement, _ on: Bool) {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }

    /// 잠깐 기다린다. 작업이 취소됐으면 false
    private static func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))) != nil
    }

    // MARK: 실행 중인 Windows App과 그 창

    private static func running() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    private static func windows() -> [AXUIElement] {
        guard let app = running() else { return [] }
        return elements(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute)
    }

    /// 저장된 PC 목록이 있는 창
    private static func listWindow() -> AXUIElement? {
        windows().first { string($0, kAXTitleAttribute) == listWindowTitle }
    }

    /// name이라는 PC에 접속한 창 (접속 진행 창·인증서 확인 창도 같은 제목을 쓴다)
    private static func sessionWindow(named name: String) -> AXUIElement? {
        windows().first { string($0, kAXTitleAttribute) == name }
    }

    /// 진행 창이나 인증서 창이 아니라 실제 PC 화면이 뜬 창인지
    private static func showsDesktop(_ window: AXUIElement) -> Bool {
        guard let f = frame(window) else { return false }
        return f.height > 300 && find(window, role: "AXButton", label: "Cancel") == nil
    }

    private static func bringForward(_ session: AXUIElement) {
        if let app = running() {
            app.unhide()
            app.activate()
        }
        AXUIElementPerformAction(session, kAXRaiseAction as CFString)
    }

    private static func waitUntilQuit(_ app: NSRunningApplication) async {
        for _ in 0..<24 where !app.isTerminated {
            guard await pause(0.25) else { return }
        }
    }

    // MARK: 명령줄 (Windows App에 들어 있는 --script 기능)

    private static func cli(_ arguments: [String]) async -> String {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "" }
        let executable = app.appendingPathComponent("Contents/MacOS/Windows App").path
        return await runProcess(executable, ["--script"] + arguments, capture: .stdout).output
    }

    /// 저장된 PC의 고유 ID. 목록은 `"이름", ID` 형식으로 한 줄씩 나온다.
    private static func bookmarkID(named name: String) async -> String? {
        for line in await cli(["bookmark", "list"]).split(separator: "\n") {
            let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            if parts.count >= 2, parts[0].caseInsensitiveCompare(name) == .orderedSame { return parts[1] }
        }
        return nil
    }

    /// 저장된 PC가 전체 화면으로 시작하게 돼 있으면 창 모드로 바꾼다.
    /// Windows App은 켜져 있는 동안 바꾼 값을 도로 덮어쓰므로, 종료한 상태에서 바꾼다.
    /// (접속이 없을 때만 불린다.)
    private static func makeWindowed(named name: String) async {
        guard let id = await bookmarkID(named: name) else { return }
        guard await cli(["bookmark", "export", id]).contains("screen mode id:i:2") else { return }
        if let app = running() {
            app.terminate()
            await waitUntilQuit(app)
        }
        _ = await cli(["bookmark", "write", id, "--fullscreen", "false"])
    }

    // MARK: 접속

    /// 저장된 PC에 접속한 창이 있는지
    static func isConnected(to name: String) -> Bool {
        AXIsProcessTrusted() && sessionWindow(named: name) != nil
    }

    /// 저장된 PC `name`을 열어 PC 화면을 띄운다. 이미 접속 중이면 그 창을 앞으로 가져온다.
    ///
    /// 목록 창은 최소화해 둔 채로 타일에 "누르기"를 보내서 화면에 보이지 않게 한다.
    /// 그게 안 되면 목록 창을 꺼낸 뒤 한 번 더 시도한다.
    static func connect(to name: String) async -> Outcome {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(prompt) else { return .needsAccessibility }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return .failed("Windows App을 찾을 수 없습니다")
        }
        if let session = sessionWindow(named: name) {
            bringForward(session)
            return .connected
        }
        await makeWindowed(named: name)

        // 목록 창 준비: 없으면 앱을 숨긴 채로 실행하거나, 닫혀 있던 창을 뒤에서 다시 연다.
        var list = listWindow()
        if list == nil {
            let quiet = NSWorkspace.OpenConfiguration()
            quiet.activates = false
            quiet.hides = running() == nil
            _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: quiet)
            for _ in 0..<40 where list == nil {
                guard await pause(0.25) else { return .cancelled }
                list = listWindow()
            }
        }
        guard let list else { return .failed("Windows App 창을 찾지 못했습니다") }
        // 목록은 화면에 들어오는 타일만 만들어 두므로, 창을 넉넉히 키운 뒤 보이지 않게 최소화한다.
        setSize(list, CGSize(width: 1000, height: 760))
        setMinimized(list, true)

        /// 타일을 찾아 누르고, 접속 창이 뜨면 돌려준다.
        func pressTile() async -> AXUIElement? {
            var tile: AXUIElement?
            for _ in 0..<12 where tile == nil {
                tile = find(list, role: "AXGroup", label: name)
                if tile == nil { guard await pause(0.25) else { return nil } }
            }
            guard let tile else { return nil }
            for _ in 0..<2 {
                press(tile)
                for _ in 0..<10 {
                    guard await pause(0.25) else { return nil }
                    if let session = sessionWindow(named: name) { return session }
                }
            }
            return nil
        }

        // 1) 목록 창을 최소화한 채로
        if let session = await pressTile() {
            bringForward(session)
            return .connected
        }
        if Task.isCancelled { return .cancelled }

        // 2) 목록 창을 꺼내고 기기 목록 화면으로 맞춘 뒤 다시
        running()?.unhide()
        setMinimized(list, false)
        guard await pause(0.7) else { return .cancelled }
        if let devices = find(list, role: "AXButton", label: "Devices") { press(devices) }
        if let session = await pressTile() {
            setMinimized(list, true)
            bringForward(session)
            return .connected
        }
        if Task.isCancelled { return .cancelled }
        return .failed("Windows App에서 접속이 시작되지 않았습니다. Windows App에 '\(name)'이라는 PC가 저장돼 있는지 확인해 주세요.")
    }

    /// 접속 창을 닫아 연결을 끊는다. 확인 창이 뜨면 끊는 쪽 버튼을 누른다.
    static func disconnect(from name: String) async -> Bool {
        guard AXIsProcessTrusted(), let session = sessionWindow(named: name) else { return false }
        if let close = element(session, kAXCloseButtonAttribute) { press(close) }
        for _ in 0..<16 {
            guard await pause(0.25) else { break }
            guard let still = sessionWindow(named: name) else { return true }
            for wanted in ["Disconnect", "Close", "Yes", "OK"] {
                if let button = find(still, role: "AXButton", label: wanted) {
                    press(button)
                    break
                }
            }
        }
        return sessionWindow(named: name) == nil
    }

    /// 열려 있는 PC 화면이 없으면 Windows App을 종료해서 Dock에서도 사라지게 한다.
    static func quitIfIdle() {
        guard AXIsProcessTrusted(), let app = running() else { return }
        if windows().allSatisfy({ string($0, kAXTitleAttribute) == listWindowTitle }) { app.terminate() }
    }

    // MARK: PC 화면 창의 위치와 크기

    /// 지금 PC 화면 창의 위치와 크기. 전체 화면이거나 아직 접속 중이면 nil
    static func desktopFrame(of name: String) -> CGRect? {
        guard AXIsProcessTrusted(), let session = sessionWindow(named: name),
              showsDesktop(session), !bool(session, "AXFullScreen") else { return nil }
        return frame(session)
    }

    /// PC 화면이 뜰 때까지 기다렸다가 그 창을 돌려준다. 끝내 안 뜨면 nil
    /// 인증서 확인 등으로 늦어질 수 있어 최대 40초 기다린다.
    private static func desktopWindow(of name: String) async -> AXUIElement? {
        for _ in 0..<160 {
            guard await pause(0.25) else { return nil }
            if let session = sessionWindow(named: name), showsDesktop(session) { return session }
        }
        return nil
    }

    /// PC 화면이 뜰 때까지 기다린다. 떴으면 true
    static func waitForDesktop(of name: String) async -> Bool {
        await desktopWindow(of: name) != nil
    }

    /// PC 화면이 뜰 때까지 기다렸다가 창을 target 자리로 옮긴다.
    static func placeDesktop(of name: String, at target: CGRect) async {
        guard let session = await desktopWindow(of: name), !bool(session, "AXFullScreen") else { return }
        setPosition(session, target.origin)
        setSize(session, target.size)
    }

    enum MoveResult { case moved, fullScreen, noWindow, refused }

    /// 이미 떠 있는 PC 화면 창을 target 자리로 옮기고 앞으로 가져온다. ("이 화면으로 가져오기")
    static func moveDesktop(of name: String, to target: CGRect) -> MoveResult {
        guard AXIsProcessTrusted(), let session = sessionWindow(named: name), showsDesktop(session) else { return .noWindow }
        if bool(session, kAXMinimizedAttribute) { setMinimized(session, false) }
        bringForward(session)
        guard !bool(session, "AXFullScreen") else { return .fullScreen }
        setPosition(session, target.origin)
        setSize(session, target.size)
        // 실제로 옮겨졌는지 확인한다 (창이 요청을 무시할 수 있다).
        guard let now = frame(session), abs(now.minX - target.minX) < 40, abs(now.minY - target.minY) < 40 else { return .refused }
        return .moved
    }

    /// PC 화면 창의 지금 크기 (전체 화면이어도 돌려준다). 창이 없으면 nil
    static func sessionSize(of name: String) -> CGSize? {
        guard AXIsProcessTrusted(), let session = sessionWindow(named: name) else { return nil }
        return frame(session)?.size
    }
}
