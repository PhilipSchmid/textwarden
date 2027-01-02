import Foundation
import NaturalLanguage

/// Tracks the active editor only. Its first snapshot establishes a baseline without authorizing a request.
@MainActor
final class WritingBackgroundReview {
    private var owner: AnyHashable?
    private var baseline = ""
    private var lastSeen = ""
    private var task: Task<Void, Never>?

    func reset() {
        task?.cancel()
        task = nil
        owner = nil
        baseline = ""
        lastSeen = ""
    }

    func observe(
        owner: AnyHashable,
        text: String,
        eligible: @escaping @MainActor () -> Bool,
        authorize: @escaping @MainActor () -> Bool = { true },
        complete: @escaping @MainActor () -> Void = {},
        publish: @escaping @MainActor ([StyleSuggestionModel]) -> Void
    ) {
        let settings = WritingSettings.shared
        guard settings.connection.provider != .apple, settings.automatic, UserPreferences.shared.enableStyleChecking,
              text.utf16.count <= GrammarTextLimit.maximum else { reset(); return }
        guard self.owner == owner else {
            reset()
            self.owner = owner
            baseline = text
            lastSeen = text
            return
        }
        guard text != lastSeen else { return }
        task?.cancel()
        lastSeen = text
        let engine = WritingEngine()
        task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(15))
                guard let self, engine.current, eligible(), settings.automatic,
                      let change = Self.changedParagraph(from: baseline, to: text) else { return }
                guard authorize() else { return }
                let style = WritingStyle.allCases.first { $0.displayName == engine.savedStyle } ?? .default
                baseline = text
                let edits = try await engine.analyzeStyle(change.text,
                                                          style: style,
                                                          temperaturePreset: .init(rawValue: engine.variation) ?? .balanced,
                                                          customVocabulary: CustomVocabulary.shared.allWords(),
                                                          automatic: true,
                                                          eligible: eligible)
                complete()
                guard !Task.isCancelled, engine.current, eligible() else { return }
                publish(edits.map { $0.shifted(by: change.offset) })
            } catch let failure as WritingFailure {
                if !Task.isCancelled, engine.current { settings.status = failure.localizedDescription }
            } catch {}
        }
    }

    static func changedParagraph(from old: String, to new: String) -> (text: String, offset: Int)? {
        var before = old[...]
        var after = new[...]
        while let first = before.first, first == after.first {
            before.removeFirst()
            after.removeFirst()
        }
        while let last = before.last, last == after.last {
            before.removeLast()
            after.removeLast()
        }
        // A multi-paragraph paste can involve several fields of context. Review just the last edited paragraph.
        guard !after.isEmpty else { return nil }
        let last = new.index(before: after.endIndex)
        let paragraph = new.paragraphRange(for: last ..< after.endIndex)
        let source = String(new[paragraph])
        guard source.utf8.count <= GenerationContext.maximumSelectionBytes else { return nil }
        let changed = String(new[max(after.startIndex, paragraph.lowerBound) ..< after.endIndex])
        let tokenizer = NLTokenizer(unit: .word)
        // Two distant keystrokes can surround a whole unchanged paragraph. Count only added or replaced words.
        let removed = String(before)
        tokenizer.string = removed
        var existing: [String: Int] = [:]
        tokenizer.enumerateTokens(in: removed.startIndex ..< removed.endIndex) { range, _ in
            existing[String(removed[range]).lowercased(), default: 0] += 1
            return true
        }
        tokenizer.string = changed
        var count = 0
        tokenizer.enumerateTokens(in: changed.startIndex ..< changed.endIndex) { range, _ in
            let word = String(changed[range]).lowercased()
            if let remaining = existing[word], remaining > 0 {
                existing[word] = remaining - 1
            } else {
                count += 1
            }
            return count < 20
        }
        guard count >= 20 else { return nil }
        return (source, new.distance(from: new.startIndex, to: paragraph.lowerBound))
    }
}
