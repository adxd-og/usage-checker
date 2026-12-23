import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P4, item 5, and its amendment A4: an error that repeats
/// the caller's words holds them to 200 characters, the ellipsis included. `TerminalStringEchoTests`
/// pins the function at 200 and 300; this is the boundary itself and the unit it counts in, as
/// the CLI's parser and the MCP server answer.
final class TerminalStringEchoVerificationTests: XCTestCase {
    private func commandError(_ argument: String) -> String? {
        guard case .usageError(let message) = CLICommand.parse([argument]) else { return nil }
        return message
    }

    /// The reply to an unknown method, checked to be the same JSON-RPC error object as before.
    private func serverError(method: String) throws -> String {
        let request = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 3, "method": method])
        let line = try XCTUnwrap(MCPServer.handle(
            String(decoding: request, as: UTF8.self), snapshot: nil,
            now: Date(timeIntervalSince1970: 1_788_693_600)
        ))
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(Set(reply.keys), ["error", "id", "jsonrpc"])
        XCTAssertEqual(reply["id"] as? Int, 3)
        let error = try XCTUnwrap(reply["error"] as? [String: Any])
        XCTAssertEqual(Set(error.keys), ["code", "message"])
        XCTAssertEqual(error["code"] as? Int, -32601)
        return try XCTUnwrap(error["message"] as? String)
    }

    func testAWordOfTwoHundredCharactersComesWholeAndOneMoreIsCut() throws {
        for count in [199, 200] {
            let word = String(repeating: "x", count: count)
            XCTAssertEqual(commandError(word), "Unknown command: \(word)", "\(count)")
            XCTAssertEqual(try serverError(method: word), "Method not found: \(word)", "\(count)")
        }
        let cut = String(repeating: "x", count: 199) + "…"
        let word = String(repeating: "x", count: 201)
        XCTAssertEqual(commandError(word), "Unknown command: \(cut)")
        XCTAssertEqual(try serverError(method: word), "Method not found: \(cut)")
    }

    /// One family is one character in five scalars and eight UTF-16 units: 200 of them are
    /// inside the bound, and a cut falls between two of them.
    func testTheBoundCountsCharactersSoAJoinedEmojiIsNeverSplit() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let whole = String(repeating: family, count: 200)

        XCTAssertEqual(commandError(whole), "Unknown command: \(whole)")
        XCTAssertEqual(
            commandError(String(repeating: family, count: 201)),
            "Unknown command: " + String(repeating: family, count: 199) + "…"
        )
    }
}
