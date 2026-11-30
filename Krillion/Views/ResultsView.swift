import SwiftUI

/// End-of-dive summary: final depth, every answer, and a share button.
/// Sized to fit an iPhone 17 without scrolling; the buttons are pinned to the
/// bottom so leaving never depends on scrolling (even with a crew leaderboard).
struct ResultsView: View {
    let records: [AnswerRecord]
    let totalPoints: Int
    let shareText: String
    /// Crew scores for a multiplayer round; empty for solo dives.
    var leaderboard: [LobbyScore] = []
    var highlightPlayer: String = ""
    let onDone: () -> Void

    @State private var showBestiary = false

    /// The riddles from this dive, looked up by prompt, for the Bestiary.
    private var playedQuestions: [Question] {
        records.compactMap { record in
            QuestionBank.all.first { $0.prompt == record.prompt }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 2) {
                    Text("You reached")
                        .foregroundStyle(Theme.foam.opacity(0.7))
                    Text("\(totalPoints * 10) m")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.foam)
                    Text("\(totalPoints) / 700 doubloons")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.foam.opacity(0.7))
                }

                if !leaderboard.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CREW LEADERBOARD")
                            .font(.caption.weight(.heavy))
                            .tracking(1.5)
                            .foregroundStyle(Theme.foam.opacity(0.7))
                        LeaderboardRows(scores: leaderboard, highlight: highlightPlayer)
                            .foregroundStyle(Theme.foam)
                        Text("Scores appear as each pirate finishes.")
                            .font(.caption2)
                            .foregroundStyle(Theme.foam.opacity(0.6))
                    }
                    .card()
                }

                AnswerList(records: records)
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        // Only scrolls if it doesn't fit (e.g. a long crew leaderboard).
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                // Answers are only revealed after the dive, never before it.
                Button { showBestiary = true } label: {
                    Label("Open the Rarity Bestiary", systemImage: "books.vertical.fill")
                        .frame(height: 22)
                }
                .buttonStyle(PrimaryButtonStyle(color: Theme.wood))
                .disabled(playedQuestions.isEmpty)

                HStack(spacing: 12) {
                    // Same fixed label height on both: the share icon is taller
                    // than the arrow, which made the Share button a bit taller.
                    ShareLink(item: shareText) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(height: 22)
                    }
                    .buttonStyle(PrimaryButtonStyle(color: Theme.lagoon))

                    Button(action: onDone) {
                        Label("Back to Surface", systemImage: "arrow.up")
                            .lineLimit(1)
                            .frame(height: 22)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .sheet(isPresented: $showBestiary) {
            BestiaryView(questions: playedQuestions, records: records)
        }
    }
}

/// One row per prompt: what was asked, what you said, and the tier badge.
/// Reused by ResultsView and the logbook detail screen.
struct AnswerList: View {
    let records: [AnswerRecord]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(records) { record in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(record.prompt) · \(String(format: "%.1fs", record.secondsUsed))")
                            .font(.caption)
                            .foregroundStyle(Theme.foam.opacity(0.6))
                            .lineLimit(1)
                        Text(record.typedAnswer)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.foam)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let tier = record.tier {
                        TierBadge(tier: tier)
                    } else {
                        MissBadge()
                    }
                }
                .padding(.vertical, 7)
            }
        }
        .card()
    }
}

/// Red pill for a wrong or timed-out answer, styled like TierBadge.
struct MissBadge: View {
    var body: some View {
        Text("Miss +0")
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(Theme.krill, in: Capsule())
    }
}

#Preview {
    ZStack {
        Theme.oceanGradient.ignoresSafeArea()
        ResultsView(
            records: [
                AnswerRecord(prompt: "Name a farm animal", typedAnswer: "Llama", matchedAnswer: "Llama", tier: .shark, secondsUsed: 4.2),
                AnswerRecord(prompt: "Name a web browser", typedAnswer: "Chrome", matchedAnswer: "Chrome", tier: .plankton, secondsUsed: 2.0),
                AnswerRecord(prompt: "Name a fruit", typedAnswer: "—", matchedAnswer: nil, tier: nil, secondsUsed: 25),
            ],
            totalPoints: 70,
            shareText: "Obscurrr test",
            onDone: {}
        )
    }
    .preferredColorScheme(.dark)
}
