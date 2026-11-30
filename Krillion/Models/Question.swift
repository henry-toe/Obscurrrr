import Foundation

/// One prompt in a dive, e.g. "Name a farm animal".
struct Question: Identifiable, Codable, Hashable {
    let id: Int
    let category: String
    let prompt: String
    /// Every answer we accept as correct. Rarity is decided later.
    /// Starts as the built-in list; Wikidata answers are merged in at dive start.
    var validAnswers: [String]
    /// Optional SPARQL pattern selecting `?item` for every valid answer on
    /// Wikidata, e.g. `?item wdt:P31 wd:Q39367.` for dog breeds.
    var wikidataPattern: String? = nil

    /// Filled in from Wikidata: other names → the answer they mean
    /// (normalized "chrome" → "Google Chrome").
    var aliases: [String: String] = [:]
    /// Filled in from Wikidata: normalized answer → popularity rank within this
    /// question (1 = best known). Empty when Wikidata wasn't used.
    var popularityRank: [String: Int] = [:]
    /// How many of `validAnswers` are the built-in list (set once Wikidata
    /// answers are appended after them). Not private: that would make the
    /// memberwise init that QuestionBank uses private too.
    var builtInCount: Int? = nil

    /// The hand-written answers, without anything added from Wikidata.
    var builtInAnswers: [String] {
        Array(validAnswers.prefix(builtInCount ?? validAnswers.count))
    }

    /// Returns the canonical answer if the user's input is valid, otherwise nil.
    func match(_ input: String) -> String? {
        let key = Question.normalize(input)
        guard !key.isEmpty else { return nil }
        return validAnswers.first { Question.normalize($0) == key } ?? aliases[key]
    }

    /// Popularity rank of an answer (1 = most popular), if Wikidata knows it.
    func rank(of answer: String) -> Int? {
        popularityRank[Question.normalize(answer)]
    }

    /// A copy of this question with Wikidata's answers added. Built-in answers
    /// keep their spelling; their rank comes from the matching Wikidata item.
    func merging(_ wiki: [WikidataAnswer]) -> Question {
        guard !wiki.isEmpty else { return self }
        var copy = self

        // Rank by sitelinks; ties share a rank. `wiki` is sorted most-popular first.
        var ranks: [String: Int] = [:]
        var aliasMap: [String: String] = [:]
        for (i, item) in wiki.enumerated() {
            let rank = (i > 0 && wiki[i - 1].sitelinks == item.sitelinks)
                ? ranks[Question.normalize(wiki[i - 1].name)] ?? i + 1
                : i + 1
            let key = Question.normalize(item.name)
            ranks[key] = rank
            for alias in item.aliases {
                let aliasKey = Question.normalize(alias)
                guard !aliasKey.isEmpty, aliasMap[aliasKey] == nil, ranks[aliasKey] == nil else { continue }
                aliasMap[aliasKey] = item.name
                ranks[aliasKey] = rank
            }
        }

        // Built-in answers often use a short name: "Firefox" for "Mozilla Firefox",
        // "Drums" for "drum". Give them the rank of the best-known item they name,
        // but only a well-known one, so "Ravioli" never borrows the rank of some
        // obscure regional dish with "ravioli" in its name.
        for answer in builtInAnswers {
            let key = Question.normalize(answer)
            guard ranks[key] == nil,
                  let item = wiki.first(where: { Question.isShortName(key, of: $0.name) }),
                  let rank = ranks[Question.normalize(item.name)], rank <= 50
            else { continue }
            ranks[key] = rank
        }

        let builtIn = Set(builtInAnswers.map(Question.normalize))
        // A built-in answer typed via an alias ("Chrome") should score as itself.
        aliasMap = aliasMap.filter { !builtIn.contains($0.key) }

        copy.builtInCount = builtInCount ?? validAnswers.count
        copy.validAnswers = builtInAnswers
            + wiki.map(\.name).filter { !builtIn.contains(Question.normalize($0)) }
        copy.aliases = aliasMap
        copy.popularityRank = ranks
        return copy
    }

    /// True if `short` (normalized) is the plural or singular of `name`, or one
    /// of its words: "drums" → "drum", "firefox" → "Mozilla Firefox".
    private static func isShortName(_ short: String, of name: String) -> Bool {
        let full = normalize(name)
        if full + "s" == short || short + "s" == full { return true }
        return name
            .split(whereSeparator: { $0 == " " || $0 == "-" })
            .contains { normalize(String($0)) == short }
    }

    /// Lower-cases, drops a leading "the", and strips spaces/punctuation so
    /// "The Netherlands", "netherlands" and "Nether-lands" all match.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("the ") { t.removeFirst(4) }
        return t.filter { $0.isLetter || $0.isNumber || "+#".contains($0) }
    }
}

/// What happened on a single question. Stored inside a DiveResult.
struct AnswerRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    let prompt: String
    let typedAnswer: String
    let matchedAnswer: String?
    let tier: RarityTier?
    let secondsUsed: Double

    var isCorrect: Bool { tier != nil }
    var points: Int { tier?.points ?? 0 }
}
