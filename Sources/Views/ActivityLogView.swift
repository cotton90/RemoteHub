// 최근 작업 기록을 읽고 복사하거나 지우는 팝오버입니다.
import SwiftUI

/// 최근 작업과 오류를 읽고 복사하거나 지우는 팝오버입니다.
@MainActor
struct ActivityLogView: View {
    @ObservedObject var log: ActivityLog = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("최근 기록").font(.headline)
                Spacer()
                Text("\(log.entries.count)개").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if log.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock").font(.title2).foregroundStyle(.secondary)
                    Text("아직 기록이 없습니다").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(log.entries.reversed()) { entry in
                            HStack(alignment: .top, spacing: 9) {
                                Text(entry.time.formatted(.dateTime.hour().minute().second()))
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                    .frame(width: 66, alignment: .leading)
                                    .help(entry.time.formatted(date: .numeric, time: .standard))
                                Text(entry.text).font(.caption)
                                    .foregroundStyle(entry.isError ? Color.red : Color.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let error = log.storageError { Text(error).font(.caption2).foregroundStyle(.red) }
            Divider()
            HStack {
                Text("최근 200개까지 보관").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.plainText, forType: .string)
                }.disabled(log.entries.isEmpty)
                Button("지우기", role: .destructive) { log.clear() }.disabled(log.entries.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320, height: 360)
    }
}
