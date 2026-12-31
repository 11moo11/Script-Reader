import Foundation
import SceneReaderCore
#if canImport(FoundationModels) && compiler(>=6.2)
import FoundationModels
#endif

/// Reads a whole scene and decides what everyone feels, with the language
/// model that comes with macOS. The script never leaves this Mac.
enum SceneDirector {
    static var isAvailable: Bool {
        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(macOS 26, *) { return model.isAvailable }
        #endif
        return false
    }

    /// The feelings by line, asking only about the parts with a line in
    /// `wanted`. Lines the model has no answer for are left out.
    static func read(_ scene: ScriptScene, wanted: Set<Int>) async -> [Int: String] {
        #if canImport(FoundationModels) && compiler(>=6.2)
        guard #available(macOS 26, *), model.isAvailable else { return [:] }
        let summary = await answer(SceneReading.summaryQuestion(for: scene), as: SceneReading.summarizer, limit: 200) ?? ""
        var result: [Int: String] = [:]
        for question in SceneReading.questions(for: scene, summary: summary) where !wanted.isDisjoint(with: question.ids) {
            guard !Task.isCancelled else { break }
            guard let text = await answer(question.text, as: SceneReading.director, limit: 260) else { continue }
            result.merge(SceneReading.feelings(in: text, for: question)) { $1 }
        }
        return result.filter { wanted.contains($0.key) }
        #else
        return [:]
        #endif
    }

    #if canImport(FoundationModels) && compiler(>=6.2)
    /// Plays deal with war, death and hatred. This setting is for working
    /// with a text that someone else wrote.
    @available(macOS 26, *)
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    @available(macOS 26, *)
    private static func answer(_ question: String, as role: String, limit: Int) async -> String? {
        let session = LanguageModelSession(model: model, instructions: role)
        // The likeliest answer, so that a scene is read the same way each time.
        let options = GenerationOptions(temperature: 0, maximumResponseTokens: limit)
        return try? await session.respond(to: question, options: options).content
    }
    #endif
}
