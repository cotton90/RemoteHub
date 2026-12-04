// 연결 진단 결과를 읽고 복사하는 팝오버입니다.
import SwiftUI

/// 연결 진단 결과와 해결 방법을 보여주는 팝오버입니다.
@MainActor
struct DiagnosisView: View {
    let device: Device
    @StateObject private var diagnosis = Diagnosis()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("연결 문제 확인").font(.headline)
            Text("PC를 깨우거나 설정을 바꾸지 않습니다.").font(.caption).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(diagnosis.steps) { step in
                        HStack(alignment: .top, spacing: 9) {
                            symbol(step.state).frame(width: 16, height: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(step.title).font(.callout.weight(.medium))
                                Text(step.detail).font(.caption).foregroundStyle(.secondary)
                                if let fix = step.suggestedFix {
                                    Text(fix).font(.caption).foregroundStyle(step.state == .failed ? Color.red : Color.orange)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Divider()
            HStack {
                Button("다시 확인") { diagnosis.run(device: device) }.disabled(diagnosis.running)
                Spacer()
                Button("결과 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diagnosis.plainText, forType: .string)
                }.disabled(diagnosis.steps.isEmpty || diagnosis.running)
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320, height: 440)
        .onAppear { diagnosis.run(device: device) }
        .onDisappear { diagnosis.cancel() }
    }

    @ViewBuilder private func symbol(_ state: DiagnosisStep.State) -> some View {
        switch state {
        case .checking: ProgressView().controlSize(.small)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}
