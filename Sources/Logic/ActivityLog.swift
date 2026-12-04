// 최근 작업 기록을 저장하고 읽으며 보관 개수를 제한합니다.
import Foundation
import Combine

/// 놓친 안내를 다시 읽을 수 있도록 최근 작업 기록을 보관합니다.
@MainActor
final class ActivityLog: ObservableObject {
    /// 작업 한 번의 시각과 안내 또는 오류를 담습니다.
    struct Entry: Identifiable, Codable {
        var id = UUID()
        let time: Date
        let text: String
        let isError: Bool
    }

    static let shared = ActivityLog()
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var storageError: String?
    private let file: URL

    init(file: URL = AppPaths.dir.appendingPathComponent("activity.json")) {
        self.file = file
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let saved = try? decoder.decode([Entry].self, from: data) {
            entries = Array(saved.suffix(200))
        }
    }

    func add(_ text: String, isError: Bool = false) {
        let text = text.trimmed
        guard !text.isEmpty else { return }
        let now = Date()
        if let previous = entries.last, previous.text == text, previous.isError == isError,
           (0..<2).contains(now.timeIntervalSince(previous.time)) { return }
        entries.append(Entry(time: now, text: text, isError: isError))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    var plainText: String {
        entries.reversed().map { entry in
            "\(entry.time.formatted(date: .numeric, time: .standard)) \(entry.isError ? "[오류] " : "")\(entry.text)"
        }.joined(separator: "\n")
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(entries)
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            storageError = nil
        } catch {
            // 기록 저장 오류를 다시 기록하면 반복되므로 화면에서만 알린다.
            storageError = "기록을 파일에 저장하지 못했습니다. 지금 보이는 내용은 복사할 수 있습니다."
        }
    }
}
