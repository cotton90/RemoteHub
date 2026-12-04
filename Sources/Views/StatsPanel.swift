// PC 상태 패널과 수치 표시용 작은 뷰를 모았습니다.
import SwiftUI

/// PC 상태와 연결 진단·최근 기록·창 이동 도구를 보여줍니다.
struct StatsPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let device = store.devices.first
        let online = device.map { store.status[$0.id] == .online } ?? false
        let connected = device.map { store.connected[$0.id] == true } ?? false
        let stats = online ? device.flatMap { store.stats[$0.id] }.flatMap { Date().timeIntervalSince($0.at) < 12 ? $0 : nil } : nil

        VStack(alignment: .leading, spacing: 11) {
            Text("PC 상태").font(.headline)
            if online, let device {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "가동 시간", value: stats?.bootedAt.map(Self.uptime) ?? "–")
                    InfoRow(label: "연결", value: Self.connection(route: store.route, ms: store.latencyMs[device.id]))
                }
            }
            if let s = stats {
                Meter(label: "CPU", value: "\(s.cpu)%", fraction: Double(s.cpu) / 100,
                      color: Self.level(s.cpu, warn: 60, hot: 85), detail: nil)
                Meter(label: "램", value: "\(s.ramPercent)%", fraction: Double(s.ramPercent) / 100,
                      color: Self.level(s.ramPercent, warn: 75, hot: 90),
                      detail: String(format: "%.1f / %.1f GB", Double(s.ramUsedMB) / 1024, Double(s.ramTotalMB) / 1024))
            } else {
                Text(!online ? "PC가 꺼져 있거나 연결할 수 없습니다. 아래 연결 진단으로 확인할 수 있습니다."
                     : store.statsUnavailable ? "상태를 읽지 못했습니다. PC 설정 스크립트를 실행했는지, 사용자 이름이 맞는지 확인하세요."
                     : "불러오는 중…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if online { graphicsCard }
            Spacer(minLength: 0)
            tools(device: device, connected: connected)
        }
        .padding(18)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // 조회만으로 그래픽카드가 깨어 팬이 돌 수 있어 버튼을 눌렀을 때만 잰다.
    @ViewBuilder private var graphicsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("그래픽카드").font(.subheadline)
                Spacer()
                Button(store.gpuMeasuring ? "측정 중…" : "측정") { store.measureGPU() }
                    .controlSize(.small)
                    .disabled(store.gpuMeasuring)
                    .help("그래픽카드를 한 번 측정합니다. 잠들어 있던 그래픽카드가 깨어 팬이 잠깐 돌 수 있습니다.")
            }
            if let g = store.gpuSample {
                // 한 번 측정한 값이므로 실시간 막대 대신 측정 시각과 함께 보여준다.
                Text(["\(g.usage)%", "\(g.temperature)°C", g.fan.map { "팬 \($0)%" }, g.watts.map { String(format: "%.0f W", $0) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text("\(g.at.formatted(date: .omitted, time: .shortened))에 측정").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("누를 때만 측정합니다. 측정하면 팬이 잠깐 돌 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tools(device: Device?, connected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.bottom, 4)
            toolButton("연결 진단", symbol: "stethoscope", help: "안 될 때 어디가 문제인지 차례로 확인합니다") {
                store.diagnosisOpen = true
            }
            .disabled(device == nil)
            .popover(isPresented: $store.diagnosisOpen, arrowEdge: .leading) {
                if let device { DiagnosisView(device: device) }
            }
            toolButton("최근 기록", symbol: "list.bullet.rectangle", help: "최근에 한 작업과 오류를 다시 봅니다") {
                store.logOpen = true
            }
            .popover(isPresented: $store.logOpen, arrowEdge: .leading) {
                ActivityLogView()
            }
            toolButton("이 화면으로 가져오기", symbol: "rectangle.inset.filled.and.cursorarrow",
                       help: connected ? "원격 화면 창을 지금 이 모니터로 가져옵니다" : "원격 접속 중일 때 쓸 수 있습니다") {
                store.bringSessionHere()
            }
            .disabled(!connected)
        }
    }

    private func toolButton(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
        .help(help)
    }

    private static func level(_ value: Int, warn: Int, hot: Int) -> Color {
        value >= hot ? .red : value >= warn ? .orange : .green
    }

    private static func uptime(since boot: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(boot) / 60))
        if minutes < 60 { return "\(minutes)분" }
        if minutes < 60 * 24 { return "\(minutes / 60)시간 \(minutes % 60)분" }
        return "\(minutes / 1440)일 \(minutes % 1440 / 60)시간"
    }

    private static func connection(route: String?, ms: Double?) -> String {
        let speed = ms.map { "\(Int($0.rounded()))ms" }
        return [route, speed].compactMap { $0 }.joined(separator: " · ").isEmpty ? "–"
            : [route, speed].compactMap { $0 }.joined(separator: " · ")
    }
}

/// PC 상태의 항목 이름과 값을 한 줄에 배치합니다.
struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline).monospacedDigit()
        }
    }
}

/// 사용률과 보충 설명을 막대와 숫자로 보여줍니다.
struct Meter: View {
    let label: String
    let value: String
    let fraction: Double
    let color: Color
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Text(value)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: max(0, min(1, fraction)))
                .tint(color)
                .animation(.easeOut(duration: 0.6), value: fraction)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
