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
                        .background(look.style == nil ? Color.clear : look.content(scheme))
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
        List {
            row(.dashboard, count: 0)
            row(.search, count: 0)
            SwiftUI.Section("Library") {
                row(.all, count: library.docs.count)
                row(.papers, count: library.docs.filter { !$0.isNote }.count)
                row(.notes, count: library.docs.filter(\.isNote).count)
            }
            SwiftUI.Section("Plan") {
                row(.reading, count: study.overdueCount)
                row(.matrix, count: 0)
            }
            SwiftUI.Section("Your Work") {
                row(.highlights, count: library.docs.reduce(0) { $0 + $1.annotations })
                row(.copied, count: library.copied.count)
            }
            SwiftUI.Section("Write") {
                row(.drafts, count: drafts.items.count)
                row(.ask, count: assistant.history.count)
            }
            row(.settings, count: 0)
        }
        .scrollContentBackground(.hidden)
        .background {
            ZStack {
                look.sidebar(scheme)
                if look.style?.pattern == true { ShelfPattern(color: (look.style!.dark ? Color.white : Color.black).opacity(0.06)) }
            }
            .ignoresSafeArea()
        }
        .navigationTitle("Passage")
        .safeAreaInset(edge: .bottom) { IndexStatus(progress: library.progress).padding(12) }
    }

    private func row(_ s: AppSection, count: Int) -> some View {
        let on = model.section == s
        return Button { model.open(s) } label: {
            HStack(spacing: 10) {
                Image(systemName: s.symbol).frame(width: 24).foregroundStyle(on ? look.onAccent : look.accent)
                Text(s.label).font(look.ui(16, on ? .semibold : .regular))
                Spacer()
                if count > 0 { Text("\(count)").font(look.ui(14)).monospacedDigit().foregroundStyle(on ? look.onAccent : .secondary) }
            }
            .foregroundStyle(on ? look.onAccent : .primary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(RoundedRectangle(cornerRadius: 10).fill(on ? look.accent : .clear).padding(.horizontal, 8))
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
                    .foregroundStyle(library.problem == nil ? Theme.secondaryText(scheme) : .orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.07)))
        .background(RoundedRectangle(cornerRadius: 12).fill(look.sidebar(scheme)))   // opaque, so the list does not show through when the keyboard is up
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
