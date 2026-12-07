import SwiftUI

/// Three columns on a full screen iPad, one column in Slide Over and narrow Split View (DESIGN.md, Layout).
struct RootView: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @StateObject private var columns = Box(NavigationSplitViewVisibility.all)

    var body: some View {
        NavigationSplitView(columnVisibility: $columns.value) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 252, max: 280)
        } content: {
            ResultsColumn()
                .navigationSplitViewColumnWidth(min: 320, ideal: 372, max: 440)
        } detail: {
            DetailColumn()
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .bottom) { Toast() }
    }
}

struct Sidebar: View {
    @EnvironmentObject var library: MobileLibrary
    @EnvironmentObject var model: SearchModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        List(selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
            Label(AppSection.search.label, systemImage: AppSection.search.symbol).tag(AppSection.search)
            SwiftUI.Section("Library") {
                row(.all, count: library.docs.count)
                row(.papers, count: library.docs.filter { !$0.isNote }.count)
                row(.notes, count: library.docs.filter(\.isNote).count)
            }
            SwiftUI.Section("Your Work") {
                row(.highlights, count: library.docs.reduce(0) { $0 + $1.annotations })
                row(.copied, count: library.copied.count)
            }
            Label(AppSection.settings.label, systemImage: AppSection.settings.symbol).tag(AppSection.settings)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar(scheme))
        .navigationTitle("Passage")
        .safeAreaInset(edge: .bottom) { IndexStatus().padding(12) }
    }

    private func row(_ s: AppSection, count: Int) -> some View {
        Label { HStack { Text(s.label); Spacer(); if count > 0 { Text("\(count)").monospacedDigit().foregroundStyle(.secondary) } } }
            icon: { Image(systemName: s.symbol) }
            .tag(s)
    }
}

struct IndexStatus: View {
    @EnvironmentObject var library: MobileLibrary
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
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        .background(Theme.sidebar(scheme))   // opaque, so the list does not show through when the keyboard is up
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
