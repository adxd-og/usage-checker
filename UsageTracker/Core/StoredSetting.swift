import Combine
import Foundation

/// A setting of `SettingsStore`, kept under a key of `AppDefaults.store` (spec 2026-12-23 backlog
/// closure § P8, line 77). It reads the key at every read: a change made by another process or a
/// second copy of the app counts from the next read, and a key that is gone reads the default.
///
/// Until 4.5 the settings were `@AppStorage`, which follows its key only until the app writes the
/// setting itself, and hands back that value for the rest of the run.
///
/// Measured on macOS 27: `@AppStorage` in an `ObservableObject` sends the object's `objectWillChange`
/// for a write through the property, for one past it and for one by another process. So does this one:
/// a write through the property is announced here, once and before the value moves, as `@Published`
/// does it, and every other change of the key by the owner's `StoredSettingWatch`.
@propertyWrapper
struct StoredSetting<Value: StoredSettingValue>: StoredSettingKey {
    let key: String
    /// Evaluated once, as the store is made: what is installed on this Mac is looked up at launch.
    private let defaultValue: Value

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        defaultValue = wrappedValue
    }

    var wrappedValue: Value {
        get { Value.stored(in: AppDefaults.store, forKey: key) ?? defaultValue }
        nonmutating set { AppDefaults.store.set(newValue.storedForm, forKey: key) }
    }

    /// How a property of a class is read and written: with the object at hand, which `wrappedValue`
    /// alone does not know.
    @MainActor
    static subscript<Owner: StoredSettingOwner>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, Value>,
        storage storage: ReferenceWritableKeyPath<Owner, StoredSetting<Value>>
    ) -> Value {
        get { owner[keyPath: storage].wrappedValue }
        set {
            let setting = owner[keyPath: storage]
            owner.objectWillChange.send()
            owner.settingsWatch.announced(setting.key) { setting.wrappedValue = newValue }
        }
    }
}

/// What the watch asks of a setting, whatever its kind.
protocol StoredSettingKey {
    var key: String { get }
}

/// An object with `@StoredSetting` properties. It starts its watch at the end of its `init`.
@MainActor
protocol StoredSettingOwner: ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    var settingsWatch: StoredSettingWatch { get }
}

/// Tells the owner's observers of a change that did not come through a property: a write straight into
/// the store, a removal, `defaults write`, a second copy of the app. It only tells, and writes nothing.
///
/// A domain replaced whole in this process (`setPersistentDomain`) is told to nobody, by `@AppStorage`
/// neither. Only the tests do that.
@MainActor
final class StoredSettingWatch: NSObject {
    private var keys: [String] = []
    private var tell: (() -> Void)?
    /// The key a property is writing this moment. That write is announced already.
    private var announcedKey: String?

    /// Watches the key of every `@StoredSetting` the owner has.
    func start(for owner: some StoredSettingOwner) {
        tell = { [weak owner] in owner?.objectWillChange.send() }
        keys = Mirror(reflecting: owner).children.compactMap { ($0.value as? any StoredSettingKey)?.key }
        for key in keys { AppDefaults.store.addObserver(self, forKeyPath: key, options: [], context: nil) }
    }

    /// Runs a write that has been announced.
    func announced(_ key: String, _ write: () -> Void) {
        let outer = announcedKey
        announcedKey = key
        defer { announcedKey = outer }
        write()
    }

    /// Comes on the thread that writes: keep awake and Sparkle write on threads of their own.
    nonisolated override func observeValue(
        forKeyPath keyPath: String?, of _: Any?, change _: [NSKeyValueChangeKey: Any]?,
        context _: UnsafeMutableRawPointer?
    ) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { changed(keyPath) }
        } else {
            DispatchQueue.main.async { self.changed(keyPath) }
        }
    }

    private func changed(_ key: String?) {
        guard key != announcedKey else { return }
        tell?()
    }

    deinit {
        for key in keys { AppDefaults.store.removeObserver(self, forKeyPath: key) }
    }
}

/// A value `StoredSetting` keeps. Each kind is read by the accessor `@AppStorage` reads it by, so what
/// an older build or `defaults write` stored goes on meaning the same: "YES" is true, "90" is 90.
protocol StoredSettingValue {
    /// nil where the key holds nothing, or nothing this kind can be read from.
    static func stored(in store: UserDefaults, forKey key: String) -> Self?
    var storedForm: Any { get }
}

extension StoredSettingValue {
    var storedForm: Any { self }
}

extension Bool: StoredSettingValue {
    static func stored(in store: UserDefaults, forKey key: String) -> Bool? {
        store.object(forKey: key) == nil ? nil : store.bool(forKey: key)
    }
}

extension Int: StoredSettingValue {
    static func stored(in store: UserDefaults, forKey key: String) -> Int? {
        store.object(forKey: key) == nil ? nil : store.integer(forKey: key)
    }
}

extension Double: StoredSettingValue {
    static func stored(in store: UserDefaults, forKey key: String) -> Double? {
        store.object(forKey: key) == nil ? nil : store.double(forKey: key)
    }
}

extension String: StoredSettingValue {
    static func stored(in store: UserDefaults, forKey key: String) -> String? {
        store.string(forKey: key)
    }
}

/// An enum of strings only has to say that it is one: its raw value is stored, and a raw value no case
/// has reads as nothing stored.
extension StoredSettingValue where Self: RawRepresentable, RawValue == String {
    static func stored(in store: UserDefaults, forKey key: String) -> Self? {
        store.string(forKey: key).flatMap(Self.init(rawValue:))
    }

    var storedForm: Any { rawValue }
}
