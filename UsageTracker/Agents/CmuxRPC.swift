import Foundation

/// The two requests that put a cmux tab in front, as newline-delimited JSON-RPC, and what
/// an answer to one means.
///
/// cmux (github.com/manaflow-ai/cmux) exposes no AppleScript and no tty addressing:
/// its socket takes `workspace.select` then `surface.focus`, the pair cmux's own Feed
/// sends to go to a tab. The ids travel as `workspace_id` and `surface_id`; under any
/// other name cmux answers `invalid_params`. `surface.focus` names no workspace on
/// purpose: cmux then looks the surface up, so a tab moved to another workspace since
/// the event is still found.
///
/// The lines are built by hand rather than through `JSONSerialization` so the exact
/// bytes are pinned by a test: this is a protocol, and key order is part of reading a
/// wire log. The ids are UUIDs, so there is nothing in them to escape.
enum CmuxRPC {
    static func requests(workspace: UUID, surface: UUID) -> [String] {
        [
            #"{"id":1,"method":"workspace.select","params":{"workspace_id":"\#(workspace.uuidString)"}}"#,
            #"{"id":2,"method":"surface.focus","params":{"surface_id":"\#(surface.uuidString)"}}"#,
        ]
    }

    /// cmux answers each request with one line, `{"id":…,"ok":true,"result":…}` or
    /// `{"id":…,"ok":false,"error":…}`, the keys in any order. A client it turns away gets
    /// a line of plain text instead.
    static func isAccepted(_ reply: String) -> Bool {
        let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any]
        return object?["ok"] as? Bool == true
    }
}
