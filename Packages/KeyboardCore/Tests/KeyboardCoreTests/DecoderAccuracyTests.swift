import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// Measures how often the decoder's best guess is the word the user meant, with the real
/// bundled dictionary and the key frames of an iPhone-width keyboard at the default key size.
///
/// Taps land around each key centre with Gaussian noise (a fraction of the key cap's width and
/// height), from a seeded generator so every run is the same. Set `FLYK_DECODER_REPORT=1` to
/// print every failure, not just the first few.
@Suite struct DecoderAccuracyTests {
    /// Repository root, worked out from this file's path.
    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static let dictionaryURL = repositoryRoot.appendingPathComponent("Assets/Dictionaries/en-NZ.fkd")
    static var hasRealDictionary: Bool { FileManager.default.fileExists(atPath: dictionaryURL.path) }
    static let verbose = ProcessInfo.processInfo.environment["FLYK_DECODER_REPORT"] != nil

    /// An iPhone 15/16-width keyboard at the default key size: four rows of 54 pt × 1.1.
    static let keyboardSize = CGSize(width: 393, height: 4 * 54 * 1.1)
    static let frames = LayoutGeometry.frames(for: LayoutProvider.layout(for: .enNZ, page: .letters), in: keyboardSize)

    nonisolated(unsafe) static let realDictionary: WordDictionary? = try? WordDictionary(contentsOf: dictionaryURL)

    // MARK: Word lists

    /// Everyday texting words, as the user expects them to appear.
    static let everydayWords: [String] = unique("""
    the you and that have what with this just know like going really thanks tomorrow because \
    people should would could there their they're I'm don't can't hello love sorry okay work home \
    time good great yes not but for are was can get got see now how out about when then them your \
    here right want need come back think thing make take well also much more some still even only \
    last next week today tonight morning night later soon maybe sure nice cool fine happy birthday \
    weekend dinner lunch coffee friends family mum dad baby kids school house car phone call text \
    message send pick meet after before again always never every something nothing anything \
    everyone someone where why who which been were will did does said tell talk feel look bad best \
    better first little big long new old please thank hope miss sleep tired busy free done ready \
    leaving coming getting doing having I'll you're it's that's didn't won't isn't wasn't couldn't \
    wouldn't haven't let's we're whānau kia ora aroha kai awesome heaps keen mate cheers sweet \
    jandals togs sounds plan though thought around money pretty bit yeah nah probably \
    already actually problem question minutes hour early late stuff parents \
    yesterday weather beach drive walk
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Everyday messages, typed word by word. Every word is in the bundled dictionary.
    static let messages: [String] = [
        "hey are you still keen for lunch tomorrow",
        "sorry I'm running late be there in ten minutes",
        "can you pick up some milk on the way home",
        "thanks heaps for the lovely dinner last night",
        "what time does the movie start",
        "I don't think I can make it today",
        "let me know when you get home safe",
        "kia ora whānau hope everyone is well",
        "did you see the game last night it was awesome",
        "just got to work now",
        "we're going to the beach this weekend if the weather is good",
        "have you finished the report yet",
        "my phone is about to die I'll call you later",
        "it's my turn to cook so what do you want",
        "that sounds great see you then",
        "can't wait to see you",
        "how was your day",
        "the kids are asleep finally",
        "I love you too",
        "where did you put the keys",
        "could you send me the address please",
        "I would rather stay in tonight",
        "should we bring anything",
        "they're coming over at six",
        "is there anything else you need from the shop",
        "happy birthday mate have a great day",
        "no worries at all",
        "on my way",
        "I was thinking we could go for a walk after work",
        "it doesn't matter just do whatever is easiest",
        "good morning how did you sleep",
        "the bus was late again",
        "remember to take your jacket it is cold out",
        "who else is coming tonight",
        "okay sounds good to me",
        "please let me know if anything changes",
        "I'm not sure yet maybe next week",
        "we should catch up soon",
        "that is so funny",
        "he said he would be here by five",
    ]

    static let messageWords: [String] = messages.flatMap { $0.split(separator: " ").map(String.init) }

    /// Short words that are easy to confuse, typed on their own.
    static let shortWords = ["in", "on", "of", "if", "is", "us", "to", "go", "it", "he", "at", "an",
                             "as", "so", "do", "my", "me", "be", "we", "or", "up", "no", "am", "I", "a"]

    /// Plain lowercase words across the frequency range: every 15th of the 4,500 most common.
    static func spreadWords(_ dictionary: WordDictionary) -> [String] {
        rankedPlainWords(dictionary, from: 0, to: 4500, step: 15)
    }

    /// Plain lowercase words (no capitals or apostrophes) ranked by frequency, every `step`th
    /// from rank `from` up to `to`.
    static func rankedPlainWords(_ dictionary: WordDictionary, from: Int, to: Int, step: Int) -> [String] {
        var plain: [(word: String, frequency: UInt8)] = []
        for length in 2...12 {
            for entry in dictionary.entries(withKeyLength: length) where entry.flags.isEmpty && entry.display == entry.keyForm {
                plain.append((entry.display, entry.frequency))
            }
        }
        let ranked = plain.sorted { $0.frequency > $1.frequency }.map(\.word)
        return stride(from: from, to: min(to, ranked.count), by: step).map { ranked[$0] }
    }

    static func unique(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
    }

    // MARK: Simulation

    struct Failure {
        var word: String
        var typed: String
        var got: [String]
    }

    struct Report {
        var trials = 0
        var top1 = 0
        var top3 = 0
        /// Trials where the word the typing engine would choose is the word meant: the best
        /// candidate within the correction budget, or the letters as typed if none is.
        var chosen = 0
        /// Candidate slots (of six) taken by another capitalisation of a word already listed.
        var caseDuplicates = 0
        var failures: [Failure] = []
        var rate1: Double { Double(top1) / Double(max(trials, 1)) }
        var rate3: Double { Double(top3) / Double(max(trials, 1)) }
        var rateChosen: Double { Double(chosen) / Double(max(trials, 1)) }

        mutating func record(_ word: String, typed: String, result: [String], chosen choice: String? = nil) {
            trials += 1
            if (choice ?? result.first) == word { chosen += 1 }
            if result.first == word { top1 += 1 } else { failures.append(Failure(word: word, typed: typed, got: Array(result.prefix(4)))) }
            if result.prefix(3).contains(word) { top3 += 1 }
            caseDuplicates += result.count - Set(result.map { $0.lowercased() }).count
        }
    }

    enum Slip { case none, dropLetter, extraTap, swapLetters }

    /// Letters to tap for a word: its key form, which drops apostrophes and folds macrons.
    static func keyLetters(_ word: String) -> [Character] {
        Array(KeyForm.make(word, language: .enNZ) ?? word.lowercased())
    }

    static func key(_ c: Character) -> KeyFrame {
        frames.first { if case .character(let s) = $0.key.kind { s == String(c) } else { false } }!
    }

    static func tap(_ c: Character, noise: (x: Double, y: Double)?, random: inout SeededRandom) -> CGPoint {
        let key = key(c)
        var point = key.centre
        if let noise {
            point.x += random.gaussian(sigma: Double(key.frame.width) * noise.x)
            point.y += random.gaussian(sigma: Double(key.frame.height) * noise.y)
        }
        return point
    }

    static func typedLetters(_ points: [CGPoint]) -> String {
        String(points.map { point -> Character in
            if let hit = LayoutGeometry.key(at: point, in: frames), case .character(let s) = hit.key.kind, hit.key.isLetter { return s.first! }
            return "·"
        })
    }

    /// Taps for `word` with noise and, optionally, one slip: a dropped letter (the second of a
    /// doubled pair if there is one), an extra tap next to one of the letters, or two
    /// neighbouring letters tapped in the wrong order.
    static func taps(for word: String, noise: (x: Double, y: Double)?, slip: Slip = .none, random: inout SeededRandom) -> [CGPoint] {
        var letters = keyLetters(word)
        switch slip {
        case .none:
            break
        case .dropLetter:
            if let doubled = (1..<letters.count).first(where: { letters[$0] == letters[$0 - 1] }) {
                letters.remove(at: doubled)
            } else {
                letters.remove(at: Int.random(in: 1..<letters.count, using: &random))
            }
        case .extraTap:
            break
        case .swapLetters:
            let pairs = (1..<letters.count).filter { letters[$0] != letters[$0 - 1] }
            if let i = pairs.randomElement(using: &random) { letters.swapAt(i - 1, i) }
        }
        var points = letters.map { tap($0, noise: noise, random: &random) }
        if slip == .extraTap {
            // A second touch that lands on a neighbouring key while reaching for a letter.
            let i = Int.random(in: 0..<points.count, using: &random)
            let pitch = Double(frames[1].centre.x - frames[0].centre.x)
            let angle = Double.random(in: 0..<(2 * .pi), using: &random)
            let extra = CGPoint(x: points[i].x + pitch * cos(angle), y: points[i].y + pitch * 0.8 * sin(angle))
            points.insert(extra, at: i + 1)
        }
        return points
    }

    static func evaluate(_ words: [String], decoder: SpatialDecoder, noise: (x: Double, y: Double)?, slip: Slip = .none, trialsPerWord: Int, seed: UInt64) -> Report {
        var random = SeededRandom(seed: seed)
        var report = Report()
        for word in words {
            for _ in 0..<trialsPerWord {
                let points = taps(for: word, noise: noise, slip: slip, random: &random)
                let candidates = decoder.decode(points.map(DecoderInput.point), keyFrames: frames)
                let typed = typedLetters(points)
                let budget = TypingEngine.correctionBudget(forTaps: points.count)
                let choice = candidates.first { $0.typingCost <= budget }?.word ?? typed
                report.record(word, typed: typed, result: candidates.map(\.word), chosen: choice)
            }
        }
        return report
    }

    static func describe(_ name: String, _ report: Report, limit: Int = 12) {
        print("\(name): top-1 \(String(format: "%.3f", report.rate1)), top-3 \(String(format: "%.3f", report.rate3)), chosen \(String(format: "%.3f", report.rateChosen)) over \(report.trials) trials; \(report.caseDuplicates) case-duplicate slots")
        for f in report.failures.prefix(verbose ? report.failures.count : limit) {
            print("   \(f.word) typed \(f.typed) → \(f.got.joined(separator: ", "))")
        }
    }

    struct Results {
        var centred: Report
        /// Less common words typed exactly on the key centres: are they left alone?
        var centredRare: Report
        var everyday: Report
        var sloppy: Report
        var verySloppy: Report
        var messages: Report
        var spread: Report
        var short: Report
        var dropped: Report
        var extra: Report
        var swapped: Report

        var all: [(String, Report)] {
            [("Centred taps", centred), ("Centred taps, ranks 2,000–30,000", centredRare), ("Everyday words σ 0.35 × 0.30", everyday), ("Everyday words σ 0.45 × 0.35", sloppy), ("Everyday words σ 0.60 × 0.45", verySloppy),
             ("Message words σ 0.40 × 0.30", messages), ("Frequency-spread words σ 0.40 × 0.30", spread),
             ("Short words σ 0.35 × 0.30", short), ("Dropped letter σ 0.30 × 0.25", dropped), ("Extra tap σ 0.30 × 0.25", extra), ("Swapped letters σ 0.30 × 0.25", swapped)]
        }
    }

    /// Every `step`th item, starting with the first.
    static func every<T>(_ step: Int, _ items: [T]) -> [T] {
        stride(from: 0, to: items.count, by: step).map { items[$0] }
    }

    /// Runs every word list. The thorough run (about 5,000 decodes) takes about a second in a
    /// release build; debug builds decode far more slowly, so they run a sample of each list
    /// (about 330 decodes). For the thorough run:
    /// `swift test -c release -Xswiftc -enable-testing --filter DecoderAccuracyTests`.
    static func runSuite(_ decoder: SpatialDecoder, dictionary: WordDictionary, thorough: Bool) -> Results {
        let slipWords = everydayWords.filter { keyLetters($0).count >= 4 }
        let step = thorough ? 1 : 8
        let trials = thorough ? 4 : 1
        func run(_ words: [String], _ noise: (Double, Double)?, slip: Slip = .none, trials: Int = 1, seed: UInt64) -> Report {
            evaluate(every(step, words), decoder: decoder, noise: noise, slip: slip, trialsPerWord: trials, seed: seed)
        }
        return Results(
            centred: run(unique(everydayWords + shortWords + messageWords), nil, seed: 1),
            centredRare: run(rankedPlainWords(dictionary, from: 2000, to: 30000, step: 70), nil, seed: 1),
            everyday: run(everydayWords, (0.35, 0.3), trials: trials, seed: 42),
            sloppy: run(everydayWords, (0.45, 0.35), trials: trials, seed: 43),
            verySloppy: run(everydayWords, (0.6, 0.45), trials: trials, seed: 49),
            messages: run(messageWords, (0.4, 0.3), trials: thorough ? 2 : 1, seed: 45),
            spread: run(spreadWords(dictionary), (0.4, 0.3), trials: thorough ? 2 : 1, seed: 46),
            short: evaluate(shortWords, decoder: decoder, noise: (0.35, 0.3), trialsPerWord: thorough ? 8 : 1, seed: 44),
            dropped: run(slipWords, (0.3, 0.25), slip: .dropLetter, seed: 47),
            extra: run(slipWords, (0.3, 0.25), slip: .extraTap, seed: 48),
            swapped: run(slipWords, (0.3, 0.25), slip: .swapLetters, seed: 50)
        )
    }

    // MARK: Tests

    @Test(.enabled(if: hasRealDictionary)) func realDictionaryAccuracy() throws {
        let dictionary = try #require(Self.realDictionary)
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        #if DEBUG
        let thorough = false
        #else
        let thorough = true
        #endif
        let suite = Self.runSuite(decoder, dictionary: dictionary, thorough: thorough)
        for (name, report) in suite.all { Self.describe(name + " (real en-NZ)", report) }

        // Floors sit a little below what the decoder scored when they were set (15/12/2026,
        // thorough run in brackets), so a change that makes it noticeably worse fails here.
        // The word the typing engine would choose may be the letters as typed where the best
        // guess is too far from the taps; that should cost at most about a point.
        func check(_ report: Report, _ name: String, top1: Double, top3: Double = 0) {
            #expect(report.rate1 >= top1, "\(name): top-1 \(report.rate1) is below \(top1)")
            #expect(report.rate3 >= top3, "\(name): top-3 \(report.rate3) is below \(top3)")
            #expect(report.rateChosen >= report.rate1 - 0.01, "\(name): chosen \(report.rateChosen) is more than a point below top-1 \(report.rate1)")
        }
        for (name, report) in suite.all {
            #expect(report.caseDuplicates == 0, "\(name): \(report.caseDuplicates) suggestions differ only in capitals")
        }
        if thorough {
            check(suite.centred, "centred", top1: 0.99, top3: 0.995)           // (0.996, 1.000)
            check(suite.centredRare, "centred rare", top1: 0.98)              // (1.000)
            check(suite.everyday, "everyday", top1: 0.965, top3: 0.99)        // (0.980, 0.999)
            check(suite.sloppy, "sloppy", top1: 0.95, top3: 0.99)             // (0.966, 0.998)
            check(suite.verySloppy, "very sloppy", top1: 0.90, top3: 0.965)   // (0.922, 0.980)
            check(suite.messages, "messages", top1: 0.955, top3: 0.99)        // (0.972, 0.998)
            check(suite.spread, "spread", top1: 0.94, top3: 0.99)             // (0.958, 1.000)
            check(suite.short, "short", top1: 0.94, top3: 0.98)               // (0.965, 1.000)
            check(suite.dropped, "dropped letter", top1: 0.47, top3: 0.78)    // (0.534, 0.833)
            check(suite.extra, "extra tap", top1: 0.87, top3: 0.98)           // (0.908, 0.994)
            check(suite.swapped, "swapped letters", top1: 0.89, top3: 0.98)   // (0.931, 0.994)
        } else {
            // Small samples, so the lists are pooled and the floors are looser.
            func pooled(_ reports: [Report]) -> Report {
                reports.reduce(into: Report()) { total, r in
                    total.trials += r.trials
                    total.top1 += r.top1
                    total.chosen += r.chosen
                    total.top3 += r.top3
                }
            }
            check(pooled([suite.centred, suite.centredRare]), "centred", top1: 0.96, top3: 0.99)
            check(pooled([suite.everyday, suite.sloppy, suite.verySloppy, suite.messages, suite.spread, suite.short]), "noisy", top1: 0.92, top3: 0.98)
            check(pooled([suite.dropped, suite.extra, suite.swapped]), "slips", top1: 0.75, top3: 0.93)
            check(suite.swapped, "swapped letters", top1: 0.8)
        }
    }

    // MARK: Two words run together

    /// The word-pair nudge the typing engine gives the second word of a split.
    static func pairScorer(_ model: BigramModel?) -> ((String, String) -> Double?)? {
        guard let model else { return nil }
        return { first, second in
            guard let p = model.score(of: second, after: first.lowercased()) else { return nil }
            guard p > 0 else { return 0 }
            return min(max(0, TypingEngine.contextWeight * log(p / TypingEngine.contextBaseline)), TypingEngine.maxContextBonus)
        }
    }

    /// The best reading of the taps as the typing engine ranks it: a single word, or two words
    /// run together when that scores better and the taps don't spell a word exactly.
    static func bestWithSplits(_ decoder: SpatialDecoder, _ points: [CGPoint], frames: [KeyFrame], pair: ((String, String) -> Double?)?) -> String? {
        let inputs = points.map(DecoderInput.point)
        let single = decoder.decode(inputs, keyFrames: frames)
        if let first = single.first, first.isExactMatch { return first.word }
        let mustBeat = single.first?.score ?? -.infinity
        let split = decoder.bestSplit(inputs, keyFrames: frames, spaceBar: spaceBar(in: frames), mustBeat: mustBeat, pairScore: pair, contextCeiling: pair == nil ? 0 : TypingEngine.maxContextBonus)
        return split?.word ?? single.first?.word
    }

    /// The space bar's key cap among `frames`, as the typing engine passes it to `bestSplit`.
    static func spaceBar(in frames: [KeyFrame]) -> CGRect? {
        frames.first { $0.key.kind == .space }?.frame
    }

    /// Words in the real dictionary made of two other common words ("into", "notebook").
    static func compounds(_ dictionary: WordDictionary, language: KeyboardLanguage, minimumFrequency: UInt8) -> [String] {
        var result: [String] = []
        for length in 4...12 {
            for entry in dictionary.entries(withKeyLength: length) where entry.flags.isEmpty && entry.display == entry.keyForm && entry.frequency >= minimumFrequency {
                let letters = Array(entry.keyForm)
                let isCompound = (1..<letters.count).contains { i in
                    let parts = [String(letters[..<i]), String(letters[i...])]
                    return parts.allSatisfy { part in
                        let common: UInt8 = part.count == 1 ? 200 : 100
                        return dictionary.entries(forKeyForm: part).contains { $0.flags.isEmpty && $0.frequency >= common }
                    }
                }
                if isCompound { result.append(entry.display) }
            }
        }
        return result
    }

    /// Run-together pairs from the everyday messages are split, and single words (including
    /// every common compound such as "into" or "notebook") are not, with the real dictionary
    /// and word pairs. Thorough in a release build, sampled in a debug one.
    @Test(.enabled(if: hasRealDictionary)) func runTogetherWordsWithTheRealDictionary() throws {
        let dictionary = try #require(Self.realDictionary)
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        let pair = Self.pairScorer(try? BigramModel(contentsOf: Self.repositoryRoot.appendingPathComponent("Assets/Bigrams/en-NZ.fkb")))
        // Debug builds decode far more slowly, so they take a small sample.
        #if DEBUG
        let step = 16
        let singleStep = 200
        let floors = (pairs: 0.72, slipped: 0.4)
        let compoundFrequency: UInt8 = 150
        #else
        let step = 1
        let singleStep = 1
        let floors = (pairs: 0.8, slipped: 0.38)
        let compoundFrequency: UInt8 = 90
        #endif
        var random = SeededRandom(seed: 7)
        let pairs: [(String, String)] = Self.messages.flatMap { message -> [(String, String)] in
            let words = message.split(separator: " ").map(String.init)
            return (1..<words.count).map { (words[$0 - 1], words[$0]) }
        }.filter { !$0.0.contains("'") && !$0.1.contains("'") && $0.0 == $0.0.lowercased() }

        var split = Report()
        for noise in [nil, (0.35, 0.3), (0.45, 0.35)] as [(Double, Double)?] {
            for (first, second) in Self.every(step, pairs) {
                let points = Self.taps(for: first + second, noise: noise.map { (x: $0.0, y: $0.1) }, random: &random)
                let best = Self.bestWithSplits(decoder, points, frames: Self.frames, pair: pair)
                split.record("\(first) \(second)", typed: Self.typedLetters(points), result: best.map { [$0.lowercased()] } ?? [])
            }
        }
        var splitWithSlip = Report()
        for (first, second) in Self.every(step, pairs) where first.count >= 3 {
            let points = Self.taps(for: first, noise: (0.3, 0.25), slip: .swapLetters, random: &random) + Self.taps(for: second, noise: (0.3, 0.25), random: &random)
            let best = Self.bestWithSplits(decoder, points, frames: Self.frames, pair: pair)
            splitWithSlip.record("\(first) \(second)", typed: Self.typedLetters(points), result: best.map { [$0.lowercased()] } ?? [])
        }

        // Single words: how many come out as two.
        let compounds = Self.compounds(dictionary, language: .enNZ, minimumFrequency: compoundFrequency)
        let singles = Self.unique(Self.everydayWords + Self.messageWords + Self.spreadWords(dictionary) + Self.rankedPlainWords(dictionary, from: 2000, to: 30000, step: 70))
        let slipWords = Self.everydayWords.filter { Self.keyLetters($0).count >= 4 }
        var wrongSplits: [String] = []
        var singleTrials = 0
        func checkSingles(_ words: [String], noise: (x: Double, y: Double)?, slip: Slip = .none) {
            for word in Self.every(singleStep, words) {
                let points = Self.taps(for: word, noise: noise, slip: slip, random: &random)
                singleTrials += 1
                if let best = Self.bestWithSplits(decoder, points, frames: Self.frames, pair: pair), best.contains(" ") {
                    wrongSplits.append("\(word) typed \(Self.typedLetters(points)) → \(best)")
                }
            }
        }
        checkSingles(compounds, noise: nil)
        checkSingles(compounds, noise: (0.35, 0.3))
        checkSingles(singles, noise: nil)
        checkSingles(singles, noise: (0.4, 0.3))
        checkSingles(slipWords, noise: (0.3, 0.25), slip: .dropLetter)
        checkSingles(slipWords, noise: (0.3, 0.25), slip: .extraTap)

        Self.describe("Two words run together (real en-NZ)", split)
        Self.describe("Two words run together, letters swapped in the first (real en-NZ)", splitWithSlip)
        print("Single words split in two (real en-NZ): \(wrongSplits.count) of \(singleTrials) (\(compounds.count) compounds)")
        for line in wrongSplits.prefix(Self.verbose ? wrongSplits.count : 12) { print("   \(line)") }

        // Floors a little below what this scored when they were set (16/12/2026, release build:
        // 0.842, 0.412, and 2 wrong splits of 12,330). Splits now need one word close to the taps
        // and the other close or long and near, so a swap in a three-letter first word ("cna"
        // in "cnayou") and two sloppy words no longer split; before that it was 0.895 and 0.861.
        #expect(split.rate1 >= floors.pairs, "run-together pairs: \(split.rate1)")
        #expect(splitWithSlip.rate1 >= floors.slipped, "run-together pairs with a slip: \(splitWithSlip.rate1)")
        #expect(Double(wrongSplits.count) <= Double(singleTrials) * 0.002 + 1, "\(wrongSplits.count) single words split")
    }

    /// Prints decode times with the real dictionaries, typing each word one tap at a time as the
    /// keyboard does. Only debug builds are checked against a limit, a loose one; the figures
    /// that matter come from a release build.
    @Test(.enabled(if: hasRealDictionary)) func decodeTimeWithTheRealDictionaries() throws {
        let samples: [KeyboardLanguage: [String]] = [
            .enNZ: ["the", "hello", "tomorrow", "because", "something", "everything", "probably", "unfortunately", "whanau"],
            .ruRU: ["и", "привет", "спасибо", "здравствуйте", "хорошо", "сегодня", "пожалуйста", "достопримечательность"],
        ]
        for (language, words) in samples.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let url = Self.repositoryRoot.appendingPathComponent("Assets/Dictionaries/\(language.rawValue).fkd")
            guard let dictionary = try? WordDictionary(contentsOf: url) else { continue }
            let start = Date()
            let decoder = SpatialDecoder(dictionary: dictionary, language: language)
            let setUp = Date().timeIntervalSince(start)
            let frames = LayoutGeometry.frames(for: LayoutProvider.layout(for: language, page: .letters), in: Self.keyboardSize)
            var random = SeededRandom(seed: 5)
            var total = 0.0
            var worst = 0.0
            var count = 0
            for word in words {
                let points: [CGPoint] = word.map { c in
                    let key = frames.first { if case .character(let s) = $0.key.kind { s == String(c) } else { false } }!
                    return CGPoint(x: key.centre.x + random.gaussian(sigma: Double(key.frame.width) * 0.35), y: key.centre.y + random.gaussian(sigma: Double(key.frame.height) * 0.3))
                }
                for prefixLength in 1...points.count {
                    let inputs = points.prefix(prefixLength).map(DecoderInput.point)
                    // Best of three, so other tests running alongside don't count.
                    var ms = Double.infinity
                    for _ in 0..<3 {
                        let t0 = DispatchTime.now().uptimeNanoseconds
                        _ = decoder.decode(inputs, keyFrames: frames)
                        ms = min(ms, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
                    }
                    total += ms
                    worst = max(worst, ms)
                    count += 1
                }
            }
            print("Real \(language.rawValue) (\(dictionary.wordCount) entries): set-up \(String(format: "%.0f", setUp * 1000)) ms, average decode \(String(format: "%.2f", total / Double(count))) ms, worst \(String(format: "%.2f", worst)) ms over \(count) decodes")

            // Words run together, as the typing engine decodes them on each tap: the single word,
            // then a split when the taps don't spell a word exactly.
            let runs: [KeyboardLanguage: [String]] = [
                .enNZ: ["thisisgreat", "helloworldagain", "seeyoutomorrow", "thanksheapsmate", "wherearewegoing", "cantwaittosee"],
                .ruRU: ["приветмир", "спасибобольшое", "доброеутро", "чтотыделаешь", "пожалуйстапозвони"],
            ]
            var splitTotal = 0.0
            var splitWorst = 0.0
            var splitCount = 0
            for run in runs[language] ?? [] {
                let points: [CGPoint] = run.map { c in
                    let key = frames.first { if case .character(let s) = $0.key.kind { s == String(c) } else { false } }!
                    return CGPoint(x: key.centre.x + random.gaussian(sigma: Double(key.frame.width) * 0.35), y: key.centre.y + random.gaussian(sigma: Double(key.frame.height) * 0.3))
                }
                for prefixLength in 1...points.count {
                    let inputs = points.prefix(prefixLength).map(DecoderInput.point)
                    // Best of three, so other tests running alongside don't count.
                    var ms = Double.infinity
                    for _ in 0..<3 {
                        let t0 = DispatchTime.now().uptimeNanoseconds
                        let single = decoder.decode(inputs, keyFrames: frames)
                        if let best = single.first, !best.isExactMatch {
                            _ = decoder.bestSplit(inputs, keyFrames: frames, spaceBar: Self.spaceBar(in: frames), mustBeat: best.score - TypingEngine.splitShowMargin, contextCeiling: 2 * TypingEngine.maxContextBonus)
                        }
                        ms = min(ms, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
                    }
                    splitTotal += ms
                    splitWorst = max(splitWorst, ms)
                    splitCount += 1
                }
            }
            print("Real \(language.rawValue) with splits: average decode \(String(format: "%.2f", splitTotal / Double(max(splitCount, 1)))) ms, worst \(String(format: "%.2f", splitWorst)) ms over \(splitCount) decodes of up to 17 taps")
            worst = max(worst, splitWorst)
            #if DEBUG
            #expect(worst < 1000, "\(language.rawValue): worst decode \(worst) ms (debug build)")
            #else
            #expect(worst < 10, "\(language.rawValue): worst decode \(worst) ms")
            #endif
        }
    }
}
