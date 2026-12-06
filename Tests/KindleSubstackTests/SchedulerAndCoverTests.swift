import AppKit
import Foundation
import XCTest
@testable import KindleSubstackCore

final class SchedulerAndCoverTests: XCTestCase {
    func testFridayAfternoonLaunchdPlistConfig() {
        let schedule = ScheduleConfig(calendarWeekday: 6, hour: 15, minute: 0, isEnabled: true)
        XCTAssertEqual(schedule.launchdWeekday, 5) // launchd: 5 = Friday
        XCTAssertEqual(schedule.weekdayName, "Friday")
        XCTAssertEqual(schedule.formattedTime, "15:00")

        let manager = LaunchAgentManager()
        let plist = manager.buildPlistDictionary(executablePath: "/usr/local/bin/KindleSubstack", schedule: schedule)
        XCTAssertEqual(plist["Label"] as? String, LaunchAgentManager.label)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/usr/local/bin/KindleSubstack", "--run-scheduled"])

        let interval = plist["StartCalendarInterval"] as? [String: Int]
        XCTAssertEqual(interval?["Weekday"], 5)
        XCTAssertEqual(interval?["Hour"], 15)
        XCTAssertEqual(interval?["Minute"], 0)
    }

    func testCoverFolderSequentialRotationAndJPEGConversion() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        guard let sampleJPEG = CoverImageProcessor.generateFallbackCoverJPEG(title: "Sample", articleCount: 1) else {
            XCTFail("Expected sample JPEG")
            return
        }

        try sampleJPEG.write(to: tempDir.appendingPathComponent("cover1.jpg"))
        try sampleJPEG.write(to: tempDir.appendingPathComponent("cover2.jpg"))
        try Data("not an image".utf8).write(to: tempDir.appendingPathComponent("notes.txt"))

        let first = CoverFolderProvider.pickCover(
            from: tempDir.path,
            mode: .sequential,
            lastUsedFileName: nil
        )
        XCTAssertEqual(first?.fileName, "cover1.jpg")
        XCTAssertEqual([UInt8](first?.jpegData.prefix(2) ?? Data()), [0xFF, 0xD8])

        let second = CoverFolderProvider.pickCover(
            from: tempDir.path,
            mode: .sequential,
            lastUsedFileName: first?.fileName
        )
        XCTAssertEqual(second?.fileName, "cover2.jpg")

        let wrapped = CoverFolderProvider.pickCover(
            from: tempDir.path,
            mode: .sequential,
            lastUsedFileName: second?.fileName
        )
        XCTAssertEqual(wrapped?.fileName, "cover1.jpg")
    }
}
