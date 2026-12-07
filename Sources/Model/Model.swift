import Foundation

/// 모니터 옆에 두는 바로가기: PC에서 실행할 프로그램, 이 Mac의 브라우저로 여는 웹 주소, 또는 이 Mac의 앱
struct FavoriteApp: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    /// PC 프로그램이면 PC에서의 경로 (실행 파일, 바로 가기, 배치 파일 등 탐색기에서 더블클릭할 수 있는 것).
    /// http:// 나 https:// 로 시작하면 웹 주소, / 로 시작하면 이 Mac에 있는 앱이나 파일로 보고 이 Mac에서 연다.
    var path = ""
    /// 선택: 타일에 그릴 기호 이름 (SF Symbols). 없으면 앱 아이콘이나 이름 글자를 쓴다.
    var icon: String?

    /// 이 Mac에 있는 앱이나 파일인지 (예: /Applications/Tailscale.app)
    var isMacItem: Bool { path.trimmed.hasPrefix("/") }

    /// ComfyBox인지 (경로의 파일 이름으로 판단). ComfyBox면 생성 상태를 함께 보여주고 끝나면 알린다.
    var isComfyBox: Bool {
        !opensOnMac && (path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last?.lowercased() == "comfybox.exe")
    }

    /// 이 Mac에서 여는 것인지 (PC가 꺼져 있어도 열 수 있다)
    var opensOnMac: Bool { isLink || isMacItem }

    /// 웹 주소인지
    var isLink: Bool {
        let p = path.trimmed.lowercased()
        return p.hasPrefix("http://") || p.hasPrefix("https://")
    }

    /// NAS로 가는 바로가기인지 (이름이 NAS인 웹 주소). 이 타일에 NAS의 켜짐 상태를 보여 주고, 꺼져 있으면 켤 수 있다.
    var isNAS: Bool { isLink && name.trimmed.lowercased() == "nas" }

    /// 타일에 적는 글자: 이름의 앞 두 글자
    var initials: String { String(name.trimmed.prefix(2)) }
}

/// 원격으로 쓰는 PC 한 대의 설정
struct Device: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var host = ""        // 접속 주소. Windows App에 저장한 PC 이름과 같아야 한다 (예: Tailscale 이름)
    var mac = ""         // 켜기 신호를 받을 랜카드의 MAC 주소
    var port = 3389      // 켜짐 여부를 확인할 원격 데스크톱 포트
    var username = ""    // PC 명령(SSH)에 쓰는 Windows 사용자 이름
    var wolRelay = ""    // 선택: 켜기 신호를 대신 보내 줄 공유기 주소 (SSH로 etherwake 실행)
    var apps: [FavoriteApp] = []   // 즐겨찾는 프로그램

    var title: String { name.isEmpty ? host : name }

    /// 모니터 옆에 둘 수 있는 바로가기 수
    static let maxApps = 6

    init() {}

    // 예전 버전이 저장한 파일(지금은 없는 항목 포함)도 읽을 수 있게 빠진 값은 기본값으로 채운다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        mac = try c.decodeIfPresent(String.self, forKey: .mac) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 3389
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        wolRelay = try c.decodeIfPresent(String.self, forKey: .wolRelay) ?? ""
        apps = try c.decodeIfPresent([FavoriteApp].self, forKey: .apps) ?? []
    }
}

enum Reach { case unknown, online, offline }

/// SSH로 PC에 보내는 명령
enum PCAction: String, CaseIterable, Identifiable {
    case monitorOff, sleep, restart, shutdown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .monitorOff: return "모니터 끄기"
        case .sleep: return "절전"
        case .restart: return "재시작"
        case .shutdown: return "종료"
        }
    }

    var icon: String {
        switch self {
        case .monitorOff: return "eye.slash.fill"
        case .sleep: return "moon.zzz.fill"
        case .restart: return "arrow.clockwise"
        case .shutdown: return "power"
        }
    }

    /// 누르기 전에 한 번 더 묻는 명령
    var needsConfirm: Bool { self == .restart || self == .shutdown }

    /// PC를 내리는 명령 (보낸 뒤 PC가 내려갈 때까지 버튼을 잠근다)
    var powersDown: Bool { self != .monitorOff }

    /// PC에서 실행할 명령줄
    var command: String {
        switch self {
        case .monitorOff:
            // PC 설정 스크립트가 등록한 "모니터 끄기" 작업을 실행한다. 한 번 끄고 끝난다.
            return "schtasks /run /tn RemoteHubMonitorOff"
        case .sleep:
            // 최대 절전: 열린 프로그램을 디스크에 저장하고 전원을 끈다. 켜면 그대로 돌아온다.
            return "shutdown /h"
        case .restart:
            return "shutdown /r /t 0"
        case .shutdown:
            return "shutdown /s /t 0"
        }
    }
}
