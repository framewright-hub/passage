import AppKit
import CryptoKit
import Security
import SwiftUI


/// A release found on GitHub.
struct ReleaseInfo {
    let version: String
    let notes: String
    let zipURL: URL?
    let checksumURL: URL?
    var signatureURL: URL? = nil
}

/// Looks for a newer release on GitHub and installs it on request (same design as OneDisplay).
///
/// Installing means: download the release zip, compare its SHA-256 with the checksum published next to it,
/// unpack it, and accept it only if it is signed by the same identity as the running app. Then a small
/// helper waits for the app to quit, swaps the bundle and starts the new version. The index, drafts and
/// settings live outside the app bundle and are kept.
final class Updater: ObservableObject {
    static let shared = Updater()
    /// The public repository the releases are published in.
    static let repository = "framewright-hub/passage"
    static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases/latest")! }

    enum Stage: Equatable { case idle, downloading, verifying, installing, failed(String) }

    @Published var status: String?
    @Published var available: String?
    @Published var release: ReleaseInfo?
    @Published var checking = false
    @Published var stage: Stage = .idle
    /// Off until the student chooses (Setup > Privacy, Settings > Privacy or Settings > Updates): no connection before consent.
    @Published var autoCheck: Bool = UserDefaults.standard.object(forKey: "autoUpdateCheck") as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(autoCheck, forKey: "autoUpdateCheck")
            if autoCheck { Consents.record("autoUpdateCheck") } else { Consents.revoke("autoUpdateCheck", keepValue: true) }
        }
    }
    /// Whether the student has chosen yet. Until then neither choice is shown as selected.
    var decided: Bool { UserDefaults.standard.object(forKey: "autoUpdateCheck") != nil }

    var busy: Bool { stage == .downloading || stage == .verifying || stage == .installing }
    var lastCheck: Date? {
        let t = UserDefaults.standard.double(forKey: "lastUpdateCheck"); return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func fetchLatest(_ completion: @escaping (_ release: ReleaseInfo?, _ error: String?) -> Void) {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Passage", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            var found: ReleaseInfo?, message: String?
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { message = error.localizedDescription }
            else if code == 404 { message = "No releases published yet." }
            else if code != 200 { message = "GitHub answered with status \(code)." }
            else if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = json["tag_name"] as? String {
                let assets = (json["assets"] as? [[String: Any]]) ?? []
                func asset(_ suffix: String) -> URL? {
                    assets.first { ($0["name"] as? String)?.hasSuffix(suffix) == true }
                        .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:)).flatMap { isReleaseAsset($0) ? $0 : nil }
                }
                found = ReleaseInfo(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")),
                                    notes: (json["body"] as? String) ?? "", zipURL: asset(".zip"), checksumURL: asset(".zip.sha256"),
                                    signatureURL: asset(".zip.sig"))
            }
            else { message = "The answer from GitHub could not be read." }
            DispatchQueue.main.async { completion(found, message) }
        }.resume()
    }

    /// Only https downloads from this repository's releases on github.com are accepted, whatever the answer names.
    static func isReleaseAsset(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
            && url.path.hasPrefix("/\(repository)/releases/download/") && !url.path.contains("/../")
    }

    /// Manual checks report every outcome; automatic ones stay quiet unless a newer version exists.
    func check(manual: Bool) {
        guard !checking else { return }
        checking = true
        if manual { status = "Checking…" }
        Activity.shared.record(to: "GitHub", manual ? "request for the list of Passage releases (Check Now)" : "daily request for the list of Passage releases")
        Updater.fetchLatest { [weak self] found, error in
            guard let self else { return }
            self.checking = false
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            if let found {
                if Updater.isNewer(found.version, than: appVersion) {
                    self.release = found
                    self.available = found.version
                    self.status = "Version \(found.version) is available."
                    if !manual { AppController.shared?.showUpdates() }
                } else {
                    self.available = nil
                    self.status = "Passage \(appVersion) is the latest version."
                }
            } else if manual {
                self.status = "Could not check for updates. \(error ?? "")"
            }
        }
    }

    /// At most one automatic check a day, and only when the option is on.
    func checkAutomaticallyIfDue() {
        #if APPSTORE
        return   // the App Store updates the app (guideline 2.4.5)
        #endif
        guard autoCheck else { return }
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastUpdateCheck") > 24 * 3600 else { return }
        check(manual: false)
    }

    func openReleasePage() { NSWorkspace.shared.open(Updater.releasesPage) }

    func installAndRelaunch() {
        guard let release, !busy else { return }
        stage = .downloading
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = Updater.install(release, relaunch: true) { step in DispatchQueue.main.async { self.stage = step } }
            DispatchQueue.main.async {
                if let failure { self.stage = .failed(failure) } else { NSApp.terminate(nil) }
            }
        }
    }

    /// The whole installation, synchronous. Returns nil on success or the reason it stopped.
    static func install(_ release: ReleaseInfo, relaunch: Bool, progress: (Stage) -> Void) -> String? {
        let fm = FileManager.default
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else { return "Passage is not running from an app bundle." }
        if target.path.contains("/AppTranslocation/") { return "Move Passage to the Applications folder first, then update." }
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            return "The folder that holds Passage cannot be changed by this account. Download the update from the release page."
        }
        guard let zipURL = release.zipURL, let checksumURL = release.checksumURL, isReleaseAsset(zipURL), isReleaseAsset(checksumURL) else {
            return "This release has no download for the app."
        }
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) else {
            return "Could not create a temporary folder."
        }
        var keepWork = false
        defer { if !keepWork { try? fm.removeItem(at: work) } }

        progress(.downloading)
        guard let zipData = fetch(zipURL), let sumData = fetch(checksumURL), sumData.count < 4096, let sumText = String(data: sumData, encoding: .utf8) else {
            return "The download failed. Check the connection and try again."
        }
        progress(.verifying)
        let expected = sumText.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)?.lowercased() ?? ""
        let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard expected.count == 64, expected == actual else { return "The download does not match its checksum." }
        // The checksum comes from the same release, so it only catches a broken download. The Ed25519 signature is made
        // with a key that never leaves Framewright's own storage, so a release changed by anyone else is refused (C2).
        if let key = updateKey {
            guard let sigURL = release.signatureURL, isReleaseAsset(sigURL), let sig = fetch(sigURL), sig.count < 1024,
                  let sigText = String(data: sig, encoding: .utf8),
                  ed25519Valid(zipData, signature: sigText, publicKey: key) else {
                return "The download is not signed by Framewright, so it was not installed. Download Passage from the release page instead."
            }
        }
        let zip = work.appendingPathComponent("update.zip")
        guard (try? zipData.write(to: zip)) != nil, run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) == 0 else {
            return "The download could not be unpacked."
        }
        let fresh = work.appendingPathComponent("Passage.app")
        let kind = try? fresh.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard kind?.isDirectory == true, kind?.isSymbolicLink != true else { return "The download is not a newer Passage." }
        guard let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String, isNewer(version, than: appVersion) else {
            return "The download is not a newer Passage."
        }
        if let reason = signatureProblem(of: fresh) { return reason }

        progress(.installing)
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$2.previous"
        if mv "$2" "$2.previous" && mv "$3" "$2"; then rm -rf "$2.previous"; else [ -d "$2" ] || mv "$2.previous" "$2"; fi
        rm -rf "$4"
        [ "$5" = "1" ] && open "$2"
        exit 0
        """
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), target.path, fresh.path, work.path, relaunch ? "1" : "0"]
        guard (try? helper.run()) != nil else { return "The installer could not be started." }
        keepWork = true
        return nil
    }

    /// The public half of Framewright's update key, put into Info.plist by scripts/build-app.sh from
    /// packaging/update-key.pub. Builds without it (development) rely on the checksum and code signature alone.
    static var updateKey: String? {
        (Bundle.main.object(forInfoDictionaryKey: "PassageUpdateKey") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether `signature` (base64) is a valid Ed25519 signature of `data` for `publicKey` (base64, 32 bytes).
    static func ed25519Valid(_ data: Data, signature: String, publicKey: String) -> Bool {
        guard let k = Data(base64Encoded: publicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
              let s = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: k) else { return false }
        return key.isValidSignature(s, for: data)
    }

    private static func fetch(_ url: URL) -> Data? {
        var request = URLRequest(url: url)
        request.setValue("Passage", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120
        var result: Data?
        let done = DispatchSemaphore(value: 0)
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Nil when `bundle` has a valid signature from the same identity as the running app.
    private static func signatureProblem(of bundle: URL) -> String? {
        var me: SecCode?, meStatic: SecStaticCode?, requirement: SecRequirement?, candidate: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &meStatic) == errSecSuccess, let meStatic,
              SecCodeCopyDesignatedRequirement(meStatic, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(bundle as CFURL, [], &candidate) == errSecSuccess, let candidate else {
            return "The signature of the download could not be read."
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(candidate, flags, requirement) == errSecSuccess else {
            return "The download is not signed by the same developer as this copy of Passage. Nothing was changed. "
                + "If you built this copy yourself, update from the source or download the release by hand."
        }
        return nil
    }
}

extension AttributedString {
    /// The same text with nothing to click. Text that comes from outside (an AI answer written from PDF passages,
    /// release notes) may carry Markdown links; showing them as plain text keeps a click from opening a web page
    /// or another app the student did not choose.
    func withoutLinks() -> AttributedString {
        var out = self
        for run in out.runs where run.link != nil { out[run.range].link = nil }
        return out
    }
}

/// Release notes as written on GitHub: headings, bullets and paragraphs. The checksum line is left out.
struct ReleaseNotes: View {
    let text: String
    private var lines: [String] {
        text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains("SHA-256") }
    }
    private func inline(_ s: String) -> AttributedString {
        ((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)).withoutLinks()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("#") {
                    Text(inline(line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))).font(.callout.weight(.semibold)).padding(.top, 2)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    Label { Text(inline(String(line.dropFirst(2)))) } icon: { Image(systemName: "circle.fill").font(.system(size: 4)) }
                        .font(.callout)
                } else {
                    Text(inline(line)).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
