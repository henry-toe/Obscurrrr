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

    /// Never fails: falls back to a middle tier when offline.
    func tier(for answer: String) async -> RarityTier {
        do {
            if let f = try await frequency(of: answer) {
                return RarityTier.from(frequencyPerMillion: f)
            }
            return .whale // valid answer the dictionary barely knows = very rare
        } catch {
            return .squid // network problem: give a fair middle score
        }
    }

    /// Looks up every answer and returns the rarest ones, rarest first.
    /// Answers that fail to load (e.g. offline) are skipped, so this can be empty.
    func rarest(of answers: [String], limit: Int) async -> [RareAnswer] {
        let scored = await withTaskGroup(of: (String, Double)?.self) { group in
            for answer in answers {
                group.addTask {
                    do {
                        // nil = Datamuse doesn't know the word. Rank it in the
                        // Whale range, the same as scoring does.
                        let f = try await frequency(of: answer) ?? 0.5
                        return (answer, f)
                    } catch {
                        return nil // network problem: leave this answer out
                    }
                }
            }
            var results: [(String, Double)] = []
            for await item in group {
                if let item { results.append(item) }
            }
            return results
        }

        return scored
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { RareAnswer(answer: $0.0, tier: RarityTier.from(frequencyPerMillion: $0.1)) }
    }
}

/// Thread-safe store of Datamuse lookups. `nil` inside means "Datamuse doesn't
/// know this word", which is different from "not looked up yet".
private actor FrequencyCache {
    private var values: [String: Double?] = [:]

    func value(for key: String) -> Double?? { values[key] }
    func store(_ value: Double?, for key: String) { values[key] = value }
}
