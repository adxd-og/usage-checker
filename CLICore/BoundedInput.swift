import Foundation

/// A read of somebody else's output that is not trusted for its size: it keeps a bounded
/// amount and reads on past it all the same (spec 2026-12-23 backlog closure § P4, item 2).
///
/// Stopping at the bound would close the pipe on a writer in the middle of its write, and a
/// writer that gets `EPIPE` reports the reader as broken. So past the bound the bytes are
/// read and dropped, up to `drainLimit`: a writer that never stops sending must not hold the
/// reader for ever. The limit counts bytes, not time: a writer that goes quiet with the pipe
/// open is waited for, as it was before.
enum BoundedInput {
    /// The most `brioche statusline` keeps of what Claude Code pipes in: 1 MiB. The
    /// documented payload is a few KB.
    static let statusLinePayloadLimit = 1024 * 1024

    /// The most an input that is not kept is read for, in all: 64 MiB, to within a chunk. A
    /// writer that sends more finds the reading end closed.
    static let drainLimit = 64 * 1024 * 1024

    /// Everything `next` hands out until it answers empty data, which is how a pipe says it
    /// is closed. nil when that came to more than `limit` bytes: half a payload is no
    /// payload. An input with nothing in it is empty, not nil.
    static func read(limit: Int, next: () -> Data) -> Data? {
        var kept = Data()
        var total = 0
        var overflowed = false
        while !overflowed || total < drainLimit {
            let chunk = next()
            if chunk.isEmpty { return overflowed ? nil : kept }
            total += chunk.count
            if overflowed { continue }
            if chunk.count > limit - kept.count {
                overflowed = true
                kept = Data()
            } else {
                kept.append(chunk)
            }
        }
        return nil
    }
}
