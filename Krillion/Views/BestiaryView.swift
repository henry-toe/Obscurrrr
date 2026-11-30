import SwiftUI

/// Rarity Bestiary: opened from the Results screen after a dive, so players
/// can't peek at answers beforehand. Shows the riddles just played with their
/// answers sorted into rarity tiers, from Plankton to Truly Obscurrr, and
/// highlights what the player answered.
/// Answers come live from the Wikidata and Datamuse Web APIs (cached on device).
struct BestiaryView: View {
    /// The riddles to show: the ones from the dive that just ended.
    let questions: [Question]
    /// What the player answered, keyed by prompt.
    private let records: [String: AnswerRecord]

    // Explicit init: the private properties would otherwise make the
    // memberwise init private, so ResultsView couldn't call it.
    init(questions: [Question] = QuestionBank.all, records: [AnswerRecord] = []) {
        self.questions = questions
        self.records = Dictionary(records.map { ($0.prompt, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @Environment(\.dismiss) private var dismiss
    @State private var category = "All"

    private var categories: [String] {
        ["All"] + Set(questions.map(\.category)).sorted()
    }

    private var filtered: [Question] {
        questions.filter { category == "All" || $0.category == category }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // GUI object: menu picker to filter by category
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    Text("\(filtered.count) riddles from yer dive. Tap one to see the treasure ye could have found, from Plankton to Truly Obscurrr.")
                }

                Section("Yer riddles") {
                    ForEach(filtered) { question in
                        NavigationLink(value: question) {
                            HStack(spacing: 12) {
                                Image(systemName: Self.icon(for: question.category))
                                    .frame(width: 28)
                                    .foregroundStyle(Theme.parchmentDark)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(question.prompt)
                                        .font(.body.weight(.semibold))
                                    Text(records[question.prompt].map { "Ye said: \($0.typedAnswer)" } ?? question.category)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let record = records[question.prompt] {
                                    if let tier = record.tier {
                                        TierBadge(tier: tier)
                                    } else {
                                        MissBadge()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationDestination(for: Question.self) { question in
                BestiaryDetailView(question: question, record: records[question.prompt])
            }
            // Match Settings, the logbook and the rules sheet: dark navy, light text.
            .scrollContentBackground(.hidden)
            .background(Theme.abyss)
            .navigationTitle("Rarity Bestiary")
            .toolbar { Button("Done") { dismiss() } }
        }
        .preferredColorScheme(.dark)
    }

    static func icon(for category: String) -> String {
        switch category {
        case "Animals": "pawprint.fill"
        case "Tech": "desktopcomputer"
        case "Geography": "globe.americas.fill"
        case "Food": "fork.knife"
        case "Music": "music.note"
        case "Ocean": "fish.fill"
        case "Science": "atom"
        case "Games": "dice.fill"
        case "Colors": "paintpalette.fill"
        case "Space": "moon.stars.fill"
        case "Movies": "film.fill"
        case "Myths": "bolt.fill"
        default: "questionmark.circle"
        }
    }
}

/// One riddle's answers, grouped by rarity tier, with the player's own answer
/// highlighted and a search bar over every known answer.
struct BestiaryDetailView: View {
    let question: Question
    /// What the player answered on this riddle (nil if opened without a dive).
    let record: AnswerRecord?

    init(question: Question, record: AnswerRecord? = nil) {
        self.question = question
        self.record = record
    }

    /// Answers shown per tier, best known first, so the list stays readable
    /// even when Wikidata returns hundreds of dog breeds. Search sees them all.
    private static let perTier = 8

    struct RankedAnswer: Identifiable, Hashable {
        let answer: String
        let tier: RarityTier
        var id: String { answer }
    }

    struct TierGroup: Identifiable {
        let tier: RarityTier
        let answers: [String]
        var id: Int { tier.rawValue }
    }

    /// Every ranked answer, most common first.
    @State private var allRanked: [RankedAnswer] = []
    @State private var groups: [TierGroup] = []
    @State private var loading = true
    @State private var source = ""
    @State private var search = ""

    private var searchResults: [RankedAnswer] {
        allRanked.filter { $0.answer.localizedCaseInsensitiveContains(search) }
    }

    /// How many known answers are in a rarer tier than the player's.
    private var rarerCount: Int? {
        guard let tier = record?.tier, !allRanked.isEmpty else { return nil }
        return allRanked.filter { $0.tier > tier }.count
    }

    var body: some View {
        List {
            if let record {
                yourAnswerSection(record)
            }

            if loading {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Charting the depths…").foregroundStyle(.secondary)
                    }
                }
            } else if !search.isEmpty {
                // GUI object: search results across every known answer
                Section("\(searchResults.count) matches") {
                    if searchResults.isEmpty {
                        Text("No treasure by that name.").foregroundStyle(.secondary)
                    }
                    ForEach(searchResults.prefix(50)) { item in
                        answerRow(item.answer, tier: item.tier)
                    }
                }
            } else if groups.isEmpty {
                // Offline and nothing cached: still show the built-in answers.
                Section("Answers (offline)") {
                    Text(question.builtInAnswers.joined(separator: ", "))
                }
            } else {
                Section {
                    LabeledContent("Answers known", value: allRanked.count.formatted())
                    LabeledContent("Ranked by", value: source)
                }
                ForEach(groups.reversed()) { group in
                    Section {
                        ForEach(group.answers, id: \.self) { answerRow($0) }
                    } header: {
                        HStack {
                            Text("\(group.tier.emoji) \(group.tier.name)")
                            Spacer()
                            TierBadge(tier: group.tier, text: "\(group.tier.points) pts")
                        }
                        .textCase(nil)
                    }
                }
            }
        }
        .searchable(text: $search,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search every answer")
        .scrollContentBackground(.hidden)
        .background(Theme.abyss)
        .navigationTitle(question.prompt)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: Rows

    private func yourAnswerSection(_ record: AnswerRecord) -> some View {
        Section("Yer answer") {
            HStack {
                Text(record.typedAnswer).font(.body.weight(.bold))
                Spacer()
                if let tier = record.tier {
                    TierBadge(tier: tier)
                } else {
                    MissBadge()
                }
            }
            .listRowBackground(Theme.treasureRed.opacity(0.35))

            if let rarerCount {
                Text(rarerCount == 0
                     ? "Nothing rarer on the map. Ye hit the bottom of the sea!"
                     : "\(rarerCount.formatted()) known answers were rarer than yers.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if !record.isCorrect && !loading {
                Text("Search below to see what would have counted.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One answer. The player's own answer gets a red highlight and a seal.
    private func answerRow(_ answer: String, tier: RarityTier? = nil) -> some View {
        let mine = isYours(answer)
        return HStack {
            Text(answer).font(mine ? .body.weight(.bold) : .body)
            Spacer()
            if mine {
                Label("Yer answer", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.parchment)
            } else if let tier {
                TierBadge(tier: tier)
            }
        }
        .listRowBackground(mine ? Theme.treasureRed.opacity(0.35) : nil)
    }

    private func isYours(_ answer: String) -> Bool {
        guard let mine = record?.matchedAnswer else { return false }
        return Question.normalize(mine) == Question.normalize(answer)
    }

    // MARK: Data from the Web APIs

    private func load() async {
        guard loading else { return }

        if question.wikidataPattern != nil,
           let wiki = try? await WikidataService().answers(for: question),
           !wiki.isEmpty {
            // Wikidata: rank every answer by how well known it is.
            let merged = question.merging(wiki)
            allRanked = merged.validAnswers
                .compactMap { answer in merged.rank(of: answer).map { (answer, $0) } }
                .sorted { $0.1 < $1.1 }
                .map { RankedAnswer(answer: $0.0, tier: RarityTier.from(popularityRank: $0.1)) }
            source = "Wikidata"
        } else {
            // Datamuse: rank the built-in answers by how often the word is used.
            let answers = question.builtInAnswers
            let rare = await RarityService().rarest(of: answers, limit: answers.count)
            // `rare` is rarest first; flip it so the list runs common to rare.
            allRanked = rare.reversed().map { RankedAnswer(answer: $0.answer, tier: $0.tier) }
            source = "Datamuse"
        }
        groups = group(allRanked)
        loading = false
    }

    /// Buckets answers into tiers (common to rare), keeping the first few of
    /// each, plus the player's own answer wherever it falls.
    private func group(_ items: [RankedAnswer]) -> [TierGroup] {
        var byTier: [RarityTier: [String]] = [:]
        for item in items
        where byTier[item.tier, default: []].count < Self.perTier || isYours(item.answer) {
            byTier[item.tier, default: []].append(item.answer)
        }
        return RarityTier.allCases.compactMap { tier in
            byTier[tier].map { TierGroup(tier: tier, answers: $0) }
        }
    }
}

#Preview {
    BestiaryView()
}
