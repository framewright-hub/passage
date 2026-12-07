import SwiftUI

/// Settings > Appearance: the window style (macOS by default), reading comfort and density, with a live preview.
struct AppearanceSettings: View {
    @ObservedObject var look = Appearance.shared

    var body: some View {
        SwiftUI.Section("Light or dark") {
            HStack(alignment: .top, spacing: 10) {
                mode("system", "System", "Follows your Mac. Default.", "circle.lefthalf.filled")
                mode("light", "Light", "Always light.", "sun.max")
                mode("dark", "Dark", "Always dark.", "moon")
            }
            .disabled(look.fixesMode).opacity(look.fixesMode ? 0.5 : 1)
            if look.fixesMode {
                Text("The \(look.palette.name) style sets light or dark itself.").font(.caption).foregroundStyle(.secondary)
            }
        }
        SwiftUI.Section("Style") {
            styleRow(.native, [Palette.native])
            styleRow(.premium, Palette.premium)
            Text("Styles change the window around your work. Passages, notes, drafts and PDFs keep a plain reading surface for long reading.")
                .font(.caption).foregroundStyle(.secondary)
        }
        SwiftUI.Section("Reading") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Text size")
                    Spacer()
                    Text("\(Int(look.textSize)) pt").foregroundStyle(.secondary).monospacedDigit()
                }
                HStack {
                    Text("Small").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $look.textSize, in: 12...22, step: 1)
                    Text("Large").font(.caption).foregroundStyle(.secondary)
                }
                Text("A clear passage is easier to compare and cite.").font(look.reading(15)).padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Reading surface"); Spacer(); Text("Passages, notes, drafts and the PDF").font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 10) {
                    ForEach(ReadingSurface.choices) { s in surfaceCard(s) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Line spacing")
                HStack(alignment: .top, spacing: 10) {
                    spacing("compact", "Compact", "More lines on screen.", 2)
                    spacing("comfortable", "Comfortable", "Default.", 4)
                    spacing("airy", "Airy", "Easier on tired eyes.", 6)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Font for reading")
                HStack(alignment: .top, spacing: 10) {
                    font("system", "System", .system(size: 22))
                    font("newyork", "New York", .system(size: 22, design: .serif), note: "Default")
                    font("georgia", "Georgia", .custom("Georgia", size: 22))
                }
            }
        }
        SwiftUI.Section("Lists") {
            HStack(alignment: .top, spacing: 10) {
                OptionCard(icon: "list.bullet", title: "Regular", subtitle: "More room around each result.",
                           selected: !look.compact, minHeight: 84) { look.compact = false }
                OptionCard(icon: "list.dash", title: "Compact", subtitle: "More results on screen at once.",
                           selected: look.compact, minHeight: 84) { look.compact = true }
            }
        }
        SwiftUI.Section("Live preview") {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Initial confidence under fair conditions").font(look.ui(13, .semibold))
                    Text("High-confidence initial identifications were correct in 91 percent of cases.").font(look.ui(14)).lineLimit(3)
                        .lineSpacing(look.leading * 0.6)
                    Text("(Ortega et al., 2023, p. 1)").font(look.ui(11.5)).foregroundStyle(.secondary)
                }
                .padding(.vertical, look.rowPadding).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(look.styled ? look.palette.content : Color(nsColor: .controlBackgroundColor))
                Text("\u{201C}Initial confidence was informative when the lineup was administered double-blind and before any feedback.\u{201D}")
                    .font(look.reading(16)).lineSpacing(look.leading).foregroundStyle(look.readingText)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(look.readingBG)
                    .overlay(alignment: .leading) { Rectangle().fill(look.accent).frame(width: 3) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
        }
    }

    func mode(_ tag: String, _ title: String, _ subtitle: String, _ icon: String) -> some View {
        OptionCard(icon: icon, title: title, subtitle: subtitle, selected: !look.fixesMode && look.mode == tag, minHeight: 84) { look.mode = tag }
    }

    func spacing(_ tag: String, _ title: String, _ subtitle: String, _ gap: CGFloat) -> some View {
        OptionCard(icon: "text.alignleft", title: title, subtitle: subtitle, selected: look.lineSpacing == tag, minHeight: 112,
                   action: { look.lineSpacing = tag }) {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.45)).frame(width: i == 2 ? 40 : 64, height: 3)
                }
            }
            .padding(.top, 4)
        }
    }

    func font(_ tag: String, _ title: String, _ f: Font, note: String = "") -> some View {
        OptionCard(icon: "book", title: title, subtitle: note, selected: look.readingFont == tag, minHeight: 104,
                   action: { look.readingFont = tag }) {
            Text("Aa").font(f).padding(.top, 2)
        }
    }

    func styleRow(_ g: Palette.Group, _ items: [Palette]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(g.rawValue).foregroundStyle(.secondary).frame(width: 74, alignment: .leading).padding(.top, 22)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 120), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(items) { p in styleCard(p) }
            }
        }
    }

    func styleCard(_ p: Palette) -> some View {
        let selected = look.styleID == p.id
        return Button { look.styleID = p.id } label: {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        (p.group == .native ? Color(nsColor: .windowBackgroundColor) : p.sidebar).frame(width: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(0..<3) { i in
                                RoundedRectangle(cornerRadius: 1.5).fill((p.adaptive ? Color(nsColor: Desk.ink) : p.dark ? Color.white : Color.black).opacity(i == 0 ? 0.45 : 0.18))
                                    .frame(width: i == 0 ? 44 : 58, height: 3)
                            }
                        }
                        .padding(7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(p.group == .native ? Color(nsColor: .textBackgroundColor) : p.content)
                    }
                    Circle().fill(p.group == .native ? Color.accentColor : (p.fill ?? p.accent)).frame(width: 8, height: 8)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(6)
                }
                .frame(height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                HStack(spacing: 4) {
                    Text(p.name).font(.caption).lineLimit(1)
                    if p.group == .native { Text("Default").font(.caption).foregroundStyle(.secondary) }
                    if p.adaptive { Image(systemName: "circle.lefthalf.filled").font(.caption2).foregroundStyle(.secondary).help("Light and dark") }
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? look.accent : Color.secondary.opacity(0.2), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(p.name)
    }

    func surfaceCard(_ s: ReadingSurface) -> some View {
        let selected = look.surface == s
        return Button { look.surface = s } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(s.colors?.bg ?? Color(nsColor: .textBackgroundColor))
                    if s == .automatic { Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary) }
                    else { Text("Aa").font(.system(size: 13, design: .serif)).foregroundStyle(s.colors!.text) }
                }
                .frame(width: 74, height: 30)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
                Text(s.name).font(.caption)
            }
            .padding(5)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? look.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
