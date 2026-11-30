import SwiftUI
import SwiftData

/// Screen 2: the game itself. Shown full-screen over the tab bar.
struct DiveView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var vm: DiveViewModel
    @State private var saved = false
    @FocusState private var fieldFocused: Bool

    /// Present only for multiplayer rounds; used to share the score with the crew.
    private let lobby: LobbyService?

    init(practice: Bool, secondsPerQuestion: Int) {
        let questions = practice ? QuestionBank.practice() : QuestionBank.daily()
        lobby = nil
        _vm = State(initialValue: DiveViewModel(
            questions: questions,
            isPractice: practice,
            secondsPerQuestion: secondsPerQuestion
        ))
    }

    /// Multiplayer round: the seed comes from the host so everyone gets the same
    /// questions. Saved as a practice dive so it doesn't lock the Daily Dive.
    init(round: LobbyRound, lobby: LobbyService) {
        self.lobby = lobby
        _vm = State(initialValue: DiveViewModel(
            questions: QuestionBank.seeded(round.seed),
            isPractice: true,
            secondsPerQuestion: round.secondsPerQuestion
        ))
    }

    private var title: String {
        if lobby != nil { return "Crew Dive" }
        return vm.isPractice ? "Practice Dive" : "Daily Dive"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.oceanGradient.ignoresSafeArea()

                if vm.isFinished {
                    ResultsView(records: vm.records,
                                totalPoints: vm.totalPoints,
                                shareText: vm.shareText,
                                leaderboard: lobby?.scores ?? [],
                                highlightPlayer: lobby?.playerName ?? "") { dismiss() }
                } else if vm.isLoading {
                    loadingScreen
                } else {
                    questionScreen
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                if !vm.isFinished {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Quit") {
                            vm.quit()
                            dismiss()
                        }
                    }
                }
            }
        }
        // The home screen is light; without this the dive's glass cards turn
        // light gray and the parchment text on them becomes hard to read.
        .preferredColorScheme(.dark)
        .onAppear {
            vm.start()
            fieldFocused = true
        }
        .onDisappear { vm.quit() }
        .onChange(of: vm.isLoading) { _, loading in
            if !loading { fieldFocused = true }
        }
    }

    // MARK: Loading screen

    /// Shown for a second or so while Wikidata answers load.
    private var loadingScreen: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(Theme.foam)
            Text("Charting the waters…")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.foam)
            Text("Fetching today's treasure from Wikidata")
                .font(.subheadline)
                .foregroundStyle(Theme.foam.opacity(0.6))
        }
    }

    // MARK: Question screen

    private var isAnswering: Bool {
        if case .answering = vm.phase { true } else { false }
    }

    private var questionScreen: some View {
        VStack(spacing: 20) {
            // GUI object: progress bar for the whole dive
            ProgressView(value: vm.progress)
                .tint(Theme.krill)

            HStack {
                Text("Prompt \(vm.index + 1) of \(vm.questions.count)")
                Spacer()
                Label("\(vm.depth) m", systemImage: "arrow.down.to.line")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.foam.opacity(0.8))

            // Full size while answering; smaller once the clock has stopped,
            // to leave room for the feedback card.
            TimerRing(remaining: vm.timeRemaining, total: Double(vm.secondsPerQuestion))
                .frame(width: isAnswering ? 90 : 56, height: isAnswering ? 90 : 56)
                .animation(.snappy, value: isAnswering)

            VStack(spacing: 8) {
                Text(vm.currentQuestion.category.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(3)
                    .foregroundStyle(Theme.krill)
                Text(vm.currentQuestion.prompt)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.foam)
                    // Always show the whole prompt (wrapping if needed) instead
                    // of being the first thing squeezed when the card is tall.
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            switch vm.phase {
            case .loading:
                EmptyView()
            case .answering:
                answerInput
            case .scoring:
                ProgressView("Measuring rarity…")
                    .tint(Theme.foam)
                    .foregroundStyle(Theme.foam)
                    .padding()
            case .feedback(let record):
                FeedbackCard(record: record,
                             examples: Array(vm.currentQuestion.validAnswers.prefix(3)),
                             rareAnswers: vm.rareAnswersToShow(for: record),
                             isLoadingRare: vm.isLoadingRareAnswers)
                Button(vm.isLastQuestion ? "See Results" : "Next Prompt") { advance() }
                    .buttonStyle(PrimaryButtonStyle())
            case .finished:
                EmptyView()
            }
        }
        .padding()
    }

    private var answerInput: some View {
        VStack(spacing: 12) {
            // GUI object: text field (autocorrect on, so typos get fixed before scoring)
            TextField("Type your answer…", text: $vm.input)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled(false)
                .submitLabel(.go)
                .focused($fieldFocused)
                .onSubmit { submitAnswer() }
                .padding()
                .background(Theme.foam.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(vm.rejectedAnswer == nil ? .clear : Theme.krill, lineWidth: 2)
                )
                .foregroundStyle(Theme.foam)

            // Wrong guess: stay on this question and let them try again while time remains.
            if let rejected = vm.rejectedAnswer {
                Label("“\(rejected)” isn't on the list. Try again!", systemImage: "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.krill)
                    .multilineTextAlignment(.center)
                    .id(vm.wrongAttempts)   // re-animates on every new wrong guess
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            // GUI object: button
            Button("Submit") { submitAnswer() }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    /// Scores the typed answer. Wrong guesses keep the field focused so the
    /// player can immediately try again.
    private func submitAnswer() {
        Task {
            await vm.submit()
            if case .answering = vm.phase {
                withAnimation(.snappy) { fieldFocused = true }
            }
        }
    }

    private func advance() {
        vm.next()
        if vm.isFinished {
            saveResult()
        } else {
            fieldFocused = true
        }
    }

    private func saveResult() {
        guard !saved else { return }
        saved = true
        context.insert(DiveResult(records: vm.records, isPractice: vm.isPractice))
        try? context.save()

        // Multiplayer: tell the rest of the crew how deep we got.
        if let lobby {
            let emojis = vm.records.map { $0.tier?.emoji ?? "❌" }.joined()
            lobby.report(points: vm.totalPoints, emojis: emojis)
        }
    }
}

/// Circular countdown for the per-question timer.
struct TimerRing: View {
    let remaining: Double
    let total: Double

    private var fraction: Double { max(0, min(1, remaining / total)) }

    var body: some View {
        ZStack {
            Circle().stroke(Theme.foam.opacity(0.15), lineWidth: 8)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(fraction < 0.25 ? Color.red : Theme.lagoon,
                        style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: fraction)
            Text("\(Int(max(0, remaining).rounded(.up)))")
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(Theme.foam)
        }
    }
}

/// Shows how the last answer scored, plus rarer answers the player could
/// have given so they learn something from every prompt.
struct FeedbackCard: View {
    let record: AnswerRecord
    /// Common answers, used on a miss if the rare ones couldn't load (offline).
    let examples: [String]
    let rareAnswers: [RareAnswer]
    let isLoadingRare: Bool

    var body: some View {
        VStack(spacing: 8) {
            if let tier = record.tier {
                Text(tier.emoji).font(.system(size: 48))
                TierBadge(tier: tier, large: true)
                Text("“\(record.matchedAnswer ?? record.typedAnswer)” · +\(tier.points) pts")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.foam)
            } else {
                Text("🫧").font(.system(size: 48))
                Text(record.typedAnswer == "—" ? "Out of air!" : "Not on the list")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.krill)
            }

            rareSection
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    @ViewBuilder
    private var rareSection: some View {
        if isLoadingRare {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.foam)
                Text("Charting rarer treasure…")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.foam.opacity(0.8))
        } else if !rareAnswers.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                // Separates your result from the list. A plain Divider was too
                // faint to see on the dark card.
                Rectangle()
                    .fill(Theme.foam.opacity(0.35))
                    .frame(height: 1)
                    .padding(.bottom, 12)
                Text(record.isCorrect ? "EVEN RARER TREASURE" : "RARE TREASURE YE MISSED")
                    .font(.caption.weight(.heavy))
                    .tracking(1.5)
                    .foregroundStyle(Theme.foam.opacity(0.7))
                    .padding(.bottom, 4)
                ForEach(rareAnswers) { rare in
                    HStack(spacing: 12) {
                        // Full size always; a really long name wraps to a
                        // second line rather than shrinking.
                        Text(rare.answer)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.foam)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        TierBadge(tier: rare.tier)
                    }
                    .padding(.vertical, 7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if record.isCorrect {
            Text("Nothing rarer on our map. Ye found the deepest treasure!")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.foam.opacity(0.8))
        } else {
            Text("Some answers that work: \(examples.joined(separator: ", "))")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.foam.opacity(0.8))
        }
    }
}

/// A rarity tier as a solid coloured pill, e.g. [Obscurrr +100].
/// Solid fill + contrasting text reads far better than coloured text on glass.
struct TierBadge: View {
    let tier: RarityTier
    /// Large: the tier you just scored (name only). Small: a row in a list.
    var large = false
    /// Replaces the default label, e.g. "100 pts" in the rules sheet.
    var text: String? = nil

    var body: some View {
        Text(text ?? (large ? tier.name : "\(tier.shortName) +\(tier.points)"))
            .font(large ? .title3.weight(.heavy) : .subheadline.weight(.bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 16 : 10)
            .padding(.vertical, large ? 6 : 4)
            .foregroundStyle(tier.badgeTextColor)
            .background(tier.color, in: Capsule())
    }
}

#Preview {
    DiveView(practice: true, secondsPerQuestion: 25)
        .modelContainer(for: DiveResult.self, inMemory: true)
        .preferredColorScheme(.dark)
}
