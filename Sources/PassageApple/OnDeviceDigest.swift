import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Reads a passage with Apple's on-device model, whatever AI provider is chosen for questions.
/// Nothing leaves the Mac: this never calls a cloud provider.
enum OnDeviceDigest {
    static func isAvailable() -> (ok: Bool, message: String) { AIClient.appleStatus() }

    static func digest(passage: String, citation: String) async throws -> PassageDigest {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let st = AIClient.appleStatus()
            guard st.ok else { throw AIError.notConfigured(st.message) }
            let text = String(passage.prefix(6000))
            let session = LanguageModelSession(instructions: "You read one passage from an academic source for a student. Use only the passage. Do not add facts. If the passage does not state something, say so.")
            do {
                let r = try await session.respond(to: "Source: \(citation)\n\nPassage:\n\(text)", generating: DigestAnswer.self).content
                return PassageDigest(summary: r.summary, thesis: r.thesis, method: r.method, results: r.results,
                                     tags: PassageDigest.cleanTags(r.tags))
            } catch {
                throw AIError.failed("Apple Intelligence could not read the passage: \(error.localizedDescription)")
            }
        }
        #endif
        throw AIError.notConfigured(AIClient.appleStatus().message)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable(description: "A short reading of one passage, taken only from the passage")
struct DigestAnswer {
    @Guide(description: "One sentence, at most 30 words, saying what the passage says")
    var summary: String
    @Guide(description: "The claim or thesis the passage makes, at most 25 words; Not stated in this passage if absent")
    var thesis: String
    @Guide(description: "The method, design or data the passage describes, at most 25 words; Not stated in this passage if absent")
    var method: String
    @Guide(description: "The results or findings the passage reports, at most 25 words; Not stated in this passage if absent")
    var results: String
    @Guide(description: "Two to four short topic tags, one to three words each, lowercase")
    var tags: [String]
}
#endif
