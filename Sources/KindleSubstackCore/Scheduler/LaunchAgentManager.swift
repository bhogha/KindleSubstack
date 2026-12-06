import Foundation

public enum LaunchAgentError: Error, LocalizedError {
    case executableNotFound
    case launchctlFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return "Could not determine the KindleSubstack executable path."
        case .launchctlFailed(let detail):
            return "launchctl failed: \(detail)"
        }
    }
}

public final class LaunchAgentManager: Sendable {
    public static let label = "com.kindlesubstack.scheduler"

    public var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }

    public var logsDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/KindleSubstack", isDirectory: true)
    }

    public init() {}

    public func isInstalled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public func buildPlistDictionary(executablePath: String, schedule: ScheduleConfig) -> [String: Any] {
        [
            "Label": Self.label,
            "ProgramArguments": [executablePath, "--run-scheduled"],
            "StartCalendarInterval": [
                "Weekday": schedule.launchdWeekday,
                "Hour": schedule.hour,
                "Minute": schedule.minute
            ],
            "RunAtLoad": false,
            "StandardOutPath": logsDirectoryURL.appendingPathComponent("scheduler.out.log").path,
            "StandardErrorPath": logsDirectoryURL.appendingPathComponent("scheduler.err.log").path
        ]
    }

    public func installOrUpdate(schedule: ScheduleConfig, executablePath: String? = nil) throws {
        guard schedule.isEnabled else {
            try uninstall()
            return
        }

        guard let resolvedPath = executablePath ?? Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first else {
            throw LaunchAgentError.executableNotFound
        }

        let fm = FileManager.default
        try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)

        let plistDict = buildPlistDictionary(executablePath: resolvedPath, schedule: schedule)
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)

        // Reload via launchctl
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(Self.label)"])
        let bootstrap = runLaunchctl(["bootstrap", "gui/\(uid)", plistURL.path])
        if bootstrap.exitCode != 0 {
            // Fallback for older/non-GUI contexts
            let load = runLaunchctl(["load", "-w", plistURL.path])
            if load.exitCode != 0 {
                throw LaunchAgentError.launchctlFailed(bootstrap.stderr.isEmpty ? load.stderr : bootstrap.stderr)
            }
        }
    }

    public func uninstall() throws {
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(Self.label)"])
        _ = runLaunchctl(["unload", "-w", plistURL.path])
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    @discardableResult
    private func runLaunchctl(_ arguments: [String]) -> (exitCode: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8) ?? ""
            return (process.terminationStatus, errStr.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
