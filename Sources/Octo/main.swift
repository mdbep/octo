import AppKit

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(index + 1) {
    _ = NSApplication.shared
    Snapshot.run(to: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
} else if arguments.contains("--check") {
    Check.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    let bench = arguments.firstIndex(of: "--bench").map { Bench(delegate, arguments: Array(arguments.dropFirst($0 + 1))) }
    bench?.start()
    app.run()
}
