import Foundation

/// Folders and files the user chose, kept as security-scoped bookmarks. Outside the App Sandbox a plain path
/// would do; inside it (the Mac App Store build) only a bookmark made from the user's own choice in an open
/// panel gives access again after a restart. Both builds use the same code.
enum Access {
    private static var open: [String: URL] = [:]

    static func remember(_ url: URL, key: String) {
        let data = (try? url.bookmarkData(options: Platform.bookmarkCreation, includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        UserDefaults.standard.set(data, forKey: "bookmark.\(key)")
        start(url, key: key)
    }

    /// The remembered location, with access started; nil when there is none or it can no longer be found.
    static func restore(_ key: String) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: "bookmark.\(key)") else { return nil }
        var stale = false
        let url = (try? URL(resolvingBookmarkData: data, options: Platform.bookmarkResolution, relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))
        guard let url else { return nil }
        start(url, key: key)
        if stale { remember(url, key: key) }
        return url
    }

    static func forget(_ key: String) {
        open[key]?.stopAccessingSecurityScopedResource()
        open[key] = nil
        UserDefaults.standard.removeObject(forKey: "bookmark.\(key)")
    }

    private static func start(_ url: URL, key: String) {
        if let old = open[key], old != url { old.stopAccessingSecurityScopedResource() }
        if open[key] != url, url.startAccessingSecurityScopedResource() { open[key] = url }
    }

    /// True in the Mac App Store build, which runs in the App Sandbox.
    static var sandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }
}
