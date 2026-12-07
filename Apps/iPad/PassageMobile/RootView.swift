import SwiftUI

/// Three columns on a full screen iPad, one column in Slide Over and narrow Split View (DESIGN.md, Layout).
struct RootView: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @StateObject private var columns = Box(NavigationSplitViewVisibility.all)

    var body: some View {
        // Rows are plain buttons that set the model, not List(selection:): on iPadOS a list's own selection in a
        // three column split view did not always take a tap (found on an iPad Air, 7.12.2026).
        Group {
            if model.section == .dashboard {
                // the Dashboard has nothing to show next to it, so it takes the whole width beside the sidebar
                NavigationSplitView(columnVisibility: $columns.value, preferredCompactColumn: $model.compactColumn) {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 220, ideal: 252, max: 280)
                } detail: {
                    DashboardColumn()
                        .background(look.content(scheme))
                }
            } else {
                NavigationSplitView(columnVisibility: $columns.value, preferredCompactColumn: $model.compactColumn) {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 220, ideal: 252, max: 280)
                } content: {
                    ResultsColumn()
                        .navigationSplitViewColumnWidth(min: 320, ideal: 372, max: 440)
                } detail: {
                    DetailColumn()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .bottom) { Toast() }
        // Under 1000 pt (portrait, Stage Manager) the sidebar folds away behind its button, so results and the page
        // keep their width (DESIGN.md, Layout); choosing a section in the opened sidebar folds it again.
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { width.value = geo.size.width; fit() }
                .onChange(of: geo.size.width) { _, w in width.value = w; fit() }
        })
        .onChange(of: model.section) { _, _ in fit() }
        // One text scale for the whole app: fixed sizes (look.ui, Theme.serif) follow the system text size through
        // look.system, text styles follow it on their own, and both stop at Accessibility 2 so three columns still read.
        .onAppear { follow(typeSize) }
        .onChange(of: typeSize) { _, s in follow(s) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private func follow(_ s: DynamicTypeSize) {
        let f = Theme.typeFactor(s)
        Theme.type = f
        if look.system != Double(f) { look.system = Double(f) }
    }

    @StateObject private var width = Box(CGFloat(0))
    private var narrow: Bool { width.value > 0 && width.value < 1000 }

    private func fit() {
        let target: NavigationSplitViewVisibility = !narrow ? .all : model.section == .dashboard ? .detailOnly : .doubleColumn
        // set on the next turn of the run loop: a split view that is just being built keeps its first value
        DispatchQueue.main.async { if columns.value != target { columns.value = target } }
    }
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
}

struct Sidebar: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var study: MobileStudy
    @EnvironmentObject var drafts: MobileDrafts
    @EnvironmentObject var assistant: MobileAssistant
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme
    /// Width the window controls take from the sidebar's leading edge (WindowControlsProbe).
    @StateObject private var controls = Box(CGFloat(0))

    var body: some View {
        // A plain scroll view of buttons, not a List: the sidebar is paper from edge to edge (Study Desk) and every
        // row is a button that sets the model, as taps on list selection were lost on an iPad Air (7.12.2026).
        // Settings and the index status stand in a plain footer under the scroll view: as a safeAreaInset of the
        // sidebar the Settings button did not take a tap (simulator, 7.12.2026).
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Image("BrandMark").resizable().frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Passage").font(Theme.serif(22)).foregroundStyle(look.text(scheme))
                }
                .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 8)
                // in a window (Stage Manager, windowed apps) the close and resize buttons stand in the top leading
                // corner; the sidebar has no navigation bar to make room for them, so the header steps aside
                .padding(.leading, max(0, controls.value + 6 - 22))
                .accessibilityAddTraits(.isHeader)

                row(.dashboard, count: 0)
                row(.search, count: 0)
                group("Library")
                row(.all, count: library.docs.count)
                row(.papers, count: library.docs.filter { !$0.isNote }.count)
                row(.notes, count: library.docs.filter(\.isNote).count)
                row(.highlights, count: library.docs.reduce(0) { $0 + $1.annotations })
                group("Plan")
                row(.reading, count: study.overdueCount, alert: study.overdueCount > 0)
                row(.matrix, count: 0)
                group("Work")
                row(.drafts, count: drafts.items.count)
                row(.ask, count: assistant.history.count)
                row(.copied, count: library.copied.count)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        // no scroll gesture when every row fits, so a short tap goes straight to the row
        .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 6) {
                row(.settings, count: 0)
                IndexStatus(progress: library.progress)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
        .background(WindowControlsProbe { w in if controls.value != w { controls.value = w } })
        .background {
            ZStack {
                look.sidebar(scheme)
                if look.style?.pattern == true { ShelfPattern(color: (look.style!.dark ? Color.white : Color.black).opacity(0.06)) }
            }
            .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func group(_ title: String) -> some View {
        Text(title).font(look.ui(12, .semibold)).foregroundStyle(look.muted(scheme))
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ s: AppSection, count: Int, alert: Bool = false) -> some View {
        let on = model.section == s
        return Button { model.open(s) } label: {
            HStack(spacing: 10) {
                // the symbol takes the row's own scale, not the system body size, so it never grows over the label
                Image(systemName: s.symbol).font(look.ui(16)).frame(width: 24 * min(look.scale, 1.6))
                    .foregroundStyle(on ? look.accentText(scheme) : look.muted(scheme))
                Text(s.label).font(look.ui(16, on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(on ? look.accentText(scheme) : look.text(scheme))
                Spacer()
                if count > 0 {
                    Text("\(count)").font(look.ui(13, .semibold)).monospacedDigit()
                        .foregroundStyle(alert ? look.danger(scheme) : look.muted(scheme))
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? look.selection(scheme) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct IndexStatus: View {
    @EnvironmentObject var library: MobileLibrary
    @ObservedObject var progress: IndexProgress
    @EnvironmentObject var look: MobileAppearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let p = library.indexing {
                Text(p.total > 0 ? "Reading \(p.done) of \(p.total)" : "Reading your papers").font(look.ui(13, .semibold))
                if p.total > 0 { ProgressView(value: Double(p.done), total: Double(p.total)) }
            } else {
                Text("\(library.counts.docs) documents · \(library.counts.chunks) passages").font(look.ui(13, .semibold))
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(library.problem ?? library.status).font(look.ui(13)).lineLimit(3)
                    .foregroundStyle(library.problem == nil ? look.muted(scheme) : look.danger(scheme))
            }
        }
        .foregroundStyle(look.text(scheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        // opaque, so neither the list (with the keyboard up) nor a premium style's shelf drawing shows through the text
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.card2(scheme)))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.sidebar(scheme)))
        .accessibilityElement(children: .combine)
    }
}

struct Toast: View {
    @EnvironmentObject var model: SearchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let t = model.toast {
            Text(t)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Theme.ink))
                .foregroundStyle(.white)
                .padding(.bottom, 24)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

#if canImport(UIKit)
/// Reports how far the window controls (close, minimise, resize of a windowed app, iPadOS 26 and later) reach in from
/// the leading edge of the view it backs: the safe area adapted to the corner, less the plain safe area. Zero on a full
/// screen app and on iPadOS 17 to 18.
struct WindowControlsProbe: UIViewRepresentable {
    let changed: (CGFloat) -> Void

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.changed = changed
        return v
    }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: UIView {
        var changed: ((CGFloat) -> Void)?
        private var last: CGFloat = -1

        override func layoutSubviews() { super.layoutSubviews(); report() }
        override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); report() }

        private func report() {
            var lead: CGFloat = 0
            if #available(iOS 26.0, *) {
                lead = directionalEdgeInsets(for: .safeArea(cornerAdaptation: .horizontal)).leading
                    - directionalEdgeInsets(for: .safeArea()).leading
            }
            lead = max(0, lead.rounded())
            guard lead != last else { return }
            last = lead
            // reported on the next turn of the run loop: SwiftUI state must not change during its own layout
            let f = changed
            DispatchQueue.main.async { f?(lead) }
        }
    }
}
#else
/// The macOS typecheck (scripts/check-ipad.sh without Xcode) has no window controls to avoid.
struct WindowControlsProbe: View {
    let changed: (CGFloat) -> Void
    var body: some View { Color.clear }
}
#endif
