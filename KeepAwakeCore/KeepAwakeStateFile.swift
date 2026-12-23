import Foundation

/// The daemon's state on disk (plan D8): `{"version":1,"state":…}`, written by the daemon only
/// (root-owned in `/Library/Application Support/Omelette/`), so `state()` answers after a
/// restart. A missing file, one that is not a JSON object or one with another version number reads
/// as nothing.
///
/// Inside the object each field stands alone (backlog closure spec 2026-12-23, P2 K1): one that
/// cannot be read is absent and the rest still counts, because the file is the daemon's only claim
/// on the sleep flag, and a claim lost leaves a Mac that never sleeps. A state that cannot be read
/// is none; when it was an armed one the claim outlives it (`loadArmedClaim`). What is written has
/// not changed.
struct KeepAwakeStateFile: Sendable {
    let url: URL

    static let currentVersion = 1

    fileprivate struct Envelope: Codable {
        var version: Int
        /// Always written; nil only when what the file holds cannot be read.
        var state: KeepAwakeState?
        /// What a stop could not clear (Task 9c); encoded only when present, so files without it
        /// still read.
        var failure: KeepAwakeFailure?
        /// A `pmset sleepnow` the daemon still owes (review C4, whole-branch W1), so a restart
        /// pays it; encoded only when true, so files without it still read and owe nothing.
        var sleepOwed: Bool?
        /// The daemon set the flag, or may have, and never saw it read clear since (reviewer
        /// V3): the next start clears it as its own. Encoded only when true, so files without
        /// it still read and own nothing.
        var ownsFlag: Bool?
        /// The state cannot be read and its key is `armed`. Found while reading, never written.
        var armedUnreadable = false

        private enum CodingKeys: String, CodingKey {
            case version, state, failure, sleepOwed, ownsFlag
        }

        private enum StateCodingKeys: String, CodingKey {
            case armed
        }
    }

    func load() -> KeepAwakeState? {
        envelope()?.state
    }

    /// The file says the daemon was armed, in a state that cannot be read: it set the flag, for
    /// how long is lost. False when the state reads, and without a file.
    func loadArmedClaim() -> Bool {
        envelope()?.armedUnreadable ?? false
    }

    /// The failure a stop recorded beside the state; nil when none.
    func loadFailure() -> KeepAwakeFailure? {
        envelope()?.failure
    }

    /// Whether a sleep was owed when the file was written; false without a file.
    func loadSleepOwed() -> Bool {
        envelope()?.sleepOwed ?? false
    }

    /// Whether the daemon owned the flag when the file was written; false without a file.
    func loadOwnsFlag() -> Bool {
        envelope()?.ownsFlag ?? false
    }

    func save(_ state: KeepAwakeState, failure: KeepAwakeFailure? = nil, sleepOwed: Bool = false, ownsFlag: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let envelope = Envelope(
            version: Self.currentVersion,
            state: state,
            failure: failure,
            sleepOwed: sleepOwed ? true : nil,
            ownsFlag: ownsFlag ? true : nil
        )
        try KeepAwakeCoding.encode(envelope).write(to: url, options: .atomic)
    }

    private func envelope() -> Envelope? {
        guard let data = try? Data(contentsOf: url),
              let envelope = KeepAwakeCoding.decode(Envelope.self, from: data),
              envelope.version == Self.currentVersion
        else { return nil }
        return envelope
    }
}

extension KeepAwakeStateFile.Envelope {
    /// In an extension, so the memberwise initialiser stays for `save`; `encode(to:)` stays
    /// synthesized and writes the optionals only when present.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let number = try? container.decode(Double.self, forKey: .version) {
            // A number that is no whole one is another version, not this one.
            version = Int(exactly: number) ?? 0
        } else {
            version = KeepAwakeStateFile.currentVersion
        }
        state = try? container.decodeIfPresent(KeepAwakeState.self, forKey: .state)
        failure = try? container.decodeIfPresent(KeepAwakeFailure.self, forKey: .failure)
        sleepOwed = try? container.decodeIfPresent(Bool.self, forKey: .sleepOwed)
        ownsFlag = try? container.decodeIfPresent(Bool.self, forKey: .ownsFlag)
        let stateKeys = try? container.nestedContainer(keyedBy: StateCodingKeys.self, forKey: .state)
        armedUnreadable = state == nil && stateKeys?.contains(.armed) == true
    }
}
