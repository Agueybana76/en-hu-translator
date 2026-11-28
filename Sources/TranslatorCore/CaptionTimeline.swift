import Foundation
import NaturalLanguage

public enum CaptionLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case english, hungarian
    public var id: String { rawValue }
    public var title: String { self == .english ? "English" : "Magyar" }
    public var subtitle: String { self == .english ? "For you" : "A családnak · For your family" }

    public static func detect(_ text: String) -> CaptionLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .hungarian]
        recognizer.processString(text)
        return recognizer.dominantLanguage == .hungarian ? .hungarian : .english
    }
}

public struct Caption: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: TranscriptSource
    public let language: CaptionLanguage
    public let text: String
    public let session: Int
    public let startMilliseconds: Int
    public let endMilliseconds: Int
    public let origin: TranscriptOrigin?
}

/// Caller and interpreter streams are assembled independently. Network arrival order is
/// not conversation order, and neither stream has a server-side "turn completed" event.
public struct CaptionTimeline: Sendable {
    private struct Entry: Sendable {
        let fragment: TranscriptFragment
        let session: Int
        let sequence: Int
    }
    private var entries: [Entry] = []
    private var seenIDs: Set<String> = []
    private var session = 0
    private var sequence = 0
    private var languageCache: [String: (text: String, language: CaptionLanguage)] = [:]
    public let capacity: Int
    public private(set) var revision = 0
    public private(set) var captions: [Caption] = []
    public private(set) var trimmed = false

    public init(capacity: Int = 1_500) { self.capacity = max(capacity, 1) }

    public mutating func beginSession() { session += 1 }

    public mutating func append(_ fragment: TranscriptFragment) {
        let key = entryKey(fragment, session: session)
        guard !fragment.text.isEmpty, !seenIDs.contains(key) else { return }
        seenIDs.insert(key)
        sequence += 1
        entries.append(Entry(fragment: fragment, session: session, sequence: sequence))
        if entries.count > capacity {
            let removed = entries.removeFirst()
            seenIDs.remove(entryKey(removed.fragment, session: removed.session))
            trimmed = true
        }
        rebuild()
        revision += 1
    }

    public mutating func clear() {
        entries.removeAll()
        captions.removeAll()
        seenIDs.removeAll()
        languageCache.removeAll()
        trimmed = false
        revision += 1
        session += 1
    }

    public var plainText: String {
        captions.map { "[\($0.language.title) · \($0.source == .translation ? "Translation" : "Heard")] \($0.text)" }
            .joined(separator: "\n\n")
    }

    private mutating func rebuild() {
        var result: [Caption] = []
        for source in [TranscriptSource.original, .translation] {
            let streams = Dictionary(grouping: entries.filter { $0.fragment.source == source }) {
                $0.fragment.origin?.streamID.uuidString ?? "local"
            }
            for stream in streams.values {
            let sorted = stream.sorted {
                if $0.session != $1.session { return $0.session < $1.session }
                if $0.fragment.startMilliseconds != $1.fragment.startMilliseconds {
                    return $0.fragment.startMilliseconds < $1.fragment.startMilliseconds
                }
                return $0.sequence < $1.sequence
            }
            var group: [Entry] = []
            var text = ""
            for entry in sorted {
                if let previous = group.last {
                    let gap = entry.fragment.startMilliseconds - previous.fragment.endMilliseconds
                    let finishedSentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        .last.map { ".!?。！？".contains($0) } ?? false
                    // Punctuation/gaps are display boundaries only, never discarded text.
                    if previous.session != entry.session || gap > 1_500 ||
                        (finishedSentence && entry.fragment.text.first?.isWhitespace == true) ||
                        (text.count > 450 && entry.fragment.text.first?.isWhitespace == true) {
                        result.append(makeCaption(group, text: text))
                        group = []
                        text = ""
                    }
                }
                group.append(entry)
                text += entry.fragment.text
            }
            if !group.isEmpty { result.append(makeCaption(group, text: text)) }
            }
        }
        captions = result.sorted {
            if $0.session != $1.session { return $0.session < $1.session }
            if $0.startMilliseconds != $1.startMilliseconds { return $0.startMilliseconds < $1.startMilliseconds }
            if $0.source != $1.source { return $0.source.rawValue < $1.source.rawValue }
            return $0.id < $1.id
        }
        let currentIDs = Set(captions.map(\.id))
        languageCache = languageCache.filter { currentIDs.contains($0.key) }
    }

    private mutating func makeCaption(_ group: [Entry], text: String) -> Caption {
        let first = group[0]
        let id = entryKey(first.fragment, session: first.session)
        let language: CaptionLanguage
        if let cached = languageCache[id], cached.text == text {
            language = cached.language
        } else {
            language = CaptionLanguage.detect(text)
            languageCache[id] = (text, language)
        }
        return Caption(
            id: id, source: first.fragment.source,
            language: language, text: text,
            session: first.session, startMilliseconds: first.fragment.startMilliseconds,
            endMilliseconds: group.map(\.fragment.endMilliseconds).max() ?? first.fragment.endMilliseconds,
            origin: first.fragment.origin
        )
    }

    private func entryKey(_ fragment: TranscriptFragment, session: Int) -> String {
        "\(session):\(fragment.origin?.streamID.uuidString ?? "local"):\(fragment.source.rawValue):\(fragment.id)"
    }
}
