import Foundation

struct ProcessResult {
    let status: Int32   // 종료 코드. 실행 자체를 못 했으면 -1
    let output: String  // 받기로 한 쪽(표준 출력 또는 표준 오류)의 내용
}

enum ProcessCapture { case stdout, stderr, both }

/// 명령을 실행하고 끝날 때까지 기다린다.
/// 출력은 실행 중에 계속 읽어서 양이 많아도 멈추지 않고, 제한 시간을 넘기면 강제로 끝낸다.
/// - input: 주면 그 내용을 명령의 표준 입력으로 넘긴다.
func runProcess(_ executable: String, _ arguments: [String],
                capture: ProcessCapture, timeout: TimeInterval = 30, input: Data? = nil) async -> ProcessResult {
    await withCheckedContinuation { cont in
        DispatchQueue.global(qos: .utility).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            let pipe = Pipe()
            let inputPipe = input.map { _ in Pipe() }
            proc.standardInput = inputPipe ?? FileHandle.nullDevice
            if capture == .both {
                proc.standardOutput = pipe
                proc.standardError = pipe
            } else if capture == .stdout {
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice
            } else {
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = pipe
            }
            do { try proc.run() } catch {
                cont.resume(returning: ProcessResult(status: -1, output: ""))
                return
            }
            if let input, let inputPipe {
                inputPipe.fileHandleForWriting.write(input)
                try? inputPipe.fileHandleForWriting.close()
            }
            // 제한 시간이 지나면 끝내 달라고 하고, 2초 뒤에도 살아 있으면 강제로 끝낸다.
            let killer = DispatchWorkItem {
                guard proc.isRunning else { return }
                proc.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                    if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            killer.cancel()
            cont.resume(returning: ProcessResult(status: proc.terminationStatus,
                                                 output: String(decoding: data, as: UTF8.self)))   // 한글 Windows의 글자가 섞여도 나머지는 읽는다
        }
    }
}

/// ssh에 넘길 인자들 (명령 앞부분까지).
/// - knownHosts: 주면 원격 센터 전용 키만 쓰고 호스트 기록도 그 파일에 따로 둔다 (PC용).
///               nil이면 이 Mac의 기본 SSH 설정도 함께 쓴다 (공유기용).
func sshArguments(key: String, knownHosts: String?, user: String, host: String) -> [String] {
    var args = [
        "-i", key, "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=3", "-o", "ServerAliveCountMax=2",
        "-o", "StrictHostKeyChecking=accept-new",
    ]
    if let knownHosts {
        // 경로에 공백이 있으면 ssh가 여러 파일로 쪼개 읽으므로 따옴표로 감싼다.
        args += ["-o", "IdentitiesOnly=yes", "-o", "UserKnownHostsFile=\"\(knownHosts)\""]
    }
    return args + ["\(user)@\(host)"]
}

/// SSH로 원격 명령을 실행하고 끝날 때까지 기다린다. 돌려주는 output은 ssh의 오류 메시지다.
func runSSH(key: String, knownHosts: String?, user: String, host: String, command: String) async -> ProcessResult {
    let args = sshArguments(key: key, knownHosts: knownHosts, user: user, host: host) + [command]
    return await runProcess("/usr/bin/ssh", args, capture: .stderr)
}

/// 표준 입력으로 받은 PowerShell 스크립트를 실행하는 원격 명령줄.
/// 스크립트를 명령줄에 싣지 않으므로 길이 제한(약 8천 자)에 걸리지 않고, PC에 파일을 남기지도 않는다.
let remoteScriptCommand = powershellCommand("$s = [Console]::In.ReadToEnd(); Invoke-Expression $s")

/// PowerShell 스크립트를 SSH로 PC에서 실행한다. output은 스크립트가 출력한 내용이다.
func runRemoteScript(key: String, knownHosts: String, user: String, host: String, script: String,
                     timeout: TimeInterval = 60) async -> ProcessResult {
    let args = sshArguments(key: key, knownHosts: knownHosts, user: user, host: host) + [remoteScriptCommand]
    // ssh 자체의 오류(연결 실패 등)도 함께 받아, 실패했을 때 이유를 보여 줄 수 있게 한다.
    return await runProcess("/usr/bin/ssh", args, capture: .both, timeout: timeout, input: Data(script.utf8))
}

/// PowerShell 스크립트를 따옴표 걱정 없이 원격에 넘길 수 있는 명령줄로 바꾼다. (짧은 스크립트용)
func powershellCommand(_ script: String) -> String {
    let data = script.data(using: .utf16LittleEndian) ?? Data()
    return "powershell -NoProfile -EncodedCommand " + data.base64EncodedString()
}

extension String {
    /// 앞뒤 공백을 뗀 문자열
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 마지막 줄 (오류 메시지를 한 줄로 보여줄 때)
    var lastLine: String? { split(whereSeparator: \.isNewline).last.map(String.init) }
}
