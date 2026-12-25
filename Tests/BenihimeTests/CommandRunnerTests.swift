import Foundation
import Testing
@testable import BenihimeCore

struct CommandRunnerTests {
    @Test func drainsLargeStandardOutputAndErrorWithoutDeadlocking() {
        let byteCount = 200_000
        let script = """
        /bin/dd if=/dev/zero bs=\(byteCount) count=1 2>/dev/null | /usr/bin/tr '\\0' o
        /bin/dd if=/dev/zero bs=\(byteCount) count=1 2>/dev/null | /usr/bin/tr '\\0' e >&2
        """
        let result = CommandRunner.run("/bin/sh", ["-c", script], timeout: 5)
        #expect(result.status == 0)
        #expect(result.stdout.utf8.count == byteCount)
        #expect(result.stderr.utf8.count == byteCount)
        #expect(result.stdout.first == "o")
        #expect(result.stderr.last == "e")
    }

    @Test func timeoutTerminatesHungProcess() {
        let start = Date()
        let result = CommandRunner.run("/bin/sleep", ["30"], timeout: 0.2)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(result.status == -2)
        #expect(result.stderr.contains("timeout"))
    }

    @Test func reportsFailureToStart() {
        let result = CommandRunner.run("/does/not/exist", [], timeout: 1)
        #expect(result.status == -1)
    }
}
