// 여러 화면이 함께 쓰는 타일과 버튼 모양을 정의합니다.
import SwiftUI

/// 여러 버튼에서 쓰는 마우스 진입과 길게 누르기 상태를 보관합니다.
@MainActor
final class PressState: ObservableObject {
    @Published var hovering = false
    @Published var pressing = false
    var fired = false
    static let holdDuration = 1.0

    func hover(_ inside: Bool, enabled: Bool) {
        let now = inside && enabled
        guard now != hovering else { return }
        hovering = now
        if now { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}

/// 원격 연결과 바로가기에 쓰는 작은 아이콘 타일입니다.
struct SquareTile: View {
    /// 강조 타일과 앱 아이콘 타일의 표시 방식을 구분합니다.
    enum Style: Equatable { case primary, danger, solid(Color), bare }

    let symbol: String?
    let text: String?
    let style: Style
    // 흐리게 보여도 편집 등의 동작은 누를 수 있다.
    var dimmed = false
    var badge: String?
    var image: NSImage?
    var progress: Double?
    var glow = false
    var busy = false
    let help: String
    let action: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                shape.fill(fill)
                if glow { GlowRing(shape: shape) }
                if busy {
                    ProgressView().controlSize(.small).tint(foreground)
                } else if let image {
                    // 앱 아이콘은 자체 여백이 있어 조금 키워 타일 크기에 맞춘다.
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .padding(style == .bare ? 0 : 10)
                        .scaleEffect(style == .bare ? 1.2 : 1)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                } else if let text {
                    Text(text).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                }
                if let progress {
                    shape.inset(by: 1.5)
                        .trim(from: 0, to: max(0.03, min(1, progress)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .animation(.easeOut(duration: 0.6), value: progress)
                }
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(foreground.opacity(0.8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(6)
                }
            }
            .foregroundStyle(foreground)
            .frame(width: 54, height: 54)
            .scaleEffect(state.hovering ? 1.06 : 1)
            .animation(.easeOut(duration: 0.12), value: state.hovering)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled && !dimmed ? 1 : 0.4)
        .onHover { state.hover($0, enabled: isEnabled) }
        .help(help)
        .accessibilityLabel(help)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    private var fill: Color {
        switch style {
        case .primary: return Color.accentColor.opacity(state.hovering ? 0.85 : 1)
        case .danger: return Color.red.opacity(state.hovering ? 0.26 : 0.15)
        case .solid(let color): return color.opacity(state.hovering ? 0.85 : 1)
        case .bare: return .clear
        }
    }

    private var foreground: Color {
        switch style {
        case .primary: return .white
        case .danger: return .red
        case .solid, .bare: return .white
        }
    }
}

/// 타일과 상태 표시에서 함께 쓰는 그림을 불러옵니다.
@MainActor
enum TileArt {
    static let comfyLogo: NSImage? = Bundle.main.url(forResource: "comfybox", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    static let lockGlyph = glyph("glyph-lock")
    static let lightsOnGlyph = glyph("glyph-lights-on")
    static let lightsOffGlyph = glyph("glyph-lights-off")
    static let nasOnGlyph = glyph("glyph-nas-on")
    static let nasOffGlyph = glyph("glyph-nas-off")

    private static func glyph(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }
    static let ornament: NSImage? = Bundle.main.url(forResource: "deco-wave", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
}

/// 명령 타일의 색상, 아이콘과 누르기 표시를 그립니다.
private struct TileFace: View {
    let title: String
    let icon: String
    var glyph: NSImage?
    var hoverGlyph: NSImage?   // 마우스를 올렸을 때 대신 보여 줄 그림과 색 (누르면 될 모습)
    var hoverTint: Color?
    var caption: String?       // 그림 아래의 작은 글자 (예약 절전 시각에만 쓴다)
    let tint: Color
    let hovering: Bool
    let fill: CGFloat
    var disabledOpacity = 0.4
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let tint = hovering ? hoverTint ?? tint : tint
        ZStack {
            Group {
                if let glyph = hovering ? hoverGlyph ?? glyph : glyph {
                    Image(nsImage: glyph).renderingMode(.template).resizable().interpolation(.high).scaledToFit().frame(width: 27, height: 27)
                } else {
                    Image(systemName: icon).font(.system(size: 25, weight: .semibold))
                }
            }
                .blur(radius: hovering ? 6 : 0)
                .opacity(hovering ? 0.45 : 1)
                .scaleEffect(hovering ? 1.15 : 1)
            if hovering {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            } else if let caption {
                Text(caption)
                    .font(.system(size: 9, weight: .bold)).monospacedDigit()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 5)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .background {
            ZStack(alignment: .bottom) {
                shape.fill(LinearGradient(colors: [tint.opacity(0.82), tint], startPoint: .top, endPoint: .bottom))
                Rectangle().fill(Color.black.opacity(0.35)).frame(maxHeight: fill > 0 ? .infinity : 0)
            }
            .clipShape(shape)
        }
        .scaleEffect(hovering ? 1.04 : 1)
        .opacity(isEnabled ? 1 : disabledOpacity)
        .contentShape(Rectangle())
        .help(title)
        .accessibilityLabel(title)
    }
}

/// PC 명령마다 화면에 사용할 타일 색을 정합니다.
extension PCAction {
    var tint: Color {
        switch self {
        case .monitorOff: return Color(red: 0.36, green: 0.40, blue: 0.52)
        case .sleep: return .indigo
        case .restart: return .orange
        case .shutdown: return Color(red: 0.90, green: 0.26, blue: 0.24)
        }
    }
}

/// 한 번 눌러 실행하는 명령 타일입니다.
struct Tile: View {
    let title: String
    let icon: String
    var glyph: NSImage?
    var hoverGlyph: NSImage?
    var hoverTint: Color?
    var caption: String?
    let tint: Color
    let action: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            // 비활성 Button은 이미 흐려지므로 중복으로 너무 흐리게 만들지 않는다.
            TileFace(title: title, icon: icon, glyph: glyph, hoverGlyph: hoverGlyph, hoverTint: hoverTint, caption: caption,
                     tint: tint, hovering: state.hovering && isEnabled, fill: 0, disabledOpacity: 0.8)
                .animation(.easeOut(duration: 0.18), value: state.hovering)
        }
        .buttonStyle(.plain)
        .onHover { state.hover($0, enabled: isEnabled) }
    }
}

/// 실수로 실행하지 않도록 길게 눌러야 하는 명령 타일입니다.
struct HoldTile: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void
    let onShortPress: () -> Void
    @StateObject private var state = PressState()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TileFace(title: title, icon: icon, tint: tint, hovering: state.hovering, fill: state.pressing ? 1 : 0)
            .animation(state.pressing ? .linear(duration: PressState.holdDuration) : .easeOut(duration: 0.15), value: state.pressing)
            .animation(.easeOut(duration: 0.18), value: state.hovering)
            .onHover { state.hover($0, enabled: isEnabled) }
            .onLongPressGesture(minimumDuration: PressState.holdDuration, maximumDistance: 40) {
                state.fired = true
                action()
            } onPressingChanged: { pressing in
                if pressing { state.fired = false } else if !state.fired { onShortPress() }
                state.pressing = pressing
            }
            .help("\(title): 1초 동안 길게 누르세요")
            .accessibilityLabel("\(title) (길게 누르기)")
            .accessibilityAddTraits(.isButton)
    }
}
