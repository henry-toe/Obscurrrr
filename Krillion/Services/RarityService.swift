import Foundation

/// Web API implementation: asks the free Datamuse API (https://www.datamuse.com/api/)
/// how common a word is in English. Common words = low tier, obscure words = high tier.
///
/// Example request:
///   https://api.datamuse.com/words?sp=llama&md=f&max=1
/// Example response:
///   [{"word":"llama","score":...,"tags":["f:1.92"]}]   ← f = uses per million words
struct RarityService {
    private struct DatamuseWord: Decodable {
        let word: String
        let tags: [String]?
    }

    enum RarityError: Error { case badURL, badResponse }

    /// Remembers lookups for the whole app session, so an answer that was already
    /// looked up (e.g. while finding the rarest answers) scores instantly.
    private static let cache = FrequencyCache()

    /// Frequency per million words, or nil if Datamuse doesn't know the word.
    func frequency(of answer: String) async throws -> Double? {
        let key = answer.lowercased()
        if let cached = await Self.cache.value(for: key) { return cached }

        var components = URLComponents(string: "https://api.datamuse.com/words")
        components?.queryItems = [
            URLQueryItem(name: "sp", value: key),
            URLQueryItem(name: "md", value: "f"),
            URLQueryItem(name: "max", value: "1"),
        ]
        guard let url = components?.url else { throw RarityError.badURL }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw RarityError.badResponse
        }

        let words = try JSONDecoder().decode([DatamuseWord].self, from: data)
        var result: Double?
        if let first = words.first, first.word.lowercased() == key {
            result = first.tags?
                .first { $0.hasPrefix("f:") }
                .flatMap { Double($0.dropFirst(2)) }
        }
        await Self.cache.store(result, for: key)
        return result
    }

    /// Scores an answer to a specific question. Rarity is always relative to the
    /// question's other answers, so Penne is compared with other pastas, not with
    /// every word in English. Answers Wikidata knows use its popularity rank;
    /// everything else is ranked by Datamuse word frequency.
    func tier(for answer: String, in question: Question) async -> RarityTier {
        if let rank = question.rank(of: answer) {
            return RarityTier.from(popularityRank: rank)
        }
        // Only the hand-written list: a Wikidata question can have hundreds of
        // answers, far too many to look up one by one.
        var pool = question.builtInAnswers
        if !pool.contains(answer) { pool.append(answer) }
        let scores = await frequencies(of: pool)
        guard let mine = scores[answer] else {
            return .squid // network problem: give a fair middle score
        }
        return Self.relativeTier(of: mine, among: Array(scores.values))
    }

    /// Rarest answers for a question, rarest first. Uses Wikidata ranks when the
    /// question has them (no extra network calls), otherwise Datamuse lookups.
    func rarest(for question: Question, limit: Int) async -> [RareAnswer] {
        guard !question.popularityRank.isEmpty else {
            return await rarest(of: question.validAnswers, limit: limit)
        }
        // Skip the deep tail (hundreds of obscure dog breeds nobody has heard
        // of). Show the best-known Truly Obscurrr and Whale answers instead, so the
        // "rarer treasure ye missed" list is impressive but still recognizable.
        let ranked = question.validAnswers
            .compactMap { answer in question.rank(of: answer).map { (answer, $0) } }
            .sorted { $0.1 < $1.1 }
        let obscurrr = ranked.filter { RarityTier.from(popularityRank: $0.1) == .trulyObscurrr }
        let whale = ranked.filter { RarityTier.from(popularityRank: $0.1) == .whale }
        let topObscurrr = Array(obscurrr.prefix((limit + 1) / 2))
        // Small categories (e.g. 50 U.S. states) have no Truly Obscurrrs: use more Whales.
        let picks = topObscurrr + Array(whale.prefix(limit - topObscurrr.count))
        return picks.map { RareAnswer(answer: $0.0, tier: RarityTier.from(popularityRank: $0.1)) }
    }

    /// Looks up every answer and returns the rarest ones, rarest first, scored
    /// the same relative way as `tier(for:in:)`.
    /// Answers that fail to load (e.g. offline) are skipped, so this can be empty.
    func rarest(of answers: [String], limit: Int) async -> [RareAnswer] {
        let scores = await frequencies(of: answers)
        let all = Array(scores.values)
        return scores
            .sorted { $0.value.perMillion < $1.value.perMillion }
            .prefix(limit)
            .map { RareAnswer(answer: $0.key, tier: Self.relativeTier(of: $0.value, among: all)) }
    }

    // MARK: Relative scoring

    /// A Datamuse lookup result. `known` is false when Datamuse has never seen
    /// the word (often a multi-word name), which we rank as 0 per million.
    private struct Score {
        let perMillion: Double
        let known: Bool
    }

    /// Frequencies for every answer, fetched in parallel (cached after the first
    /// lookup). Answers that fail to load are left out.
    private func frequencies(of answers: [String]) async -> [String: Score] {
        await withTaskGroup(of: (String, Score)?.self) { group in
            for answer in answers {
                group.addTask {
                    do {
                        let f = try await frequency(of: answer)
                        return (answer, Score(perMillion: f ?? 0, known: f != nil))
                    } catch {
                        return nil // network problem: leave this answer out
                    }
                }
            }
            var results: [String: Score] = [:]
            for await item in group {
                if let (answer, score) = item { results[answer] = score }
            }
            return results
        }
    }

    /// Where an answer falls among all of its question's answers: the most
    /// common fifth are Plankton, and only the rarest tenth are Truly Obscurrr.
    private static func relativeTier(of score: Score, among all: [Score]) -> RarityTier {
        guard all.count > 1 else { return .squid }
        // Fraction of answers that are more common than this one (0 = most common).
        let moreCommon = all.filter { $0.perMillion > score.perMillion }.count
        let tier = RarityTier.from(percentile: Double(moreCommon) / Double(all.count))
        // Datamuse not knowing a word doesn't prove nobody says it; cap at Whale.
        return score.known ? tier : min(tier, .whale)
    }
}

/// Thread-safe store of Datamuse lookups. `nil` inside means "Datamuse doesn't
/// know this word", which is different from "not looked up yet".
private actor FrequencyCache {
    private var values: [String: Double?] = [:]

    func value(for key: String) -> Double?? { values[key] }
    func store(_ value: Double?, for key: String) { values[key] = value }
}
