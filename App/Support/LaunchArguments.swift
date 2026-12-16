import Foundation

/// Launch arguments for automated screenshots and testing, such as `-flykTab words`. They arrive
/// through `UserDefaults`. Only Debug builds read them; Release builds behave as if none were given.
enum LaunchArguments {
    static func bool(_ key: String) -> Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: key)
        #else
        false
        #endif
    }

    static func string(_ key: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: key)
        #else
        nil
        #endif
    }

    static func double(_ key: String) -> Double? {
        #if DEBUG
        UserDefaults.standard.object(forKey: key) != nil ? UserDefaults.standard.double(forKey: key) : nil
        #else
        nil
        #endif
    }

    /// True if the argument was given at all.
    static func isSet(_ key: String) -> Bool {
        #if DEBUG
        UserDefaults.standard.object(forKey: key) != nil
        #else
        false
        #endif
    }
}
