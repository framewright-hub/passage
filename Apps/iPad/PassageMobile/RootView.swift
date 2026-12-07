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
                Image(systemName: s.symbol).frame(width: 24).foregroundStyle(on ? look.accentText(scheme) : look.muted(scheme))
                Text(s.label).font(look.ui(16, on ? .semibold : .regular))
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
                Text(p.total > 0 ? "Reading \(p.done) of \(p.total)" : "Reading your papers").font(.footnote.weight(.semibold))
                if p.total > 0 { ProgressView(value: Double(p.done), total: Double(p.total)) }
            } else {
                Text("\(library.counts.docs) documents · \(library.counts.chunks) passages").font(.footnote.weight(.semibold))
                Text(library.problem ?? library.status).font(.footnote)
                    .foregroundStyle(library.problem == nil ? look.muted(scheme) : look.danger(scheme))
            }
        }
        .foregroundStyle(look.text(scheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.card2(scheme)))   // opaque, so the list does not show through when the keyboard is up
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
