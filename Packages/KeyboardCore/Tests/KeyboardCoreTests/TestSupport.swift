import CoreGraphics
import Foundation
@testable import KeyboardCore

/// Deterministic random numbers (SplitMix64) so noisy-tap tests give the same result every run.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Normally distributed value (Box–Muller).
    mutating func gaussian(sigma: Double) -> Double {
        let u1 = max(Double.random(in: 0..<1, using: &self), 1e-12)
        let u2 = Double.random(in: 0..<1, using: &self)
        return sigma * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

enum Fixtures {
    /// iPhone 16 Pro and iPhone 17/18 Pro Max portrait widths, with a typical keyboard height.
    static let proSize = CGSize(width: 402, height: 216)
    static let proMaxSize = CGSize(width: 440, height: 226)

    /// Common English words, most frequent first, with some New Zealand words and names.
    static let englishWords: [String] = """
    the be to of and a in that have I it for not on with he as you do at this but his by from they we say her she or an will my one all would there their what so up out if about who get which go me when make can like time no just him know take people into year your good some could them see other than then now look only come its over think also back after use two how our work first well way even new want because any these give day most us is was are been has had were said did getting made went thing things next hello help here where why yes kia ora aroha whānau Māori kai Aotearoa Auckland Wellington Christchurch Tauranga Dunedin Hamilton Zealand jandals togs bach dairy chilly bin sweet tramping tramp heaps keen mate cheers awesome don't can't it's I'm you're that's isn't won't didn't doesn't love home house water coffee morning tonight tomorrow today yesterday week weekend friend family school phone message text keyboard type typing word words letter quick brown fox jumps lazy dog great little big long small right left down number place world life hand part child eye woman man case point government company problem fact really very still never always something nothing everything someone question answer night dinner lunch breakfast beach weather rain sun car bus train walk run play game music movie book read write open close start stop wait call talk speak tell ask feel try leave put mean keep let begin seem show hear turn move live believe bring happen sit stand lose pay meet include continue set learn change lead understand watch follow create spend grow offer remember consider appear buy serve die send build stay fall cut reach kill raise pass sell decide return explain hope develop carry break receive agree support hit produce eat cover catch draw choose
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Common Russian words, most frequent first, including words with ё and ъ.
    static let russianWords: [String] = """
    и в не на я быть он с что а по это она этот к но они мы как из у который то за свой что весь год от так о для ты же все тот мочь вы человек такой его сказать только или ещё бы себя один как уже до время если сам когда другой вот говорить наш мой знать стать при чтобы дело жизнь кто первый очень два день её новый рука даже во со раз где там под можно ну какой после их работа без самый потом надо хотеть ли слово идти большой должен место иметь ничто сейчас тут лицо каждый друг нет теперь ни глаз тоже тогда видеть вопрос через да здесь дом да потому сторона какой-то думать сделать страна жить чем мир об последний случай голова более делать что-то смотреть ребёнок просто конечно сила российский конец перед несколько вид система всегда работать между три деньги город ведь привет спасибо пожалуйста хорошо сегодня завтра вчера утро вечер ночь Москва Россия ёлка объявление подъезд съесть всё учиться школа книга писать читать погода дождь солнце машина телефон сообщение клавиатура слова буква быстро медленно люблю любовь семья мама папа брат сестра кошка собака улица магазин еда вода чай кофе завтрак обед ужин
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static func words(for language: KeyboardLanguage) -> [String] {
        language == .enNZ ? englishWords : russianWords
    }

    /// Frequencies on the dictionary file's scale, `255 × log(count) / log(maxCount)`, for a
    /// Zipf-distributed corpus of about a billion words (count ∝ 1 / rank).
    static func frequency(rank: Int) -> UInt8 {
        let maxCount = 1e9
        let count = maxCount / Double(rank + 1)
        return UInt8(max(1, min(255, (255 * log(count) / log(maxCount)).rounded())))
    }

    static func dictionaryWords(for language: KeyboardLanguage, extra: [DictionaryWriter.Word] = []) -> [DictionaryWriter.Word] {
        var seen = Set<String>()
        var result: [DictionaryWriter.Word] = []
        for (rank, word) in words(for: language).enumerated() where seen.insert(word).inserted {
            result.append(DictionaryWriter.Word(word, frequency: frequency(rank: rank)))
        }
        return result + extra
    }

    static func dictionary(_ language: KeyboardLanguage, extra: [DictionaryWriter.Word] = []) -> WordDictionary {
        try! WordDictionary(data: DictionaryWriter.makeData(words: dictionaryWords(for: language, extra: extra), language: language))
    }

    static func frames(_ language: KeyboardLanguage, size: CGSize = proSize, page: KeyboardPage = .letters) -> [KeyFrame] {
        LayoutGeometry.frames(for: LayoutProvider.layout(for: language, page: page), in: size)
    }

    static func centre(of letter: Character, in frames: [KeyFrame]) -> CGPoint? {
        frames.first { frame in
            if case .character(let c) = frame.key.kind { return c == String(letter).lowercased() }
            return false
        }?.centre
    }

    /// A path nothing can be written under: it is an ordinary file, so no folder can be made there.
    static func unwritableFolder() -> URL {
        let url = temporaryFolder().appendingPathComponent("not-a-folder")
        try? Data("x".utf8).write(to: url)
        return url
    }

        static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeyboardCoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Like a real text document proxy: no after-context (nil) when the cursor is at the end.
@MainActor final class NilAtEndDocument: TextDocument {
    let inner: InMemoryTextDocument
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { inner.documentContextBeforeInput }
    var documentContextAfterInput: String? { inner.after.isEmpty ? nil : inner.after }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { inner.adjustTextPosition(byCharacterOffset: offset) }
}

/// Like the text document proxy in some hosts: no before-context (nil) at the start of the text,
/// and no after-context (nil) at the end.
@MainActor final class NilAtStartDocument: TextDocument {
    let inner: any TextDocument
    init(_ inner: any TextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { inner.documentContextBeforeInput.flatMap { $0.isEmpty ? nil : $0 } }
    var documentContextAfterInput: String? { inner.documentContextAfterInput.flatMap { $0.isEmpty ? nil : $0 } }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { inner.adjustTextPosition(byCharacterOffset: offset) }
}

/// Like the text document proxy in some hosts (Apple Notes, it seems): the context before the
/// cursor goes back only to the start of the sentence the cursor is in (so straight after
/// "word. " it is empty), and there is no after-context (nil) at the end of the text.
@MainActor final class SentenceContextDocument: TextDocument {
    let inner: InMemoryTextDocument
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? {
        let before = Array(inner.before)
        var start = 0
        for i in before.indices.dropLast() where ".!?".contains(before[i]) && before[i + 1].isWhitespace {
            start = i + 2
        }
        for i in before.indices where before[i].isNewline { start = max(start, i + 1) }
        return String(before[start...])
    }
    var documentContextAfterInput: String? { inner.after.isEmpty ? nil : inner.after }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { inner.adjustTextPosition(byCharacterOffset: offset) }
}

extension KeyboardSettings {
    /// The older full stop: kept inside a word, with no space, until the token ends.
    static var noSpaceAfterFullStop: KeyboardSettings {
        var settings = KeyboardSettings()
        settings.spaceAfterFullStop = false
        return settings
    }
}

/// Dictionaries for tests: fixture word lists and user dictionaries in a temporary folder.
@MainActor
final class FixtureResources: LanguageResourceProvider {
    let folder: URL
    var dictionaries: [KeyboardLanguage: WordDictionary]
    private var users: [KeyboardLanguage: UserDictionary] = [:]
    private(set) var dictionaryRequests: [KeyboardLanguage] = []
    /// Like the keyboard without Full Access: user dictionaries live only in memory.
    let inMemory: Bool

    init(extra: [KeyboardLanguage: [DictionaryWriter.Word]] = [:], folder: URL? = nil, inMemory: Bool = false) {
        self.inMemory = inMemory
        self.folder = folder ?? Fixtures.temporaryFolder()
        dictionaries = [
            .enNZ: Fixtures.dictionary(.enNZ, extra: extra[.enNZ] ?? []),
            .ruRU: Fixtures.dictionary(.ruRU, extra: extra[.ruRU] ?? []),
        ]
    }

    func dictionary(for language: KeyboardLanguage) -> WordDictionary? {
        dictionaryRequests.append(language)
        return dictionaries[language]
    }

    func userDictionary(for language: KeyboardLanguage) -> UserDictionary? {
        if let existing = users[language] { return existing }
        let user = inMemory ? UserDictionary(inMemoryFor: language) : UserDictionary(folder: folder, language: language)
        users[language] = user
        return user
    }

    var loadedUserDictionaries: [UserDictionary] { Array(users.values) }

    /// Word pairs for predictions; none unless a test sets them.
    var nextWordModels: [KeyboardLanguage: BigramModel] = [:]

    func nextWordModel(for language: KeyboardLanguage) -> BigramModel? { nextWordModels[language] }
}

/// A clock that moves on by `step` seconds every time it's read, so taps are never accidentally
/// "double" unless a test asks for it.
final class TestClock: @unchecked Sendable {
    var now: TimeInterval = 1000
    var step: TimeInterval = 1
    func read() -> TimeInterval {
        now += step
        return now
    }
}

/// An engine wired to an in-memory document, with helpers to type text by tapping key centres.
@MainActor
final class EngineHarness {
    let resources: FixtureResources
    let document: InMemoryTextDocument
    let engine: TypingEngine
    let clock = TestClock()
    var notices: [TypingNotice] = []
    var feedback: [TypingFeedback] = []
    var size: CGSize

    init(text: String = "", traits: TextFieldTraits = TextFieldTraits(), settings: KeyboardSettings = KeyboardSettings(), language: KeyboardLanguage = .enNZ, size: CGSize = Fixtures.proSize, resources: FixtureResources? = nil) {
        self.resources = resources ?? FixtureResources()
        self.size = size
        var settings = settings
        settings.currentLanguage = language
        document = InMemoryTextDocument(text, traits: traits)
        let clock = self.clock
        engine = TypingEngine(resources: self.resources, settings: settings, clock: { clock.read() })
        engine.updateLayout(frames: Fixtures.frames(language, size: size))
        engine.setDocument(document)
        engine.onStateChange = { [weak self] state in
            if let notice = state.notice { self?.notices.append(notice) }
        }
        engine.onFeedback = { [weak self] in self?.feedback.append($0) }
    }

    var text: String { document.text }
    var state: TypingState { engine.state }

    func useLanguage(_ language: KeyboardLanguage) {
        engine.setLanguage(language)
        engine.updateLayout(frames: Fixtures.frames(language, size: size))
    }

    /// Types `text`: letters are tapped at their key centres (with shift for capitals that
    /// aren't already shifted), a space taps the space bar, anything else uses its key.
    /// With `matchCase` off, letters are tapped without touching shift (as a user who doesn't
    /// notice the automatic capital would).
    func type(_ text: String, matchCase: Bool = true) {
        let frames = Fixtures.frames(engine.language, size: size)
        for c in text {
            if c == " " {
                engine.space()
            } else if c == "\n" {
                engine.returnKey()
            } else if c.isLetter, let point = Fixtures.centre(of: c, in: frames) {
                if matchCase {
                    let wantsCapital = c.isUppercase
                    if wantsCapital && engine.shift == .off { engine.shiftTapped() }
                    if !wantsCapital && engine.shift == .on { engine.shiftTapped() }
                }
                engine.tapLetter(at: point)
            } else if c.isLetter {
                engine.insertAlternate(String(c))
            } else {
                engine.insertCharacter(String(c))
            }
        }
    }

    /// Like `type`, but tells the engine the text changed after every key, as the host app does
    /// (its `textDidChange` and `selectionDidChange`).
    func typeNotifying(_ text: String, matchCase: Bool = true) {
        for c in text {
            type(String(c), matchCase: matchCase)
            engine.documentDidChange()
        }
    }

    /// Backspace, then the host's notification that the text changed.
    func backspaceNotifying() {
        engine.backspace()
        engine.documentDidChange()
    }

    /// Types an address as a user would with a space after a full stop: wherever a full stop
    /// brings an automatic space, backspace takes it away again.
    func typeAddress(_ text: String, matchCase: Bool = true) {
        for c in text {
            type(String(c), matchCase: matchCase)
            if c == ".", self.text.hasSuffix(". ") { engine.backspace() }
        }
    }

    /// Taps near the letters of `word`, offset by the given amounts (in points) per letter.
    func tap(_ word: String, offsets: [CGVector]) {
        let frames = Fixtures.frames(engine.language, size: size)
        for (i, c) in word.enumerated() {
            let centre = Fixtures.centre(of: c, in: frames)!
            let offset = i < offsets.count ? offsets[i] : .zero
            engine.tapLetter(at: CGPoint(x: centre.x + offset.dx, y: centre.y + offset.dy))
        }
    }
}
