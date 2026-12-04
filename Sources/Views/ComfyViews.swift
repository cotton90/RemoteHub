// ComfyBox 상태·생성 조작·확인 화면과 관련 효과를 모았습니다.
import SwiftUI

/// 실행 중인 앱 타일 테두리의 밝기 애니메이션 상태입니다.
@MainActor
final class GlowState: ObservableObject {
    @Published var bright = false
}

/// 실행 중인 앱의 타일 둘레에 천천히 변하는 빛을 그립니다.
struct GlowRing: View {
    let shape: RoundedRectangle
    @StateObject private var state = GlowState()
    private static let color = Color(red: 0.45, green: 0.78, blue: 1.0)

    var body: some View {
        shape
            .stroke(Self.color, lineWidth: 2.5)
            .shadow(color: Self.color.opacity(state.bright ? 0.95 : 0.45), radius: state.bright ? 9 : 4)
            .shadow(color: Self.color.opacity(state.bright ? 0.6 : 0.2), radius: state.bright ? 5 : 2)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { state.bright = true }
            }
    }
}

/// ComfyBox 상태와 생성 조작 화면을 접거나 펼쳐 보여줍니다.
struct ComfyBoxPanel: View {
    @EnvironmentObject var store: Store
    private static let sky = Color(red: 0.45, green: 0.78, blue: 1.0)
    private static let lilac = Color(red: 0.69, green: 0.62, blue: 0.93)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let generating = store.comfy?.isGenerating == true
        VStack(alignment: .leading, spacing: 10) {
            Button { store.comfyBoxExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    if let logo = TileArt.comfyLogo {
                        Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(width: 18, height: 18)
                    }
                    Text("ComfyBox").font(.subheadline.weight(.semibold))
                    Text(store.comfyBox?.answered == false ? "응답 기다리는 중…" : Self.status(store.comfy))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("총 \(store.comfy?.madeSinceStart ?? 0)개")
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .help("ComfyBox를 켠 뒤 만든 결과 수")
                    Image(systemName: store.comfyBoxExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(store.comfyBoxExpanded ? "접기" : "펴기")
            if generating {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Self.sky, Self.lilac], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geo.size.width * CGFloat(min(100, max(0, store.comfyBox?.percent ?? 0))) / 100))
                    }
                }
                .frame(height: 3)
            }
            if store.comfyBoxExpanded, let comfy = store.comfy {
                ComfyControls(comfy: comfy)
            }
        }
        .padding(14)
        .background {
            ZStack {
                shape.fill(.regularMaterial)
                shape.fill(LinearGradient(colors: [Self.sky.opacity(0.14), Self.lilac.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: [Self.sky.opacity(0.45), Self.lilac.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        // 창 높이는 즉시 바뀌므로 안쪽만 따로 움직이는 애니메이션을 끈다.
        .transaction { $0.animation = nil }
    }

    private static func status(_ comfy: ComfyState?) -> String {
        guard let comfy else { return "불러오는 중…" }
        if !comfy.serverUp { return "ComfyUI 꺼짐" }
        guard comfy.isGenerating else {
            return "쉬는 중" + (comfy.lastFinished > 0 && comfy.lastSeconds > 0 ? " · 최근 " + clockText(comfy.lastSeconds) : "")
        }
        var text = "생성 중"
        if let elapsed = comfy.elapsed {
            text += " " + clockText(elapsed)
            if comfy.averageSeconds > 0 { text += " / 약 " + clockText(comfy.averageSeconds) }
        }
        if comfy.pending > 0 { text += " · 대기 \(comfy.pending)" }
        return text
    }
}

/// ComfyBox의 생성 작업과 완료 뒤 동작을 고르는 화면입니다.
struct ComfyControls: View {
    @EnvironmentObject var store: Store
    let comfy: ComfyState

    var body: some View {
        let box = store.comfyBox
        // ComfyBox가 알아야 생성 기록에 남으므로 그 상태를 기준으로 버튼을 고른다.
        let boxState = box?.answered == true ? box?.comfyUI ?? "idle" : "idle"
        let flows = (box?.flows ?? []).filter { $0.live || $0.wanted > 0 || $0.queued > 0 || $0.asked > 0 }

        VStack(alignment: .leading, spacing: 8) {
            if boxState == "starting" {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("ComfyUI 켜는 중…").font(.caption).foregroundStyle(.secondary)
                }
            } else if boxState != "running" {
                // 이미 켜진 ComfyUI도 ComfyBox가 관리하도록 넘겨받는다.
                Button { store.comfyDo("start") } label: { label(comfy.serverUp ? "ComfyBox에 연결" : "ComfyUI 켜기", "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .help(box?.answered == true ? "ComfyBox가 ComfyUI를 켭니다" : "ComfyBox를 실행하고 ComfyUI를 켭니다")
            } else {
                if flows.isEmpty {
                    Text("ComfyUI에 열린 워크플로우 탭을 읽는 중이거나 없습니다").font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(flows) { flow in
                            FlowRow(flow: flow, percent: box?.percent ?? 0)
                            if flow.id != flows.last?.id { Divider() }
                        }
                    }
                }
                HStack(spacing: 6) {
                    if let until = box?.planUntil, until > 0 {
                        ConfirmButton(title: Self.clock(until) + "까지", icon: "repeat") { store.comfyDo("planstop") }
                            .help("연속 생성 중 · 누르면 멈춥니다 (만들고 있는 것은 끝까지 만듭니다)")
                    } else {
                        Button { store.planMenuOpen.toggle() } label: { label("연속 생성", "repeat") }
                            .disabled(!flows.contains { $0.live })
                            .popover(isPresented: $store.planMenuOpen, arrowEdge: .top) { PlanMenu(flows: flows.filter { $0.live }) }
                    }
                    ConfirmButton(title: "전체 중단", icon: "stop.fill") { store.comfyDo("stopall") }
                        .disabled(box?.hasWork != true && (box?.planUntil ?? 0) == 0)
                    ConfirmButton(title: "ComfyUI 끄기", icon: "power", tint: .red) { store.comfyDo("stop") }
                }
                // 완료 뒤 절전·종료는 PC가 실행하므로 Mac이 꺼져도 유지된다.
                HStack(spacing: 6) {
                    Text("모두 끝나면").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    choice("그대로", value: "", count: 0, tint: .gray, current: box?.whenDone ?? "")
                    choice("절전", value: "sleep", count: 2, tint: .purple, current: box?.whenDone ?? "")
                    choice("종료", value: "shutdown", count: 1, tint: .red, current: box?.whenDone ?? "")
                }
                .help("생성이 모두 끝나면 PC를 절전(최대 절전)하거나 끕니다. 종료는 Windows가 1분 뒤 꺼집니다. 손으로 전체 중단했을 때는 하지 않습니다.")
            }
        }
        .controlSize(.small)
        .disabled(store.comfyBusy != nil && store.comfyBusy != "adjust" && store.comfyBusy != "whendone")
    }

    private func label(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).frame(maxWidth: .infinity)
    }

    private func choice(_ title: String, value: String, count: Int, tint: Color, current: String) -> some View {
        let selected = current == value
        return Button { if !selected { store.comfyDo("whendone", count: count) } } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 50, height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.08))))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func clock(_ unix: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(unix))
        return Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
    }
}

/// 워크플로우 하나의 진행 상태와 남은 생성 횟수를 보여줍니다.
struct FlowRow: View {
    @EnvironmentObject var store: Store
    let flow: ComfyFlow
    let percent: Int
    @FocusState private var typing: Bool

    var body: some View {
        let wanted = store.shownRuns(flow)
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(flow.name).font(.caption).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption2).monospacedDigit().foregroundStyle(flow.running ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 4)
            step("minus", help: "한 번 줄이기", disabled: wanted <= 0) { store.adjustRuns(flow, by: -1) }
            if store.comfyEditingFlow == flow.id {
                // 숫자와 입력 칸의 너비를 맞춰 편집할 때 줄이 밀리지 않게 한다.
                TextField("", text: $store.comfyEditingText)
                    .textFieldStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .frame(width: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.18)).padding(.vertical, -2))
                    .focused($typing)
                    .onAppear { typing = true }
                    .onSubmit { commit() }
                    .onExitCommand { store.comfyEditingFlow = nil }
            } else {
                Text("\(wanted)").font(.callout.weight(wanted > 0 ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(wanted > 0 ? .primary : .secondary)
                    .frame(width: 26)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard flow.live else { return }
                        store.comfyEditingText = "\(wanted)"
                        store.comfyEditingFlow = flow.id
                    }
                    .help("두 번 누르면 숫자를 직접 써넣습니다 (Return으로 정하고, 다른 곳을 누르면 그만둡니다)")
            }
            step("plus", help: "한 번 더 생성", disabled: !flow.live || wanted >= 99) { store.adjustRuns(flow, by: 1) }
        }
        .padding(.vertical, 4)
    }

    private func commit() {
        if let value = Int(store.comfyEditingText.trimmed) { store.setRuns(flow, to: value) }
        store.comfyEditingFlow = nil
    }

    private func step(_ symbol: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
        .disabled(disabled)
        .help(help)
    }

    private var detail: String {
        var parts: [String] = []
        if flow.asked > 0 { parts.append("\(flow.got)/\(flow.asked) 완료") }
        if flow.running { parts.append("생성 중 \(percent)%") }
        else if flow.queued > 0 { parts.append("대기 \(flow.queued)") }
        if flow.averageSeconds > 0 { parts.append("개당 " + clockText(flow.averageSeconds)) }
        if !flow.live { parts.append("탭 닫힘") }
        return parts.isEmpty ? "아직 만든 적 없음" : parts.joined(separator: " · ")
    }
}

/// 연속 생성할 워크플로우와 실행 시간을 고르는 팝오버입니다.
struct PlanMenu: View {
    @EnvironmentObject var store: Store
    let flows: [ComfyFlow]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("무엇을 계속 만들까요?").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            row("열린 워크플로우를 차례로", checked: store.planTarget.isEmpty || !flows.contains { $0.id == store.planTarget }) { store.planTarget = "" }
            ForEach(flows) { flow in
                row(flow.name, checked: store.planTarget == flow.id) { store.planTarget = flow.id }
            }
            Divider().padding(.vertical, 2)
            Text("얼마 동안?").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            HStack(spacing: 4) {
                ForEach([1, 2, 4, 8, 12], id: \.self) { hours in
                    Button("\(hours)시간") { store.startPlan(minutes: hours * 60) }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 8)
        }
        .padding(10)
        .frame(width: 270)
    }

    private func row(_ title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(checked ? 1 : 0)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
        }
        .buttonStyle(.accessoryBar)
    }
}

/// 되돌리기 어려운 동작의 두 번째 누르기를 잠시 기다립니다.
@MainActor
final class ConfirmState: ObservableObject {
    @Published var armed = false
    private var task: Task<Void, Never>?

    func arm() {
        armed = true
        task?.cancel()
        task = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { armed = false }
        }
    }

    func disarm() {
        task?.cancel()
        armed = false
    }
}

/// 두 번 눌러야 실행되는 확인 버튼입니다.
struct ConfirmButton: View {
    let title: String
    let icon: String
    var tint: Color?
    let action: () -> Void
    @StateObject private var state = ConfirmState()

    var body: some View {
        Button {
            if state.armed {
                state.disarm()
                action()
            } else {
                state.arm()
            }
        } label: {
            Label(state.armed ? "정말요? 한 번 더" : title, systemImage: state.armed ? "exclamationmark.triangle.fill" : icon)
                .frame(maxWidth: .infinity)
        }
        .tint(state.armed ? .red : tint)
        .foregroundStyle(tint != nil && !state.armed ? AnyShapeStyle(tint!) : AnyShapeStyle(.primary))
    }
}
