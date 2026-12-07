import Foundation

/// 집 NAS 한 대의 설정: 켜져 있는지 볼 주소와, 켜기 신호를 보낼 곳
struct NASConfig: Codable, Equatable {
    var host = "100.84.111.115"      // 상태 확인 주소 (Tailscale)
    var lanHost = "192.168.8.122"    // 상태 확인 주소 (집 안)
    var mac = "ec:1a:c3:49:4b:31"    // 켜기 신호를 받을 랜카드의 MAC 주소
    var relay = "100.72.107.116"     // 켜기 신호를 대신 보내 줄 공유기 (Tailscale). SSH로 etherwake를 실행한다
    var lanRelay = "192.168.8.1"     // 같은 공유기의 집 안 주소

    /// 상태를 확인할 주소들 (빈 칸은 뺀다). 하나라도 응답하면 켜진 것이다.
    var hosts: [String] { [host, lanHost].map(\.trimmed).filter { !$0.isEmpty } }

    /// 켜기 신호를 부탁할 공유기 주소들. 앞의 것이 안 되면 다음 것을 쓴다.
    var relays: [String] { [relay, lanRelay].map(\.trimmed).filter { !$0.isEmpty } }

    init() {}

    // 예전 버전이 저장한 설정(지금은 없는 항목 포함)도 읽을 수 있게 빠진 값은 기본값으로 채운다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = NASConfig()
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? base.host
        lanHost = try c.decodeIfPresent(String.self, forKey: .lanHost) ?? base.lanHost
        mac = try c.decodeIfPresent(String.self, forKey: .mac) ?? base.mac
        relay = try c.decodeIfPresent(String.self, forKey: .relay) ?? base.relay
        lanRelay = try c.decodeIfPresent(String.self, forKey: .lanRelay) ?? base.lanRelay
    }

    private static let key = "nasConfig"

    static func load() -> NASConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(NASConfig.self, from: data) else { return NASConfig() }
        return value
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
