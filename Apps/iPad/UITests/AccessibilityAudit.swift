import XCTest

/// Runs the system accessibility audit (Xcode 15, iOS 17) on every section of the app with the sample library open.
/// Every issue is printed with its section; the test fails on the ones the audit judges reliably here. Run with:
///   cd Apps/iPad && xcodebuild test -scheme PassageMobile -destination 'platform=iOS Simulator,name=iPad (A16)'
///
/// Left out on purpose (7 December 2026, iPadOS 26 simulator):
/// - Contrast: the audit flagged text the Study Desk tokens give 9:1 to 15:1 (headers on the canvas, sidebar rows).
///   Contrast is checked from the tokens instead, by scripts/check-tokens.sh.
/// - "Dynamic Type partially unsupported": text grows with Dynamic Type up to Accessibility 2 and stops there by design.
/// - "Text clipped": the audit's guess that one-line labels may clip at larger sizes; checked by eye at XXXL and Accessibility 2.
/// - The "Aa" samples in Settings, Appearance: each shows one fixed text size to choose from.
final class AccessibilityAudit: XCTestCase {
    private let sections = ["Today", "Search", "All Documents", "Papers", "Notes", "Highlights",
                            "Reading List", "Literature Matrix", "Drafts", "Ask Your Library", "Copied", "Settings", "Today"]

    func testEverySection() throws {
        let app = XCUIApplication()
        app.launch()
        var failing: [String] = []
        for (n, name) in sections.enumerated() {
            open(name, in: app)
            try app.performAccessibilityAudit(for: .all.subtracting([.contrast, .textClipped])) { issue in
                let what = issue.element.map { "\($0.elementType) '\($0.label)' \($0.frame)" } ?? "no element: \(issue.detailedDescription)"
                let line = "\(n) \(name): \(issue.auditType) \(issue.compactDescription) [\(what)]"
                print("AUDIT", line)
                let partial = issue.compactDescription.contains("partially")
                let sample = issue.auditType == .dynamicType && issue.element?.label == "Aa"
                if !partial && !sample { failing.append(line) }
                return true
            }
        }
        XCTAssertTrue(failing.isEmpty, "\(failing.count) accessibility issues:\n" + failing.joined(separator: "\n"))
    }

    /// Chooses a section in the sidebar, showing the sidebar first when the window has folded it away.
    private func open(_ name: String, in app: XCUIApplication) {
        // rows with a count read "All Documents, 14"
        let row = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
        if !row.isHittable {
            for toggle in ["Show Sidebar", "ToggleSidebar", "Back"] where app.buttons[toggle].firstMatch.exists {
                app.buttons[toggle].firstMatch.tap()
                if row.waitForExistence(timeout: 1), row.isHittable { break }
            }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 3), "no sidebar row \(name)")
        row.tap()
        // the sidebar folds away with an animation; an audit during it sees half-transparent text
        Thread.sleep(forTimeInterval: 1.5)
    }
}
