import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: the version read starts a program this app did not write.
/// One that never answers is given up, so the next opening of Settings can ask again. The `claude`
/// here is a shell script of the test's.
final class ClaudeVersionReaderVerificationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeVersionReaderVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The reader gives it ten seconds; the bound leaves room for a busy Mac and is well under the
    /// minute the script would take.
    func testAClaudeThatNeverAnswersIsGivenUp() async throws {
        let file = directory.appendingPathComponent("claude")
        try "#!/bin/sh\nexec sleep 60\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)

        let started = Date()
        let printed = await ClaudeVersionReader.printedVersion(of: file.path, environment: ["PATH": "/usr/bin:/bin"])

        XCTAssertNil(printed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 45)
    }
}
