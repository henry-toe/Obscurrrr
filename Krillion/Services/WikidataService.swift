import Foundation

/// One valid answer pulled from Wikidata.
struct WikidataAnswer: Codable, Hashable {
    /// English name, e.g. "Google Chrome".
    let name: String
    /// Other English names people might type, e.g. ["Chrome"].
    let aliases: [String]
    /// How many Wikipedia language editions have an article about it.
    /// Used as a popularity score: more sitelinks = better known = less rare.
    let sitelinks: Int
}

/// Second web API: asks Wikidata (https://query.wikidata.org) for every member
/// of a category, so prompts like "Name a dog breed" accept hundreds of answers
/// instead of a hand-written list.
///
/// Example: the dog-breed question sends this SPARQL pattern
///   ?item wdt:P31 wd:Q39367.          ← "instance of: dog breed"
/// and gets back rows like
///   { "name": "Labrador Retriever", "links": "81", "aliases": "Labrador|Lab" }
///
/// Results are cached on disk for a week. If the network fails, a stale cache is
/// used; if there's no cache either, the question keeps its built-in answers.
struct WikidataService {
    enum WikidataError: Error { case badURL, badResponse }

    private static let endpoint = "https://query.wikidata.org/sparql"
    /// Wikidata asks every app to identify itself.
    private static let userAgent = "Krillion/1.0 (iOS student project)"
    private static let maxCacheAge: TimeInterval = 7 * 24 * 60 * 60

    /// Every answer for the question's Wikidata pattern, most popular first.
    func answers(for question: Question) async throws -> [WikidataAnswer] {
        guard let pattern = question.wikidataPattern else { return [] }

        let cached = Self.readCache(id: question.id)
        if let cached, Date.now.timeIntervalSince(cached.fetched) < Self.maxCacheAge {
            return cached.answers
        }

        do {
            let fresh = try await fetch(pattern: pattern)
            Self.writeCache(CachedAnswers(fetched: .now, answers: fresh), id: question.id)
            return fresh
        } catch {
            // Offline or Wikidata is busy: an old answer list beats none.
            if let cached { return cached.answers }
            throw error
        }
    }

    // MARK: Network

    private func fetch(pattern: String) async throws -> [WikidataAnswer] {
        // Name, popularity and all English aliases for each matching item.
        // Names that are the same in every language (e.g. "Toy Story") are
        // stored under the multilingual "mul" label instead of "en", so fall
        // back to that; without it, Pixar's biggest films go missing.
        let query = """
        SELECT ?item ?name ?links (GROUP_CONCAT(DISTINCT ?alias; separator="|") AS ?aliases) WHERE {
          \(pattern)
          ?item wikibase:sitelinks ?links.
          OPTIONAL { ?item rdfs:label ?en. FILTER(LANG(?en) = "en") }
          OPTIONAL { ?item rdfs:label ?mul. FILTER(LANG(?mul) = "mul") }
          BIND(COALESCE(?en, ?mul) AS ?name)
          FILTER(BOUND(?name))
          OPTIONAL { ?item skos:altLabel ?alias. FILTER(LANG(?alias) IN ("en", "mul")) }
        }
        GROUP BY ?item ?name ?links
        ORDER BY DESC(?links)
        """

        var components = URLComponents(string: Self.endpoint)
        components?.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components?.url else { throw WikidataError.badURL }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/sparql-results+json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WikidataError.badResponse
        }

        let rows = try JSONDecoder().decode(SPARQLResponse.self, from: data).results.bindings
        return Self.clean(rows)
    }

    /// Drops junk rows and merges duplicates (same name, different items).
    private static func clean(_ rows: [SPARQLResponse.Row]) -> [WikidataAnswer] {
        var byName: [String: WikidataAnswer] = [:]
        for row in rows {
            let name = displayName(row.name.value)
            let key = Question.normalize(name)
            // Skip unnamed items ("Q124567725") and anything that normalizes to nothing.
            guard !key.isEmpty, !looksLikeID(name), let links = Int(row.links.value) else { continue }

            let aliases = (row.aliases?.value ?? "")
                .split(separator: "|")
                .map(String.init)
                .filter(isUsefulAlias)

            if let existing = byName[key], existing.sitelinks >= links { continue }
            byName[key] = WikidataAnswer(name: name, aliases: aliases, sitelinks: links)
        }
        return byName.values.sorted { $0.sitelinks > $1.sitelinks }
    }

    /// Wikidata labels common nouns in lower case ("beagle", "gold").
    /// Capitalize the first letter to match the rest of the app.
    private static func displayName(_ label: String) -> String {
        guard let first = label.first, first.isLowercase else { return label }
        return first.uppercased() + label.dropFirst()
    }

    private static func looksLikeID(_ s: String) -> Bool {
        s.first == "Q" && s.dropFirst().allSatisfy(\.isNumber)
    }

    /// Keeps nicknames people would actually type ("Chrome", "Naija") and drops
    /// country codes and abbreviations ("SA", "zaf", "IE4", "MS IE").
    private static func isUsefulAlias(_ alias: String) -> Bool {
        alias.count >= 4
            && alias.count <= 40
            && alias.contains(where: \.isLowercase)
            && alias.split(separator: " ").count <= 5
    }

    // MARK: Disk cache (persists between launches)

    private struct CachedAnswers: Codable {
        let fetched: Date
        let answers: [WikidataAnswer]
    }

    /// Bump when the query changes so old cached answers are ignored.
    private static let cacheVersion = 2

    private static func cacheURL(id: Int) -> URL {
        URL.cachesDirectory.appending(path: "wikidata-v\(cacheVersion)-question-\(id).json")
    }

    private static func readCache(id: Int) -> CachedAnswers? {
        guard let data = try? Data(contentsOf: cacheURL(id: id)) else { return nil }
        return try? JSONDecoder().decode(CachedAnswers.self, from: data)
    }

    private static func writeCache(_ cache: CachedAnswers, id: Int) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL(id: id), options: .atomic)
    }
}

/// The shape of a Wikidata SPARQL JSON response (only the fields we read).
private struct SPARQLResponse: Decodable {
    struct Value: Decodable { let value: String }
    struct Row: Decodable {
        let name: Value
        let links: Value
        let aliases: Value?
    }
    struct Results: Decodable { let bindings: [Row] }
    let results: Results
}
