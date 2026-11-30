import Foundation
import Observation

/// Runs one dive: the question order, the countdown timer, scoring and results.
@MainActor
@Observable
final class DiveViewModel {
    enum Phase {
        /// Fetching extra answers from Wikidata before the first prompt.
        case loading
        case answering
        case scoring
        case feedback(AnswerRecord)
        case finished
    }

    /// Built-in questions, upgraded in place as Wikidata answers arrive.
    private(set) var questions: [Question]
    let isPractice: Bool
    let secondsPerQuestion: Int

    var index = 0
    var input = ""
    var timeRemaining: Double
    var records: [AnswerRecord] = []
    var phase: Phase = .loading
    /// The most recent wrong guess on the current question, shown as a
    /// "try again" hint. Cleared when the next question starts.
    var rejectedAnswer: String?
    /// How many wrong guesses were made on the current question.
    var wrongAttempts = 0
    /// The rarest valid answers for the current prompt, rarest first. Looked up
    /// in the background while the player answers, then shown on the feedback card.
    var rareAnswers: [RareAnswer] = []
    var isLoadingRareAnswers = false

    private var timerTask: Task<Void, Never>?
    private var rareTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var wikidataTasks: [Task<Void, Never>] = []
    private let rarity = RarityService()
    private let wikidata = WikidataService()

    init(questions: [Question], isPractice: Bool, secondsPerQuestion: Int) {
        self.questions = questions
        self.isPractice = isPractice
        self.secondsPerQuestion = secondsPerQuestion
        self.timeRemaining = Double(secondsPerQuestion)
    }

    // MARK: Derived values

    var currentQuestion: Question { questions[index] }
    var isLastQuestion: Bool { index == questions.count - 1 }
    var totalPoints: Int { records.reduce(0) { $0 + $1.points } }
    var depth: Int { totalPoints * 10 }
    var progress: Double { Double(records.count) / Double(questions.count) }
    var isFinished: Bool { if case .finished = phase { true } else { false } }
    var isLoading: Bool { if case .loading = phase { true } else { false } }

    // MARK: Flow

    /// Loads Wikidata answers, then starts the first prompt's timer.
    func start() {
        guard records.isEmpty, isLoading, loadTask == nil else { return }
        loadTask = Task { [weak self] in
            await self?.loadWikidataAnswers()
            guard let self, !Task.isCancelled else { return }
            self.phase = .answering
            self.startTimer()
            self.loadRareAnswers()
        }
    }

    /// Stops the countdown (the question is over, or the player left).
    func stop() {
        timerTask?.cancel()
        timerTask = nil
    }

    /// Player left the dive: stop the timer and any background lookups.
    func quit() {
        stop()
        loadTask?.cancel()
        wikidataTasks.forEach { $0.cancel() }
        rareTask?.cancel()
        rareTask = nil
    }

    /// Checks the typed answer.
    ///
    /// - A correct answer is scored right away and the question ends.
    /// - A wrong answer does **not** end the question: the player gets a hint and
    ///   can keep guessing while the timer runs.
    /// - When the timer hits zero it calls this with `timedOut: true`, which
    ///   records a miss and moves on.
    func submit(timedOut: Bool = false) async {
        guard case .answering = phase else { return }

        let question = currentQuestion
        let typed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = question.match(typed)

        // Wrong (or empty) guess with time still on the clock: stay on this question.
        if matched == nil && !timedOut {
            guard !typed.isEmpty else { return }
            wrongAttempts += 1
            rejectedAnswer = typed
            input = ""
            return
        }

        stop()
        let used = Double(secondsPerQuestion) - max(timeRemaining, 0)

        var tier: RarityTier?
        if let matched {
            phase = .scoring
            tier = await rarity.tier(for: matched, in: question)
        }

        // On a timeout, show the last wrong guess rather than a blank.
        let shown = typed.isEmpty ? (rejectedAnswer ?? "—") : typed

        let record = AnswerRecord(
            prompt: question.prompt,
            typedAnswer: shown,
            matchedAnswer: matched,
            tier: tier,
            secondsUsed: used
        )
        records.append(record)
        phase = .feedback(record)
    }

    func next() {
        if isLastQuestion {
            phase = .finished
        } else {
            index += 1
            input = ""
            rejectedAnswer = nil
            wrongAttempts = 0
            phase = .answering
            startTimer()
            loadRareAnswers()
        }
    }

    /// Rare answers to show on the feedback card: ones rarer than what the
    /// player scored (any rare ones on a miss), never their own answer.
    func rareAnswersToShow(for record: AnswerRecord) -> [RareAnswer] {
        rareAnswers
            .filter { $0.answer != record.matchedAnswer }
            .filter { rare in record.tier.map { rare.tier > $0 } ?? true }
            .prefix(3)
            .map { $0 }
    }

    /// Starts looking up how rare every valid answer to the current prompt is.
    private func loadRareAnswers() {
        rareTask?.cancel()
        rareAnswers = []
        isLoadingRareAnswers = true
        let questionIndex = index
        let question = currentQuestion
        rareTask = Task { [weak self, rarity] in
            let found = await rarity.rarest(for: question, limit: 4)
            guard let self, !Task.isCancelled, self.index == questionIndex else { return }
            self.rareAnswers = found
            self.isLoadingRareAnswers = false
        }
    }

    // MARK: Wikidata

    /// Asks Wikidata for every question's answers at once (about a second).
    /// Waits at most 5 seconds so a slow network never stalls the dive; lookups
    /// still running after that merge in whenever they finish.
    private func loadWikidataAnswers() async {
        let service = wikidata
        let snapshot = questions
        let fetches = snapshot.indices
            .filter { snapshot[$0].wikidataPattern != nil }
            .map { i in
                Task { @MainActor [weak self] in
                    // Fails quietly: the question keeps its built-in answers.
                    let answers = (try? await service.answers(for: snapshot[i])) ?? []
                    guard !Task.isCancelled else { return }
                    self?.mergeWikidata(answers, at: i)
                }
            }
        guard !fetches.isEmpty else { return }
        wikidataTasks = fetches

        await withTaskGroup(of: Void.self) { group in
            group.addTask { for fetch in fetches { await fetch.value } }
            group.addTask { try? await Task.sleep(for: .seconds(5)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func mergeWikidata(_ answers: [WikidataAnswer], at i: Int) {
        // Too late for a question that's already been answered.
        guard !answers.isEmpty, i >= records.count else { return }
        questions[i] = questions[i].merging(answers)
        // Arrived mid-question: refresh the "rarer treasure" list too.
        if i == index, case .answering = phase { loadRareAnswers() }
    }

    /// Emoji summary for the share sheet, e.g. "🦐🦑❌🐋✨🦠🦈".
    var shareText: String {
        let row = records.map { $0.tier?.emoji ?? "❌" }.joined()
        let date = Date.now.formatted(date: .abbreviated, time: .omitted)
        return "Krillion Daily Dive — \(date)\n\(row)\nReached \(depth) m (\(totalPoints) pts)"
    }

    // MARK: Timer

    private func startTimer() {
        timerTask?.cancel()
        timeRemaining = Double(secondsPerQuestion)
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                self.timeRemaining -= 0.1
                if self.timeRemaining <= 0 {
                    // Time's up: score whatever was typed and move on. Run it in a
                    // fresh Task because submit() cancels this timer task (which
                    // would also cancel the network request).
                    Task { await self.submit(timedOut: true) }
                    return
                }
            }
        }
    }
}
