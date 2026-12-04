// PC 전원 상태를 표현하는 모니터 그림과 버튼입니다.
import SwiftUI

/// PC 전원 상태를 그리며 켜기·끄기 확인을 여는 버튼입니다.
struct PowerIcon: View {
    @EnvironmentObject var store: Store
    let device: Device
    let online: Bool
    let known: Bool
    // true: 켜는 중, false: 끄는 중, nil: 변화 없음
    let powering: Bool?
    let busy: Bool
    @StateObject private var state = PressState()

    private static let size: CGFloat = 198
    private static let onImage = image("pc-on")
    private static let offImage = image("pc-off")
    private static let loadingImage = image("pc-loading")
    private static func image(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }

    private var usable: Bool { known && !busy }

    var body: some View {
        // 그림을 흐리게 만들지 않으려고 버튼을 비활성화하는 대신 누름만 무시한다.
        Button {
            if usable { store.askPower(device, turnOn: !online) }
        } label: {
            artwork
        }
        .buttonStyle(.plain)
        .onHover { state.hover($0, enabled: usable) }
        .help(online ? "누르면 PC를 끌지 묻습니다" : "누르면 PC를 켤지 묻습니다")
        .accessibilityLabel(online ? "PC 끄기" : "PC 켜기")
    }

    // 전원이 바뀌는 동안에는 빈 화면을 써서 켜짐·꺼짐 그림이 겹치지 않게 한다.
    private var artwork: some View {
        let changing = powering != nil
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [(online ? Color.red : Color.accentColor).opacity(0.28), .clear],
                                     center: .center, startRadius: 30, endRadius: Self.size * 0.56))
                .frame(width: Self.size * 1.1, height: Self.size * 1.1)
                .opacity(state.hovering ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: state.hovering)

            if let off = Self.offImage, let on = Self.onImage {
                ZStack {
                    picture(Self.loadingImage ?? off)
                    picture(off)
                        .opacity(!changing && !online ? 1 : 0)
                        .animation(.easeInOut(duration: 0.35), value: changing)
                        .animation(.easeInOut(duration: 0.35), value: online)
                    picture(on)
                        .opacity(!changing && online ? 1 : 0)
                        .animation(.easeInOut(duration: 0.6), value: changing)
                        .animation(.easeInOut(duration: 0.6), value: online)
                    if changing {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            Circle()
                                .trim(from: 0, to: 0.28)
                                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .frame(width: 26, height: 26)
                                .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1.0) * 360))
                        }
                        .offset(y: -Self.size * 0.09)
                        .transition(.opacity)
                    }
                }
                .opacity(known ? 1 : 0.5)
                .scaleEffect(state.hovering ? 1.04 : 1)
                .animation(.easeOut(duration: 0.15), value: state.hovering)
            } else {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 90))
                    .foregroundStyle(online ? .green : .red)
            }
        }
        .frame(width: Self.size + 14, height: Self.size + 14)
        .contentShape(Rectangle())
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: Self.size, height: Self.size)
    }
}
