import SwiftUI
import UniformTypeIdentifiers

/// Local view state without the @State macro, as in the Mac app: Command Line Tools have no SwiftUI macro
/// plugin, and scripts/check-ipad.sh typechecks this app with them.
final class Box<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}

extension MobileLibrary.Source {
    var label: String {
        switch self {
        case .pdfs: return "Folder of PDFs"
        case .bib: return "BibTeX file"
        case .notes: return "Notes folder"
        }
    }
    var contentTypes: [UTType] { self == .bib ? [UTType(filenameExtension: "bib") ?? .plainText] : [.folder] }
}

/// The system document picker for one source; `picking` holds the source being chosen.
struct SourcePicker: ViewModifier {
    @ObservedObject var picking: Box<MobileLibrary.Source?>
    let library: MobileLibrary

    func body(content: Content) -> some View {
        let shown = Binding(get: { picking.value != nil }, set: { if !$0 { picking.value = nil } })
        let types = picking.value?.contentTypes ?? [.folder]
        return content.fileImporter(isPresented: shown, allowedContentTypes: types) { result in
            if case .success(let url) = result, let source = picking.value { library.choose(source, url: url) }
            picking.value = nil
        }
    }
}
