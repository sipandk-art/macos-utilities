import Foundation

// Никакой сети и запуска GUI в обработчике statusLine.
guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[1]) else { exit(1) }
let data = FileHandle.standardInput.readDataToEndOfFile()
let directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/MacOS Utilities/Profiles/\(id.uuidString)")
let sample = try? ClaudeSample.parse(data, at: Date())
if let sample, let encoded = try? JSONEncoder().encode(sample) {
    let file = directory.appendingPathComponent("claude.json")
    try? encoded.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
}
if CommandLine.arguments[2] == "pipe" {
    // Только по конвейеру исходному statusLine. Никаких копий ввода на диске.
    FileHandle.standardOutput.write(data)
} else if let sample {
    print(sample.summary)
}
