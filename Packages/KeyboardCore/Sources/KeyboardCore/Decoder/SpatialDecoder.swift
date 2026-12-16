import CoreGraphics
import Foundation

/// One input to the decoder: a tap position, or a letter typed exactly (from a long-press alternate).
public enum DecoderInput: Hashable, Sendable {
    case point(CGPoint)
    case letter(Character)
}

/// A word the decoder thinks the taps could mean.
public struct DecoderCandidate: Hashable, Sendable {
    /// The word as stored ("don't", "Māori"), before matching the case the user typed.
    public var word: String
    /// Higher is better. Only meaningful relative to other candidates from the same decode.
    public var score: Double
    /// Came from the user dictionary rather than the bundled one.
    public var isUserWord: Bool
    /// The word's letters are exactly the nearest keys to the taps.
    public var isExactMatch: Bool
    /// How far the taps are from the word, in the score's natural-log units: what the nearest
    /// keys score on these taps less what the word's letters score, including any extra-tap,
    /// missing-letter or swap cost. 0 when the word is exactly the nearest keys. Frequency,
    /// context and the user's boosts play no part, so corrections can be gated on it alone.
    public var typingCost: Double

    /// Two words typed without the space between them ("this is" for "thisis"). Words never
    /// contain spaces, so a space always marks a split.
    public var isSplit: Bool { word.contains(" ") }
    /// The words of a split, or the word itself.
    public var words: [String] { word.split(separator: " ").map(String.init) }
}

/// Tuning values for the spatial decoder.
public struct DecoderTuning: Hashable, Sendable {
    /// Horizontal spread of taps around a key centre, as a fraction of the key pitch.
    public var sigmaX: Double = 0.5
    /// Vertical spread of taps around a key centre, as a fraction of the row pitch. Rows are
    /// taller than keys are wide, but taps don't stray further up and down than sideways, so
    /// this is smaller than `sigmaX`.
    public var sigmaY: Double = 0.45
    /// Weight of word frequency. The frequency byte is already logarithmic, so this scales
    /// it to natural-log units: byte 255 contributes `frequencyWeight × 255`.
    public var frequencyWeight: Double = 0.035
    /// Bonus for a word whose letters are exactly the nearest keys to the taps.
    public var exactMatchBonus: Double = 1.5
    /// Cost of one extra tap that matches no letter.
    public var extraTapPenalty: Double = 5.0
    /// Cost of one letter that has no tap.
    public var missingLetterPenalty: Double = 4.0
    /// Cost of two neighbouring letters tapped in the wrong order ("teh" for "the").
    public var transpositionPenalty: Double = 3.0
    /// Part of the missing-letter penalty given back when the missed letter is one of a
    /// doubled pair ("helo" for "hello"), the most common way to drop a letter. Not given for
    /// a single tap, which would otherwise read as "dd", "mm" and the like.
    public var doubledLetterRefund: Double = 2.5
    /// Lowest score any single tap can contribute, so one wild tap can't rule a word out.
    public var floorPerTap: Double = -24
    /// Bonus for user-added words (in addition to a frequency of `userAddedFrequency`).
    public var userAddedFrequency: UInt8 = 200
    /// Learned words that are not in the dictionary need this many uses before they're offered,
    /// so junk typed twice isn't learned. A word the user keeps on purpose (undoing a correction
    /// or swiping back to the letters as typed) is given this many uses at once.
    public var learnedWordMinimumUses: Int = 3
    /// Cost of a word with capital letters (a name or an acronym such as "Dee" or "MIA") that
    /// the user hasn't used or added. "I" and its contractions, and New Zealand words such as
    /// "Māori", are exempt.
    public var capitalisedPenalty: Double = 1.0
    /// Cost of reading the taps as two words run together instead of one. Two words are each
    /// scored with their own frequency term, so this stands in for the second word's share of
    /// the corpus (about 10 in these units) plus the odds against a forgotten space.
    public var splitPenalty: Double = 14.0
    /// Words in a split must be at least this common (frequency byte), so taps that fit no word
    /// aren't explained by two rare ones.
    public var splitMinimumFrequency: UInt8 = 100
    /// One-letter words ("a", "I", "и", "в") in a split must be at least this common.
    public var splitOneLetterFrequency: UInt8 = 200
    /// Most candidates kept for each side of each split point.
    public var splitCandidatesPerSide: Int = 3
    /// A word in a split whose typing cost (see `DecoderCandidate.typingCost`) is at most this
    /// counts as spelt by the taps, as an exact one does. 1.0 is a tap a quarter of a key into
    /// the neighbouring key; 0 would let only words exactly the nearest keys count.
    public var splitCloseCost: Double = 1.0
    /// A word in a split that isn't close (`splitCloseCost`) must have at least this many
    /// letters, and the other word must be close.
    public var splitInexactMinimumLength: Int = 4
    /// The most typing cost a word in a split that isn't close may have: one neighbouring key
    /// or one pair of letters swapped.
    public var splitInexactMaximumCost: Double = 3.0
    /// Words this short in a split ("a", "I") must be close, and the pair must be one the
    /// word-pair model knows, so "ause" isn't "a use". Two-letter words are left out because the
    /// model keeps only a few likely words after each word, and lacks "to work" and "my phone".
    public var splitShortWordLength: Int = 1
    /// Cost of reading a tap between two words as a space that landed on the letter key above
    /// the space bar ("imcnot" for "I'm not"), on top of `splitPenalty` and of how far the tap is
    /// from the space bar (see `bestSplit`). Such a split also earns no `exactMatchBonus`, so it
    /// ranks below the same two words with nothing between them.
    public var splitSpaceTapPenalty: Double = 1.5
    /// A tap between two words may be read as a space only if it is over the space bar and
    /// scores at most this much less for the space bar than for its own key. A tap on the centre
    /// of a key in the row just above the space bar costs about 2.5, one nearer the space bar
    /// less; taps in the rows higher up cost far more.
    public var splitSpaceTapMaximumCost: Double = 3.0

    public init() {}
}

/// Scores dictionary words against tap positions.
///
/// Each tap gives every letter key a log-likelihood from a 2D Gaussian around the key's centre.
/// A word's score is the sum over its letters plus a frequency term and a boost for words the
/// user uses or added. Words with two neighbouring letters swapped, one letter shorter (one stray
/// tap) or one longer (one missed letter) are also considered, with a penalty. Names and acronyms
/// pay a small penalty, and forms that differ only in capitals are listed once.
///
/// Not thread-safe: use each decoder from one thread (the typing engine uses the main thread).
public final class SpatialDecoder {
    public let dictionary: WordDictionary
    public let language: KeyboardLanguage
    public var tuning: DecoderTuning {
        didSet {
            rebuildBaseScores()
            lastTaps = nil
        }
    }

    let alphabet: [Character]
    private let alphabetIndex: [Character: UInt8]
    /// Key indices of every entry, grouped by key length: entry `i` of length `n` starts at
    /// `blockStart[n] + (i - firstEntry[n]) * n`.
    private var keyIndices: [UInt8]
    private var blockStart: [Int]
    private var groupFirst: [Int]
    private var groupCount: [Int]
    /// Frequency term (plus user boost) per entry; `-infinity` for entries that can't be typed.
    private var baseScores: [Float]
    private var boostedEntries: [Int: Float] = [:]
    /// Entries that pay `capitalisedPenalty` (see `DecoderTuning`).
    private var capitalisedEntries: [Bool]
    private var blockedEntries: Set<Int> = []
    private var userOnlyWords: [UserWord] = []
    private var userRevision: Int = -1
    /// The tap table and nearest keys of the last decode, which `bestSplit` for the same taps
    /// uses again.
    private var lastTaps: (inputs: [DecoderInput], frames: [KeyFrame], table: [Float], nearest: [UInt8], model: KeyModel)?

    private struct UserWord {
        var word: String
        var keys: [UInt8]
        var base: Float
    }

    /// Prepares a decoder for `dictionary`. Cost grows with the dictionary size (a few tens of
    /// milliseconds for a large one), so build it once per language and keep it.
    public init(dictionary: WordDictionary, language: KeyboardLanguage, tuning: DecoderTuning = DecoderTuning()) {
        self.dictionary = dictionary
        self.language = language
        self.tuning = tuning
        alphabet = KeyForm.alphabet(for: language)
        var index: [Character: UInt8] = [:]
        for (i, c) in alphabet.enumerated() { index[c] = UInt8(i) }
        alphabetIndex = index

        // Lookup table from Unicode scalar to key index.
        let maxScalar = Int(alphabet.compactMap { $0.unicodeScalars.first?.value }.max() ?? 0)
        var scalarTable = [UInt8](repeating: 0xFF, count: maxScalar + 1)
        for (i, c) in alphabet.enumerated() {
            if let s = c.unicodeScalars.first { scalarTable[Int(s.value)] = UInt8(i) }
        }

        let maxLength = dictionary.maxKeyLength
        var blockStart = [Int](repeating: 0, count: maxLength + 2)
        var groupFirst = [Int](repeating: 0, count: maxLength + 1)
        var groupCount = [Int](repeating: 0, count: maxLength + 1)
        var total = 0
        for n in 0...maxLength {
            let range = dictionary.entryRange(forKeyLength: n)
            groupFirst[n] = range.lowerBound
            groupCount[n] = range.count
            blockStart[n] = total
            total += range.count * n
        }
        blockStart[maxLength + 1] = total

        var keys = [UInt8](repeating: 0, count: total)
        var base = [Float](repeating: -.infinity, count: dictionary.wordCount)
        keys.withUnsafeMutableBufferPointer { out in
            for n in 1...max(1, maxLength) where n <= maxLength {
                for i in 0..<groupCount[n] {
                    let entry = groupFirst[n] + i
                    let bytes = dictionary.keyBytes(at: entry)
                    var position = blockStart[n] + i * n
                    var written = 0
                    var valid = true
                    var utf8 = bytes.makeIterator()
                    var decoder = UTF8()
                    decoding: while true {
                        switch decoder.decode(&utf8) {
                        case .scalarValue(let scalar):
                            let v = Int(scalar.value)
                            guard written < n, v < scalarTable.count, scalarTable[v] != 0xFF else { valid = false; break decoding }
                            out[position] = scalarTable[v]
                            position += 1
                            written += 1
                        case .emptyInput:
                            break decoding
                        case .error:
                            valid = false
                            break decoding
                        }
                    }
                    if valid && written == n { base[entry] = 0 }
                }
            }
        }
        self.keyIndices = keys
        self.blockStart = blockStart
        self.groupFirst = groupFirst
        self.groupCount = groupCount
        self.baseScores = base

        var capitalised = [Bool](repeating: false, count: dictionary.wordCount)
        for i in 0..<dictionary.wordCount where base[i] != -.infinity {
            let flags = dictionary.flags(at: i)
            guard flags.contains(.hasCapitals), !flags.contains(.nzSpecific) else { continue }
            capitalised[i] = !Self.isFirstPersonI(dictionary.display(at: i))
        }
        capitalisedEntries = capitalised
        rebuildBaseScores()
    }

    /// "I", "I'm", "I'll" and the like: capitalised by grammar, not because they are names.
    static func isFirstPersonI(_ display: String) -> Bool {
        guard display.first == "I" else { return false }
        let rest = display.dropFirst()
        guard let next = rest.first else { return true }
        return (next == "'" || next == "\u{2019}") && rest == rest.lowercased()
    }

    /// Frequency term of an entry the user hasn't used or added.
    private func plainBase(_ entry: Int) -> Float {
        let frequency = Float(tuning.frequencyWeight) * Float(dictionary.frequency(at: entry))
        return capitalisedEntries[entry] ? frequency - Float(tuning.capitalisedPenalty) : frequency
    }

    /// Frequency term of a word the user has used or added: no capitalised penalty, plus the boost.
    private func boostedBase(_ entry: Int, boost: Float) -> Float {
        Float(tuning.frequencyWeight) * Float(dictionary.frequency(at: entry)) + boost
    }

    private func rebuildBaseScores() {
        for i in 0..<baseScores.count where baseScores[i] != -.infinity {
            baseScores[i] = boostedEntries[i].map { boostedBase(i, boost: $0) } ?? plainBase(i)
        }
    }

    // MARK: User dictionary

    /// Applies the user's words: boosts used and added words, hides blocked ones and makes
    /// added or often-used words suggestible even if the bundled dictionary lacks them.
    public func applyUserDictionary(_ snapshot: UserDictionary.Snapshot) {
        guard snapshot.revision != userRevision else { return }
        userRevision = snapshot.revision
        let weight = Float(tuning.frequencyWeight)

        // Undo the previous boosts.
        for (entry, _) in boostedEntries {
            baseScores[entry] = plainBase(entry)
        }
        boostedEntries = [:]
        blockedEntries = []
        userOnlyWords = []

        for (word, info) in snapshot.words {
            guard let key = KeyForm.make(word, language: language) else { continue }
            let lowered = word.lowercased()
            let matches = dictionary.entryIndices(forKeyForm: key).filter {
                dictionary.display(at: $0) == word || dictionary.display(at: $0).lowercased() == lowered
            }
            if info.blocked {
                blockedEntries.formUnion(matches)
                continue
            }
            if !matches.isEmpty {
                for entry in matches where baseScores[entry] != -.infinity {
                    let frequency = Float(dictionary.frequency(at: entry))
                    var b = cappedUseBoost(info.uses, frequency: frequency) + (info.added ? 1.5 : 0)
                    if info.added {
                        b = max(b, weight * Float(tuning.userAddedFrequency) - weight * frequency)
                    }
                    boostedEntries[entry] = b
                    baseScores[entry] = boostedBase(entry, boost: b)
                }
            } else if info.added || info.uses >= tuning.learnedWordMinimumUses {
                let keys = key.compactMap { alphabetIndex[$0] }
                guard keys.count == key.count else { continue }
                let frequency: Float = info.added ? Float(tuning.userAddedFrequency) : Float(110)
                let boost = cappedUseBoost(info.uses, frequency: frequency) + (info.added ? 1.5 : 0)
                userOnlyWords.append(UserWord(word: word, keys: keys, base: weight * frequency + boost))
            }
        }
        userOnlyWords.sort { $0.word < $1.word }
    }

    /// The boost for use, capped so use lifts a word's frequency term at most to that of an
    /// added word (`userAddedFrequency`). A rare word used often can then rival an added one, but
    /// a common word ("know") gains nothing, so a wrong correction that slipped through and was
    /// counted can't make itself likelier still.
    private func cappedUseBoost(_ uses: Int, frequency: Float) -> Float {
        let room = Float(tuning.frequencyWeight) * (Float(tuning.userAddedFrequency) - frequency)
        return min(Self.useBoost(uses), max(0, room))
    }

    static func useBoost(_ uses: Int) -> Float {
        guard uses > 0 else { return 0 }
        return min(Float(log2(Double(uses) + 1)) * 0.9, 4.0)
    }

    // MARK: Decoding

    /// Pitch and centres of the letter keys, taken from the current key frames.
    struct KeyModel {
        var centres: [CGPoint?]
        var sigmaX: Double
        var sigmaY: Double
    }

    func keyModel(for frames: [KeyFrame]) -> KeyModel {
        var centres = [CGPoint?](repeating: nil, count: alphabet.count)
        var rows: [Int: [CGFloat]] = [:]
        var rowY: [Int: CGFloat] = [:]
        for frame in frames where frame.key.isLetter {
            guard case .character(let c) = frame.key.kind, let ch = c.lowercased().first, let i = alphabetIndex[ch] else { continue }
            centres[Int(i)] = frame.centre
            rows[frame.row, default: []].append(frame.centre.x)
            rowY[frame.row] = frame.centre.y
        }
        var gaps: [CGFloat] = []
        for (_, xs) in rows {
            let sorted = xs.sorted()
            for i in 1..<max(1, sorted.count) { gaps.append(sorted[i] - sorted[i - 1]) }
        }
        gaps.sort()
        let pitchX = gaps.isEmpty ? 36 : gaps[gaps.count / 2]
        let ys = rowY.values.sorted()
        var rowGaps: [CGFloat] = []
        for i in 1..<max(1, ys.count) { rowGaps.append(ys[i] - ys[i - 1]) }
        rowGaps.sort()
        let pitchY = rowGaps.isEmpty ? pitchX * 1.4 : rowGaps[rowGaps.count / 2]
        return KeyModel(centres: centres, sigmaX: Double(pitchX) * tuning.sigmaX, sigmaY: Double(pitchY) * tuning.sigmaY)
    }

    /// The nearest letter key to each input, as key indices.
    func nearestKeys(_ inputs: [DecoderInput], model: KeyModel) -> [UInt8] {
        inputs.map { input in
            switch input {
            case .letter(let c):
                if let k = KeyForm.keyLetter(for: c, language: language), let i = alphabetIndex[k] { return i }
                return 0xFF
            case .point(let p):
                var best: UInt8 = 0xFF
                var bestDistance = Double.infinity
                for (i, centre) in model.centres.enumerated() {
                    guard let centre else { continue }
                    let dx = Double(p.x - centre.x) / model.sigmaX
                    let dy = Double(p.y - centre.y) / model.sigmaY
                    let d = dx * dx + dy * dy
                    if d < bestDistance { bestDistance = d; best = UInt8(i) }
                }
                return best
            }
        }
    }

    /// Ranked candidates for the taps, best first.
    /// - Parameters:
    ///   - inputs: one entry per typed letter, in order.
    ///   - keyFrames: the frames currently on screen; only letter keys are used.
    ///   - maxResults: how many candidates to return at most.
    ///   - contextScore: optional extra score for a word (as stored, for example "don't"), such
    ///     as how likely it is after the previous word, in the same natural-log units as the
    ///     rest of the score. Nil means no opinion. It is applied to the best few dozen candidates
    ///     by spatial score and frequency, which are then re-ranked; it can't pull in a word the
    ///     taps alone rank far lower.
    public func decode(_ inputs: [DecoderInput], keyFrames: [KeyFrame], maxResults: Int = 6, contextScore: ((String) -> Double?)? = nil) -> [DecoderCandidate] {
        let n = inputs.count
        guard n > 0, maxResults > 0 else { return [] }
        let a = alphabet.count
        let (table, nearest, _) = taps(inputs, keyFrames: keyFrames)
        // What the nearest keys score: no word can do better, and the gap is its typing cost.
        var bestTotal: Float = 0
        for t in 0..<n {
            var best = -Float.infinity
            for k in 0..<a { best = max(best, table[t * a + k]) }
            bestTotal += best
        }

        var top = TopK(capacity: contextScore == nil ? maxResults * 2 + 4 : maxResults * 4 + 12)

        table.withUnsafeBufferPointer { L in
            keyIndices.withUnsafeBufferPointer { keys in
                baseScores.withUnsafeBufferPointer { base in
                    // Exact length: one tap per letter, perhaps with two neighbouring letters swapped.
                    let swap = Float(tuning.transpositionPenalty)
                    scoreGroup(length: n, L: L, keys: keys, base: base, a: a, top: &top) { start, threshold in
                        n >= 2
                            ? Self.bestWithSwap(L: L, keys: keys, start: start, n: n, a: a, penalty: swap, threshold: threshold)
                            : L[Int(keys[start])] < threshold ? -.infinity : L[Int(keys[start])]
                    } exactCheck: { start in
                        for i in 0..<n where keys[start + i] != nearest[i] { return false }
                        return true
                    }

                    // One stray tap: the word has n - 1 letters.
                    if n >= 2 {
                        let m = n - 1
                        let penalty = Float(tuning.extraTapPenalty)
                        scoreGroup(length: m, L: L, keys: keys, base: base, a: a, top: &top) { start, threshold in
                            Self.bestSkippingTap(L: L, keys: keys, start: start, m: m, a: a, threshold: threshold + penalty) - penalty
                        } exactCheck: { _ in false }
                    }

                    // One missed letter: the word has n + 1 letters.
                    if n + 1 <= dictionary.maxKeyLength {
                        let m = n + 1
                        let penalty = Float(tuning.missingLetterPenalty)
                        let refund = n >= 2 ? Float(tuning.doubledLetterRefund) : 0
                        scoreGroup(length: m, L: L, keys: keys, base: base, a: a, top: &top) { start, threshold in
                            Self.bestSkippingLetter(L: L, keys: keys, start: start, n: n, a: a, doubledRefund: refund, threshold: threshold + penalty) - penalty
                        } exactCheck: { _ in false }
                    }
                }
            }
        }

        // User words that the bundled dictionary doesn't have.
        for user in userOnlyWords {
            let m = user.keys.count
            var s: Float
            if m == n {
                s = table.withUnsafeBufferPointer { L in
                    user.keys.withUnsafeBufferPointer { k in
                        n >= 2 ? Self.bestWithSwap(L: L, keys: k, start: 0, n: n, a: a, penalty: Float(tuning.transpositionPenalty)) : L[Int(k[0])]
                    }
                }
            } else if m == n - 1 {
                s = table.withUnsafeBufferPointer { L in
                    user.keys.withUnsafeBufferPointer { k in Self.bestSkippingTap(L: L, keys: k, start: 0, m: m, a: a) }
                } - Float(tuning.extraTapPenalty)
            } else if m == n + 1 {
                s = table.withUnsafeBufferPointer { L in
                    user.keys.withUnsafeBufferPointer { k in Self.bestSkippingLetter(L: L, keys: k, start: 0, n: n, a: a, doubledRefund: n >= 2 ? Float(tuning.doubledLetterRefund) : 0) }
                } - Float(tuning.missingLetterPenalty)
            } else {
                continue
            }
            let exact = m == n && user.keys == nearest
            let bonus = exact ? Float(tuning.exactMatchBonus) : 0
            top.insert(Scored(score: s + user.base + bonus, spatial: s, entry: -1, userWord: user.word, exact: exact))
        }

        // Resolve to words. Forms that differ only in capitals ("in", "In", "IN") are one word to
        // the user, since the engine matches the case they typed, so only the best is kept.
        var seen = Set<String>()
        var result: [DecoderCandidate] = []
        for item in top.sorted() {
            let word = item.userWord ?? dictionary.display(at: item.entry)
            guard seen.insert(word.lowercased()).inserted else { continue }
            var score = Double(item.score)
            if let bonus = contextScore?(word) { score += bonus }
            result.append(DecoderCandidate(
                word: word,
                score: score,
                isUserWord: item.entry < 0 || boostedEntries[item.entry] != nil,
                isExactMatch: item.exact,
                typingCost: item.exact ? 0 : max(0, Double(bestTotal - item.spatial))
            ))
            if contextScore == nil && result.count == maxResults { break }
        }
        if contextScore != nil {
            // Stable, so equal scores keep their spatial order.
            result = result.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element)
        }
        return Array(result.prefix(maxResults))
    }

    /// The tap table, nearest keys and key model for `inputs`, reused from the last call with
    /// the same taps and frames.
    private func taps(_ inputs: [DecoderInput], keyFrames: [KeyFrame]) -> (table: [Float], nearest: [UInt8], model: KeyModel) {
        if let last = lastTaps, last.inputs == inputs, last.frames == keyFrames { return (last.table, last.nearest, last.model) }
        let model = keyModel(for: keyFrames)
        let table = tapTable(inputs, model: model)
        let nearest = nearestKeys(inputs, model: model)
        lastTaps = (inputs, keyFrames, table, nearest, model)
        return (table, nearest, model)
    }

    /// Per-tap log-likelihood for every key: `L[t * a + k]`, where `a` is the alphabet size.
    func tapTable(_ inputs: [DecoderInput], model: KeyModel) -> [Float] {
        let a = alphabet.count
        let floor = Float(tuning.floorPerTap)
        var table = [Float](repeating: floor, count: inputs.count * a)
        for (t, input) in inputs.enumerated() {
            switch input {
            case .letter(let c):
                if let k = KeyForm.keyLetter(for: c, language: language), let i = alphabetIndex[k] {
                    table[t * a + Int(i)] = 0
                }
            case .point(let p):
                for k in 0..<a {
                    guard let centre = model.centres[k] else { continue }
                    let dx = Double(p.x - centre.x) / model.sigmaX
                    let dy = Double(p.y - centre.y) / model.sigmaY
                    table[t * a + k] = max(floor, Float(-0.5 * (dx * dx + dy * dy)))
                }
            }
        }
        return table
    }

    // MARK: Two words run together

    /// The best reading of the taps as two words typed without the space between them, if it
    /// scores above `mustBeat`; nil otherwise.
    ///
    /// Each split point divides the taps in two, and each side is matched against words of
    /// exactly its length (one pair of neighbouring letters may be swapped), as `decode` does.
    /// Only words at least `splitMinimumFrequency` common take part, and names, acronyms,
    /// offensive and blocked words never do. The pair scores the sum of both sides, one
    /// `exactMatchBonus` if both are exact, the context scores and less `splitPenalty`, so it is
    /// directly comparable with the scores `decode` gives for the same taps.
    ///
    /// Given the space bar's frame, one tap between the two words may also be read as the space,
    /// tapped a little high so it landed on a letter key above the space bar ("imcnot" → "I'm
    /// not"). Only a tap over the space bar, scoring at most `splitSpaceTapMaximumCost` less for
    /// it than for its own key, can be. The space bar scores such a tap as a key does, by its
    /// distance up from the bar's centre, so a tap at the bottom of a key counts for more than
    /// one at its centre. The pair then pays `splitSpaceTapPenalty` more, and earns no
    /// `exactMatchBonus`, so it ranks below the same words typed with nothing between them.
    ///
    /// A split must also look like a forgotten space rather than a typo, or it isn't returned:
    /// - at least one word is close to the taps (`splitCloseCost`), and the other is too or has
    ///   at least `splitInexactMinimumLength` letters and costs at most `splitInexactMaximumCost`
    ///   to type ("helloqorld" → "hello world", but not "humosvsr" → "bumps get" or
    ///   "intentioakcks" → "intentions cos"); shorter words must be close;
    /// - for a word of `splitShortWordLength` letters or fewer, the pair must be one the
    ///   word-pair model knows (`pairScore` isn't nil for it). Without a `pairScore` there is
    ///   nothing to check the pair against, and only closeness applies.
    ///
    /// - Parameters:
    ///   - spaceBar: the space bar's frame on screen, in the same coordinates as the taps. Nil
    ///     reads no tap as a space.
    ///   - mustBeat: only a split scoring above this is returned. Pass the best single word's
    ///     score less a margin; the higher it is, the less work is done.
    ///   - contextScore: as for `decode`, applied to the first word.
    ///   - pairScore: extra score for the second word after the first (both as stored): nil for
    ///     a pair the word-pair model doesn't know, 0 or more for one it does.
    ///   - contextCeiling: the most `contextScore` and `pairScore` can add together, used to
    ///     rule out split points early. Pass 0 without them.
    public func bestSplit(
        _ inputs: [DecoderInput],
        keyFrames: [KeyFrame],
        spaceBar: CGRect? = nil,
        mustBeat: Double,
        contextScore: ((String) -> Double?)? = nil,
        pairScore: ((String, String) -> Double?)? = nil,
        contextCeiling: Double = 0
    ) -> DecoderCandidate? {
        let n = inputs.count
        guard n >= 3 else { return nil }
        let a = alphabet.count
        let (table, nearest, model) = taps(inputs, keyFrames: keyFrames)

        // The best any letter could score for each tap, summed from the end: no word can score
        // more on those taps.
        var bestFrom = [Float](repeating: 0, count: n + 1)
        for t in stride(from: n - 1, through: 0, by: -1) {
            var best = -Float.infinity
            for k in 0..<a { best = max(best, table[t * a + k]) }
            bestFrom[t] = bestFrom[t + 1] + best
        }
        // The most a word's frequency term can be: the commonest word, plus the largest boost
        // for use (`useBoost`) and for being added.
        let maxBase = Float(tuning.frequencyWeight) * 255 + 4.0 + 1.5
        let bonus = Float(tuning.exactMatchBonus)

        var best: DecoderCandidate?
        var bestScore = Float(mustBeat)
        table.withUnsafeBufferPointer { L in
            keyIndices.withUnsafeBufferPointer { keys in
                baseScores.withUnsafeBufferPointer { base in
                    // Tries the first `k` taps as one word and the taps from `rightStart` on as
                    // another. `gap` is what any taps between them add to the score, and
                    // `exactAllowed` whether the pair may earn the exact-match bonus.
                    func consider(k: Int, rightStart: Int, gap: Float, exactAllowed: Bool) {
                        let m = n - rightStart
                        let pairBonus = exactAllowed ? bonus : 0
                        let needed = bestScore + Float(tuning.splitPenalty - contextCeiling) - pairBonus - gap
                        // The right side can add at most this, so the left must make up the rest.
                        let leftFloor = needed - (bestFrom[rightStart] + maxBase)
                        let left = scoreSegment(start: 0, length: k, floor: leftFloor, best: bestFrom[0] - bestFrom[k], L: L, keys: keys, base: base, a: a, nearest: nearest)
                        guard let topLeft = left.first else { return }
                        let rightFloor = needed - topLeft.score
                        let right = scoreSegment(start: rightStart, length: m, floor: rightFloor, best: bestFrom[rightStart], L: L, keys: keys, base: base, a: a, nearest: nearest)
                        guard !right.isEmpty else { return }
                        let short = min(k, m) <= tuning.splitShortWordLength
                        for l in left {
                            let first = dictionary.display(at: l.entry)
                            let firstContext = Float(contextScore?(first) ?? 0)
                            for r in right {
                                // One side at least must be close.
                                guard l.close || r.close else { continue }
                                let second = dictionary.display(at: r.entry)
                                let pair = pairScore?(first, second)
                                if short && pairScore != nil && pair == nil { continue }
                                let exact = exactAllowed && l.exact && r.exact
                                var score = l.score + r.score + gap - Float(tuning.splitPenalty) + firstContext
                                if exact { score += bonus }
                                if let pair { score += Float(pair) }
                                guard score > bestScore else { continue }
                                bestScore = score
                                best = DecoderCandidate(
                                    word: first + " " + second,
                                    score: Double(score),
                                    isUserWord: boostedEntries[l.entry] != nil && boostedEntries[r.entry] != nil,
                                    isExactMatch: exact,
                                    typingCost: max(0, Double(bestFrom[0] - l.spatial - r.spatial - gap))
                                )
                            }
                        }
                    }

                    for k in 1..<n {
                        consider(k: k, rightStart: k, gap: 0, exactAllowed: true)
                    }
                    // One tap between the words read as the space bar, after the plain splits
                    // so the best of those prunes these.
                    if let spaceBar {
                        for t in 1..<(n - 1) {
                            guard case .point(let p) = inputs[t], p.x >= spaceBar.minX, p.x <= spaceBar.maxX else { continue }
                            let dy = Double(p.y - spaceBar.midY) / model.sigmaY
                            let asSpace = max(Float(tuning.floorPerTap), Float(-0.5 * dy * dy))
                            let ownKey = bestFrom[t] - bestFrom[t + 1]
                            guard ownKey - asSpace <= Float(tuning.splitSpaceTapMaximumCost) else { continue }
                            consider(k: t, rightStart: t + 1, gap: asSpace - Float(tuning.splitSpaceTapPenalty), exactAllowed: false)
                        }
                    }
                }
            }
        }
        return best
    }

    /// The best few common words for taps `start..<start + length`, scoring above `floor`
    /// (spatial score plus frequency term, without the exact-match bonus), best first. `best`
    /// is what the nearest keys score on these taps. Only words close to the taps, and longer
    /// ones within `splitInexactMaximumCost` of them, are returned (see `bestSplit`).
    private func scoreSegment(
        start t0: Int,
        length m: Int,
        floor: Float,
        best: Float,
        L: UnsafeBufferPointer<Float>,
        keys: UnsafeBufferPointer<UInt8>,
        base: UnsafeBufferPointer<Float>,
        a: Int,
        nearest: [UInt8]
    ) -> [Scored] {
        guard m >= 1, m < groupCount.count else { return [] }
        let minimum = m == 1 ? max(tuning.splitMinimumFrequency, tuning.splitOneLetterFrequency) : tuning.splitMinimumFrequency
        let segment = UnsafeBufferPointer(rebasing: L[(t0 * a)...])
        let swap = Float(tuning.transpositionPenalty)
        // An exact word scores `best`. A close one falls short of it by at most `splitCloseCost`,
        // and a long one that isn't close by at most `splitInexactMaximumCost`.
        let closeCost = Float(tuning.splitCloseCost)
        let inexactAllowed = m >= tuning.splitInexactMinimumLength
        let lowest = best - (inexactAllowed ? max(closeCost, Float(tuning.splitInexactMaximumCost)) : closeCost) - 0.001
        var top = TopK(capacity: max(1, tuning.splitCandidatesPerSide))
        let first = groupFirst[m]
        let block = blockStart[m]
        for i in 0..<groupCount[m] {
            let entry = first + i
            // Entries of one length are stored most frequent first.
            if dictionary.frequency(at: entry) < minimum { break }
            let b = base[entry]
            if b == -.infinity || capitalisedEntries[entry] { continue }
            let threshold = max(max(floor, top.threshold) - b, lowest)
            let start = block + i * m
            let s = m >= 2
                ? Self.bestWithSwap(L: segment, keys: keys, start: start, n: m, a: a, penalty: swap, threshold: threshold)
                : segment[Int(keys[start])]
            guard s != -.infinity, s >= lowest, s + b > max(floor, top.threshold) else { continue }
            let flags = dictionary.flags(at: entry)
            if flags.contains(.offensive) || blockedEntries.contains(entry) { continue }
            var exact = true
            for j in 0..<m where keys[start + j] != nearest[t0 + j] { exact = false; break }
            let cost = best - s
            let close = exact || cost <= closeCost
            if !close && !(inexactAllowed && cost <= Float(tuning.splitInexactMaximumCost)) { continue }
            top.insert(Scored(score: s + b, spatial: s, entry: entry, userWord: nil, exact: exact, close: close))
        }
        // Forms that differ only in capitals are one word to the user; keep the best.
        var seen = Set<String>()
        return top.sorted().filter { seen.insert(dictionary.display(at: $0.entry).lowercased()).inserted }
    }

    private func scoreGroup(
        length m: Int,
        L: UnsafeBufferPointer<Float>,
        keys: UnsafeBufferPointer<UInt8>,
        base: UnsafeBufferPointer<Float>,
        a: Int,
        top: inout TopK,
        score: (_ start: Int, _ threshold: Float) -> Float,
        exactCheck: (_ start: Int) -> Bool
    ) {
        guard m >= 1, m < groupCount.count else { return }
        let first = groupFirst[m]
        let count = groupCount[m]
        let block = blockStart[m]
        for i in 0..<count {
            let entry = first + i
            let b = base[entry]
            if b == -.infinity { continue }
            let threshold = top.threshold - b
            let s = score(block + i * m, threshold)
            if s == -.infinity { continue }
            let total = s + b
            guard total > top.threshold else { continue }
            if blockedEntries.contains(entry) { continue }
            let exact = exactCheck(block + i * m)
            if dictionary.flags(at: entry).contains(.offensive) && !exact { continue }
            top.insert(Scored(score: exact ? total + Float(tuning.exactMatchBonus) : total, spatial: s, entry: entry, userWord: nil, exact: exact))
        }
    }

    /// One tap per letter, or the same with one pair of neighbouring letters tapped in the
    /// wrong order (at a cost of `penalty`). Returns `-infinity` as soon as the score can no
    /// longer beat `threshold`.
    @inline(__always)
    static func bestWithSwap(L: UnsafeBufferPointer<Float>, keys: UnsafeBufferPointer<UInt8>, start: Int, n: Int, a: Int, penalty: Float, threshold: Float = -.infinity) -> Float {
        // g: letters so far in order. h: one swap already made. previous: g one letter back.
        var previous: Float = 0
        var g: Float = L[Int(keys[start])]
        var h: Float = -.infinity
        for i in 1..<n {
            let k = Int(keys[start + i])
            let before = Int(keys[start + i - 1])
            var swapped: Float = -.infinity
            if k != before {
                swapped = previous + L[(i - 1) * a + k] + L[i * a + before] - penalty
            }
            h = max(h + L[i * a + k], swapped)
            previous = g
            g += L[i * a + k]
            // A swap still to come could start from `previous`.
            if max(g, h, previous - penalty) < threshold { return -.infinity }
        }
        return max(g, h)
    }

    /// Best alignment of `m + 1` taps to `m` letters, skipping one tap. Returns `-infinity`
    /// as soon as the score can no longer beat `threshold`.
    @inline(__always)
    static func bestSkippingTap(L: UnsafeBufferPointer<Float>, keys: UnsafeBufferPointer<UInt8>, start: Int, m: Int, a: Int, threshold: Float = -.infinity) -> Float {
        // f0: no tap skipped yet (letter j uses tap j). f1: one tap skipped (letter j uses tap j + 1).
        var f0: Float = 0
        var f1: Float = -.infinity
        for j in 0..<m {
            let k = Int(keys[start + j])
            let next1 = max(f1, f0) + L[(j + 1) * a + k]
            f0 += L[j * a + k]
            f1 = next1
            if max(f0, f1) < threshold { return -.infinity }
        }
        // Skipping the last tap leaves f0 as is.
        return max(f0, f1)
    }

    /// Best alignment of `n` taps to `n + 1` letters, leaving one letter without a tap.
    /// Skipping the second letter of a doubled pair earns `doubledRefund`.
    @inline(__always)
    static func bestSkippingLetter(L: UnsafeBufferPointer<Float>, keys: UnsafeBufferPointer<UInt8>, start: Int, n: Int, a: Int, doubledRefund: Float = 0, threshold: Float = -.infinity) -> Float {
        // f0: no letter skipped (letter j uses tap j). f1: one letter skipped (letter j uses tap j - 1).
        // The refund can still be earned later, so prune against the threshold less the refund.
        let threshold = threshold - doubledRefund
        var f0: Float = 0
        var f1: Float = -.infinity
        for j in 0...n {
            let k = Int(keys[start + j])
            let doubled = j >= 1 && keys[start + j] == keys[start + j - 1]
            let skipHere = doubled ? f0 + doubledRefund : f0
            let shifted = j >= 1 ? f1 + L[(j - 1) * a + k] : -.infinity
            f1 = max(shifted, skipHere)
            f0 = j < n ? f0 + L[j * a + k] : -.infinity
            if max(f0, f1) < threshold { return -.infinity }
        }
        return f1
    }
}

private struct Scored {
    var score: Float
    /// The spatial part of `score`, less any extra-tap, missing-letter or swap cost.
    var spatial: Float
    var entry: Int
    var userWord: String?
    var exact: Bool
    /// Exact, or nearly: see `DecoderTuning.splitCloseCost`. Used only for splits.
    var close = false
}

/// Keeps the best few scores seen so far.
private struct TopK {
    let capacity: Int
    private var items: [Scored] = []

    init(capacity: Int) {
        self.capacity = capacity
        items.reserveCapacity(capacity + 1)
    }

    /// Scores at or below this can't get in.
    var threshold: Float { items.count < capacity ? -.infinity : items[items.count - 1].score }

    mutating func insert(_ item: Scored) {
        guard item.score > threshold else { return }
        var position = items.count
        while position > 0 && items[position - 1].score < item.score { position -= 1 }
        items.insert(item, at: position)
        if items.count > capacity { items.removeLast() }
    }

    func sorted() -> [Scored] { items }
}
