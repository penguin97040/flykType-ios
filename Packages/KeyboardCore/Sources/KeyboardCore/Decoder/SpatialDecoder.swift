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
}

/// Tuning values for the spatial decoder.
public struct DecoderTuning: Hashable, Sendable {
    /// Horizontal spread of taps around a key centre, as a fraction of the key pitch.
    public var sigmaX: Double = 0.5
    /// Vertical spread of taps around a key centre, as a fraction of the row pitch.
    public var sigmaY: Double = 0.55
    /// Weight of word frequency. The frequency byte is already logarithmic, so this scales
    /// it to natural-log units: byte 255 contributes `frequencyWeight × 255`.
    public var frequencyWeight: Double = 0.035
    /// Bonus for a word whose letters are exactly the nearest keys to the taps.
    public var exactMatchBonus: Double = 1.5
    /// Cost of one extra tap that matches no letter.
    public var extraTapPenalty: Double = 5.0
    /// Cost of one letter that has no tap.
    public var missingLetterPenalty: Double = 5.5
    /// Part of the missing-letter penalty given back when the missed letter is one of a
    /// doubled pair ("helo" for "hello"), the most common way to drop a letter.
    public var doubledLetterRefund: Double = 4.0
    /// Lowest score any single tap can contribute, so one wild tap can't rule a word out.
    public var floorPerTap: Double = -24
    /// Bonus for user-added words (in addition to a frequency of `userAddedFrequency`).
    public var userAddedFrequency: UInt8 = 200
    /// Learned words that are not in the dictionary need this many uses before they're offered.
    public var learnedWordMinimumUses: Int = 2

    public init() {}
}

/// Scores dictionary words against tap positions.
///
/// Each tap gives every letter key a log-likelihood from a 2D Gaussian around the key's centre.
/// A word's score is the sum over its letters plus a frequency term and a boost for words the
/// user uses or added. Words one letter shorter (one stray tap) or one longer (one missed letter)
/// are also considered, with a penalty.
///
/// Not thread-safe: use each decoder from one thread (the typing engine uses the main thread).
public final class SpatialDecoder {
    public let dictionary: WordDictionary
    public let language: KeyboardLanguage
    public var tuning: DecoderTuning {
        didSet { rebuildBaseScores() }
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
    private var blockedEntries: Set<Int> = []
    private var userOnlyWords: [UserWord] = []
    private var userRevision: Int = -1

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
        rebuildBaseScores()
    }

    private func rebuildBaseScores() {
        let weight = Float(tuning.frequencyWeight)
        for i in 0..<baseScores.count where baseScores[i] != -.infinity {
            baseScores[i] = weight * Float(dictionary.frequency(at: i)) + (boostedEntries[i] ?? 0)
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
            baseScores[entry] = weight * Float(dictionary.frequency(at: entry))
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
            let boost = Self.useBoost(info.uses) + (info.added ? 1.5 : 0)
            if !matches.isEmpty {
                for entry in matches where baseScores[entry] != -.infinity {
                    var b = boost
                    if info.added {
                        b = max(b, weight * Float(tuning.userAddedFrequency) - weight * Float(dictionary.frequency(at: entry)))
                    }
                    boostedEntries[entry] = b
                    baseScores[entry] = weight * Float(dictionary.frequency(at: entry)) + b
                }
            } else if info.added || info.uses >= tuning.learnedWordMinimumUses {
                let keys = key.compactMap { alphabetIndex[$0] }
                guard keys.count == key.count else { continue }
                let frequency: Float = info.added ? Float(tuning.userAddedFrequency) : Float(110)
                userOnlyWords.append(UserWord(word: word, keys: keys, base: weight * frequency + boost))
            }
        }
        userOnlyWords.sort { $0.word < $1.word }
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
    public func decode(_ inputs: [DecoderInput], keyFrames: [KeyFrame], maxResults: Int = 6) -> [DecoderCandidate] {
        let n = inputs.count
        guard n > 0, maxResults > 0 else { return [] }
        let model = keyModel(for: keyFrames)
        let a = alphabet.count
        let floor = Float(tuning.floorPerTap)

        // Per-tap log-likelihood for every key: L[t * a + k].
        var table = [Float](repeating: floor, count: n * a)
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
        let nearest = nearestKeys(inputs, model: model)

        var top = TopK(capacity: maxResults * 2 + 4)

        table.withUnsafeBufferPointer { L in
            keyIndices.withUnsafeBufferPointer { keys in
                baseScores.withUnsafeBufferPointer { base in
                    // Exact length: one tap per letter.
                    scoreGroup(length: n, L: L, keys: keys, base: base, a: a, top: &top) { start, threshold in
                        var s: Float = 0
                        for i in 0..<n {
                            s += L[i * a + Int(keys[start + i])]
                            if s < threshold { return -.infinity }
                        }
                        return s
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
                        let refund = Float(tuning.doubledLetterRefund)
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
                s = 0
                for i in 0..<n { s += table[i * a + Int(user.keys[i])] }
            } else if m == n - 1 {
                s = table.withUnsafeBufferPointer { L in
                    user.keys.withUnsafeBufferPointer { k in Self.bestSkippingTap(L: L, keys: k, start: 0, m: m, a: a) }
                } - Float(tuning.extraTapPenalty)
            } else if m == n + 1 {
                s = table.withUnsafeBufferPointer { L in
                    user.keys.withUnsafeBufferPointer { k in Self.bestSkippingLetter(L: L, keys: k, start: 0, n: n, a: a, doubledRefund: Float(tuning.doubledLetterRefund)) }
                } - Float(tuning.missingLetterPenalty)
            } else {
                continue
            }
            let exact = m == n && user.keys == nearest
            let bonus = exact ? Float(tuning.exactMatchBonus) : 0
            top.insert(Scored(score: s + user.base + bonus, entry: -1, userWord: user.word, exact: exact))
        }

        // Resolve to words, dropping duplicates (same display form) and keeping the best score.
        var seen = Set<String>()
        var result: [DecoderCandidate] = []
        for item in top.sorted() {
            let word = item.userWord ?? dictionary.display(at: item.entry)
            guard seen.insert(word).inserted else { continue }
            result.append(DecoderCandidate(word: word, score: Double(item.score), isUserWord: item.entry < 0 || boostedEntries[item.entry] != nil, isExactMatch: item.exact))
            if result.count == maxResults { break }
        }
        return result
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
            top.insert(Scored(score: exact ? total + Float(tuning.exactMatchBonus) : total, entry: entry, userWord: nil, exact: exact))
        }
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
    var entry: Int
    var userWord: String?
    var exact: Bool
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
