# Obscurrr: The Daily Dive (iOS)

A pirate-themed SwiftUI word game where the obvious answer is the weakest one.
Each dive has 7 prompts, like "Name a fruit" or "Name a chemical element", with a
countdown for each one. A correct answer scores points, and a **rarer** correct
answer scores more. Answers and rarity come live from two Web APIs: Wikidata
(every member of a category, ranked by how well known it is) and Datamuse (how
often a word appears in English). Your depth is points × 10, so a perfect dive
reaches 7,000 m.

Inspired by the web game [krillion.io](https://krillion.io).

## Features
- **Daily Dive:** the same 7 prompts for everyone on a given day (picked with a date-based seed). It can be played once per day unless replays are turned on in Settings.
- **Practice Voyage:** a random set of 7 prompts, playable any time.
- **Crew Dive (multiplayer):** host or join a lobby with nearby players over Wi-Fi or Bluetooth (MultipeerConnectivity, so no server or account is needed). Lobbies can be public or password-protected. Everyone gets the same prompts, and the scores appear on a shared leaderboard.
- **Wrong guesses don't end the prompt:** you get a "try again" hint and can keep guessing until the timer runs out.
- **Rare treasure ye missed:** after each prompt, the feedback card shows up to 3 rarer valid answers with their tiers, so every prompt teaches you something new. Their rarity is looked up in the background while you answer.
- **Captain's Log:** the history of every finished dive, which you can filter by Daily or Practice and open for a per-answer breakdown.
- **Share:** an emoji summary of your dive, e.g. `🦐🦑❌🐋✨🦠🦈`.

## Rarity tiers
Rarity is always measured against the other answers to the same prompt, so
"Penne" is compared with other pastas, not with every word in English.

| Tier | Points | Wikidata prompts (popularity rank) | Other prompts (Datamuse, share of answers) |
|---|---|---|---|
| 🦠 Plankton | 10 | 1 – 5 | most common 20% |
| 🦐 Shrimp | 25 | 6 – 12 | next 20% |
| 🦑 Squid | 40 | 13 – 22 | next 20% |
| 🦈 Shark | 60 | 23 – 35 | next 15% |
| 🐋 Whale | 80 | 36 – 50 | next 15% |
| ✨ Truly Obscurrr | 100 | past 50th | rarest 10% |

If the device is offline, a correct answer scores Squid (40 pts).

## Open & run
1. Double-click `Krillion.xcodeproj` (needs Xcode 16 or newer; the deployment target is iOS 18).
2. Choose an iPhone simulator and press **⌘R**.
3. To run on a real phone, go to Target → Signing & Capabilities and pick your Team.
4. To try multiplayer, run the app on two devices on the same Wi-Fi network (or with Bluetooth on) and allow local network access when asked.

The source files sit in the `Krillion/` folder, which Xcode syncs automatically. Any `.swift` file you add there is compiled with no extra setup.

## Project layout
```
Krillion/
├─ KrillionApp.swift          app entry, SwiftData container, opens HomeView
├─ Info.plist                 Bonjour service for multiplayer lobbies
├─ Theme/Theme.swift          pirate colour palette, card + button styles
├─ Models/
│  ├─ Question.swift          Question + AnswerRecord structs, answer matching
│  ├─ RarityTier.swift        6 rarity tiers (10–100 pts) + RareAnswer
│  ├─ DiveResult.swift        @Model saved with SwiftData
│  ├─ QuestionBank.swift      14 prompts, date-seeded daily pick, seeded picks for multiplayer
│  └─ Lobby.swift             lobby info, rounds, scores, network messages
├─ Services/
│  ├─ RarityService.swift     Datamuse Web API call, lookup cache, rarest answers
│  └─ LobbyService.swift      host/join lobbies with MultipeerConnectivity
├─ ViewModels/DiveViewModel.swift   game loop, timer, scoring, rare-answer lookup
└─ Views/
   ├─ HomeView.swift          home screen, rules sheet
   ├─ DiveView.swift          the game: timer ring, answer field, feedback card
   ├─ ResultsView.swift       final depth, answer list, crew leaderboard, share
   ├─ HistoryView.swift       Captain's Log + dive detail
   ├─ SettingsView.swift      time per prompt, replays, clear log
   └─ MultiplayerView.swift   create lobby, join lobby, lobby room
```

## Rubric checklist
| Item | Where |
|---|---|
| 3 Screens | Home, Dive, Results, Captain's Log (+ detail), Settings, Rules sheet, and the Crew Dive screens (Create Lobby, Join Lobby, Lobby Room) |
| 3 Colors | `Theme`: parchment (paper background), treasureRed (main buttons), deepSea (secondary buttons, game background), wood (borders and text), plus a colour per rarity tier |
| 3 Data Types | `String`, `Int`, `Double`, `Bool`, `Date`, `Data`, `UInt64`, enums (`RarityTier`, `LobbyMessage`), structs (`Question`, `AnswerRecord`) |
| 3 GUI Objects | TextField, Button, ProgressView, Picker (segmented + menu), Toggle, List, Form, ShareLink, Link, alerts |
| Web API | `RarityService` calls `api.datamuse.com` for word frequency, which sets the rarity tier and finds the rarest answers to each prompt |
| Persistent Storage | SwiftData `DiveResult` (dive history) + `@AppStorage` (time per prompt, replays, pirate name) |
| User Experience | Countdown ring, retry on wrong guesses, instant feedback card with rarer answers, shareable emoji summary, local multiplayer |
| Usefulness | Daily vocabulary and general-knowledge practice that rewards thinking past the obvious answer and shows you rarer answers you didn't know, with a history of your progress |

## Next steps / TODO
- Load questions from a remote JSON file instead of `QuestionBank.all`.
- Add more prompts, and add synonyms/aliases to the answer lists.
- Add a streak counter, haptics and sounds.
- Add a depth "ocean" animation that changes colour as you go deeper.
