import Foundation
import Network
import Darwin

// MARK: - 포트 확인

/// 여러 곳에서 불려도 한 번만 실행되게 하는 잠금
private final class Once: @unchecked Sendable {
    private var fired = false
    private let lock = NSLock()
    func run(_ body: () -> Void) {
        lock.lock()
        let go = !fired
        fired = true
        lock.unlock()
        if go { body() }
    }
}

/// host의 TCP 포트에 연결해 보고, 열려 있으면 연결에 걸린 시간(밀리초)을 돌려준다. 닫혀 있으면 nil.
/// PC가 켜져 있는지 확인하는 데 쓰고, 걸린 시간은 연결 품질(응답 속도)로 보여준다.
func connectTime(host: String, port: Int, timeout: Double = 2) async -> Double? {
    let h = host.trimmed
    guard !h.isEmpty, let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
    return await withCheckedContinuation { (cont: CheckedContinuation<Double?, Never>) in
        let conn = NWConnection(host: NWEndpoint.Host(h), port: p, using: .tcp)
        let once = Once()
        let started = DispatchTime.now()
        let finish: @Sendable (Bool) -> Void = { ok in
            once.run {
                // 핸들러가 연결을 붙잡고 있지 않게 떼어 낸 뒤 닫는다.
                conn.stateUpdateHandler = nil
                conn.cancel()
                let ms = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
                cont.resume(returning: ok ? ms : nil)
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .waiting: finish(false)
            default: break
            }
        }
        let queue = DispatchQueue.global(qos: .utility)
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
    }
}

// MARK: - Tailscale

private let tailscaleCLI = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

/// 이 Mac의 Tailscale이 켜져 있는지. Tailscale이 없거나 알 수 없으면 nil.
func tailscaleIsRunning() async -> Bool? {
    guard FileManager.default.isExecutableFile(atPath: tailscaleCLI) else { return nil }
    let result = await runProcess(tailscaleCLI, ["status", "--json"], capture: .stdout, timeout: 5)
    guard let data = result.output.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let state = root["BackendState"] as? String else { return nil }
    return state == "Running"
}

/// 이 Mac의 Tailscale을 켠다. 성공하면 true.
func tailscaleUp() async -> Bool {
    guard FileManager.default.isExecutableFile(atPath: tailscaleCLI) else { return false }
    return await runProcess(tailscaleCLI, ["up"], capture: .stderr, timeout: 20).status == 0
}


/// Tailscale이 host까지 어떤 길로 가고 있는지: "직접 연결" 또는 "중계 서버 경유". 알 수 없으면 nil.
func tailscaleRoute(to host: String) async -> String? {
    guard FileManager.default.isExecutableFile(atPath: tailscaleCLI) else { return nil }
    let result = await runProcess(tailscaleCLI, ["status", "--json"], capture: .stdout, timeout: 5)
    guard result.status == 0, let data = result.output.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let peers = root["Peer"] as? [String: [String: Any]] else { return nil }
    let wanted = host.trimmed.lowercased()
    for peer in peers.values {
        let name = (peer["HostName"] as? String ?? "").lowercased()
        let dns = (peer["DNSName"] as? String ?? "").lowercased()
        let addresses = peer["TailscaleIPs"] as? [String] ?? []
        guard name == wanted || dns.hasPrefix(wanted + ".") || addresses.contains(wanted) else { continue }
        if let direct = peer["CurAddr"] as? String, !direct.isEmpty { return "직접 연결" }
        if let relay = peer["Relay"] as? String, !relay.isEmpty { return "중계 서버 경유" }
        return nil
    }
    return nil
}

/// Tailscale 네트워크에 있는 다른 기기
struct TailnetDevice: Identifiable, Equatable {
    let id: String     // Tailscale이 붙인 기기 ID (이름을 바꿔도 그대로다)
    let name: String
    let os: String
}

/// 이 Mac과 같은 Tailscale 네트워크에 있는 다른 기기들. Tailscale이 없거나 꺼져 있어 알 수 없으면 nil.
func tailscaleDevices() async -> [TailnetDevice]? {
    guard FileManager.default.isExecutableFile(atPath: tailscaleCLI) else { return nil }
    let result = await runProcess(tailscaleCLI, ["status", "--json"], capture: .stdout, timeout: 5)
    guard result.status == 0, let data = result.output.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          root["BackendState"] as? String == "Running" else { return nil }
    let peers = root["Peer"] as? [String: [String: Any]] ?? [:]
    return peers.values.compactMap { peer in
        guard let id = peer["ID"] as? String, !id.isEmpty else { return nil }
        let host = peer["HostName"] as? String ?? ""
        return TailnetDevice(id: id, name: host.isEmpty ? "이름 없는 기기" : host, os: peer["OS"] as? String ?? "")
    }.sorted { $0.name < $1.name }
}

// MARK: - Wake-on-LAN

enum WoL {
    struct Failure: Error { let message: String }

    static func parseMAC(_ s: String) -> [UInt8]? {
        let parts = s.split(whereSeparator: { ":-. ".contains($0) })
        var hex = ""
        if parts.count == 6 {
            // a:b:c 처럼 앞자리 0이 빠진 형식도 허용
            for p in parts { hex += p.count == 1 ? "0" + p : String(p) }
        } else {
            hex = s.filter { $0.isHexDigit }
        }
        guard hex.count == 12, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        var out = [UInt8]()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        return out
    }

    /// AA:BB:CC:DD:EE:FF 형식으로 맞춘다. 형식이 틀리면 nil
    static func formatMAC(_ s: String) -> String? {
        parseMAC(s).map { $0.map { String(format: "%02X", $0) }.joined(separator: ":") }
    }

    /// 255.255.255.255 + 활성 인터페이스별 서브넷 브로드캐스트 주소
    private static func broadcastAddresses() -> [in_addr] {
        var result = [in_addr(s_addr: INADDR_BROADCAST)]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0 else { return result }
        defer { freeifaddrs(ifap) }
        var p = ifap
        while let cur = p {
            let ifa = cur.pointee
            let flags = Int32(ifa.ifa_flags)
            if flags & IFF_UP != 0, flags & IFF_BROADCAST != 0, flags & IFF_LOOPBACK == 0,
               let addr = ifa.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
               let dst = ifa.ifa_dstaddr {
                let sin = dst.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                if !result.contains(where: { $0.s_addr == sin.sin_addr.s_addr }) {
                    result.append(sin.sin_addr)
                }
            }
            p = ifa.ifa_next
        }
        return result
    }

    /// 이 Mac이 붙어 있는 네트워크에 매직 패킷을 뿌린다. PC가 같은 네트워크에 있을 때만 닿는다.
    static func broadcast(mac: String) -> Result<Void, Failure> {
        guard let m = parseMAC(mac) else {
            return .failure(Failure(message: "MAC 주소 형식이 올바르지 않습니다"))
        }
        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 { packet += m }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return .failure(Failure(message: "소켓을 열 수 없습니다")) }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))

        var sent = 0
        var lastErr: Int32 = 0
        for target in broadcastAddresses() {
            for port in [UInt16(9), UInt16(7)] {
                var sin = sockaddr_in()
                sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                sin.sin_family = sa_family_t(AF_INET)
                sin.sin_port = port.bigEndian
                sin.sin_addr = target
                let n = withUnsafePointer(to: &sin) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if n == packet.count { sent += 1 } else { lastErr = errno }
            }
        }
        if sent == 0 {
            return .failure(Failure(message: "깨우기 신호를 보내지 못했습니다 (\(String(cString: strerror(lastErr)))). 시스템 설정 > 개인정보 보호 및 보안 > 로컬 네트워크에서 이 앱을 허용했는지 확인하세요."))
        }
        return .success(())
    }
}
