import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@MainActor
@Suite struct TypingEngineWordTests {
    @Test func tappedLettersAppearAsTypedWhileSuggestionsUpdate() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        #expect(h.text == "so tge")
        #expect(h.state.suggestionKind == .word)
        #expect(h.state.suggestions.first == "tge")
        #expect(h.state.suggestions.contains("the"))
        #expect(h.state.selectedIndex == 1)
        #expect(h.state.suggestions[1] == "the")
    }

    @Test func spaceAcceptsTheSelectedSuggestion() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        #expect(h.text == "so the ")
    }

    @Test func swipeRightAcceptsTheWordOrAddsASpace() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.swipe(.right)
        #expect(h.text == "so the ")
        h.engine.swipe(.right)
        #expect(h.text == "so the  ")
        #expect(h.feedback.contains(.gesture))
    }

    @Test func exactWordStaysAsTyped() {
        let h = EngineHarness(text: "so ")
        h.type("help ")
        #expect(h.text == "so help ")
    }

    @Test func swipeDownAndUpCycleTheWordInProgress() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        let suggestions = h.state.suggestions
        #expect(suggestions.count >= 3)
        h.engine.swipe(.down)
        #expect(h.state.selectedIndex == 2)
        #expect(h.text == "so " + suggestions[2])
        h.engine.swipe(.up)
        #expect(h.text == "so the")
        h.engine.swipe(.up)
        #expect(h.text == "so tge")
        #expect(h.state.selectedIndex == 0)
        // Cycling then accepting keeps the choice.
        h.engine.swipe(.down)
        h.engine.space()
        #expect(h.text == "so the ")
    }

    @Test func committedWordStaysLiveForSwipes() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        #expect(h.state.suggestionKind == .committedWord)
        let suggestions = h.state.suggestions
        h.engine.swipe(.down)
        #expect(h.text == "so \(suggestions[2]) ")
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.text == "so tge ")
        // Typing a new letter starts a word; the row still shows the word before it, which
        // swipes down and up now change.
        h.type("a")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "tge")
        h.engine.swipe(.left)
        #expect(h.text == "so tge ")
    }

    @Test func swipesWhileTypingAWordChangeTheWordBefore() {
        // As Fleksy does: "America unt", swipe, changes "America" and leaves "unt" being typed.
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        let suggestions = h.state.suggestions
        let chosen = h.state.selectedIndex
        #expect(suggestions.count > 2)
        h.type("unt")
        // The row shows the word before, which the swipes change.
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions == suggestions)
        #expect(h.state.selectedIndex == chosen)
        h.engine.swipe(.down)
        #expect(h.text == "so \(suggestions[2]) unt")
        #expect(h.state.selectedIndex == 2)
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.text == "so tge unt")
        #expect(h.state.selectedIndex == 0)
        // The word in progress carries on as it was.
        h.engine.backspace()
        #expect(h.text == "so tge un")
        #expect(h.state.suggestionKind == .committedWord)
        h.engine.swipe(.left)
        #expect(h.text == "so tge ")
    }

    @Test func aWordReadFromTheTextIsTheWordBefore() {
        // Not typed here: read from the text when the next word starts.
        let h = EngineHarness(text: "so tge ")
        h.type("unt")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "tge")
        h.engine.swipe(.down)
        #expect(h.text != "so tge unt")
        #expect(h.text.hasPrefix("so "))
        #expect(h.text.hasSuffix(" unt"))
    }

    @Test func swipeUpTwiceWhileTypingAddsTheWordBefore() throws {
        let h = EngineHarness(text: "kia ora ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("ponga ")
        h.type("unt")
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        #expect(h.text == "kia ora ponga unt")
        h.engine.swipe(.up)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordAdded("ponga"))
        #expect(user.isAdded("ponga"))
        #expect(!user.isAdded("unt"))
        #expect(h.text == "kia ora ponga unt")
    }

    @Test func withNoWordBeforeSwipesChangeTheWordBeingTyped() {
        for start in ["", "so, ", "so\n"] {
            let h = EngineHarness(text: start)
            h.type("tge", matchCase: false)
            #expect(h.state.suggestionKind == .word)
            let suggestions = h.state.suggestions
            let next = ((h.state.selectedIndex ?? 0) + 1) % suggestions.count
            h.engine.swipe(.down)
            #expect(h.text == start + suggestions[next])
        }
    }

    @Test func aWordPickedUpAgainByBackspaceIsTheOneSwipesChange() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        h.type("this ")
        // Backspace on the space picks "this" up again; it is no longer typed afresh.
        h.engine.backspace()
        #expect(h.text == "so the this")
        #expect(h.state.suggestionKind == .word)
        h.engine.swipe(.down)
        #expect(h.text.hasPrefix("so the "))
        #expect(h.text != "so the this")
    }

    @Test func swipesOnAnAddressBeingTypedChangeNothing() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        h.type("www.goo")
        #expect(h.state.suggestionKind == .word)
        #expect(h.state.suggestions == ["www.goo"])
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        #expect(h.text == "so the www.goo")
    }

    @Test func aTappedCorrectionWhileTypingChangesTheWordBefore() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("tge ")
        let suggestions = h.state.suggestions
        h.type("unt")
        h.engine.selectSuggestion(at: 0)
        #expect(h.text == "so tge unt")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.selectedIndex == 0)
        h.engine.selectSuggestion(at: 1)
        #expect(h.text == "so \(suggestions[1]) unt")
        #expect(user.info(for: suggestions[1])?.uses == 1)
        // Swipe left still deletes the word in progress, and swipes then pick up the word before.
        h.engine.swipe(.left)
        #expect(h.text == "so \(suggestions[1]) ")
        h.engine.swipe(.down)
        #expect(h.text != "so \(suggestions[1]) ")
        #expect(h.state.suggestionKind == .committedWord)
    }

    @Test func aWordChosenWhileTypingItCountsWithNoWordBefore() throws {
        let h = EngineHarness(text: "so, ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("tge")
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        h.engine.space()
        #expect(h.text == "so, the ")
        #expect(user.info(for: "the")?.uses == 1)
        h.engine.returnKey()
        h.type("tge")
        h.engine.selectSuggestion(at: 1)
        #expect(user.info(for: "the")?.uses == 2)
    }

    @Test func swipeUpOnTheLiteralAddsThenRemovesTheWord() throws {
        // After a comma no word comes straight before, so swipes change the word in progress.
        let h = EngineHarness(text: "kia ora, ")
        h.type("ponga")
        if h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        #expect(h.state.selectedIndex == 0)
        #expect(h.text == "kia ora, ponga")
        // The first swipe up only asks for a second; the second adds the word.
        h.engine.swipe(.up)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == false)
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordAdded("ponga"))
        #expect(h.feedback.contains(.wordAdded))
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == true)
        #expect(h.state.literalIsUserWord)
        #expect(h.text == "kia ora, ponga")

        // Now it's suggested and accepted as typed.
        h.engine.space()
        h.type("ponga ")
        #expect(h.text == "kia ora, ponga ponga ")

        // Swiping up on the live word's literal removes it again, with one swipe.
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordRemoved("ponga"))
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == false)
    }

    @Test func automaticCapitalIsNotStoredWhenAddingAWord() {
        let h = EngineHarness()
        h.type("ponga", matchCase: false)
        #expect(h.text.hasPrefix("P"))
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        h.engine.swipe(.up)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordAdded("ponga"))
    }

    @Test func backspaceRemovesTheLastTapAndRedecodes() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.backspace()
        #expect(h.text == "so tg")
        #expect(h.state.suggestions.first == "tg")
        h.engine.backspace()
        h.engine.backspace()
        #expect(h.text == "so ")
        #expect(h.state.suggestionKind == .none)
        h.engine.backspace()
        #expect(h.text == "so")
    }

    @Test func backspaceDeletesWholeEmoji() {
        let h = EngineHarness(text: "hi 👍🏽")
        h.engine.backspace()
        #expect(h.text == "hi ")
        let family = EngineHarness(text: "x👨‍👩‍👧")
        family.engine.backspace()
        #expect(family.text == "x")
    }

    @Test func backspaceAfterACorrectedWordPutsBackTheLettersAsTyped() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("tge ")
        #expect(h.text == "so the ")
        // Chosen by the keyboard, not the user, so not counted.
        #expect(user.info(for: "the") == nil)
        h.engine.backspace()
        #expect(h.text == "so tge")
        #expect(h.state.suggestionKind == .word)
        #expect(h.state.suggestions.contains("the"))
        #expect(h.state.selectedIndex.map { h.state.suggestions[$0] } == "tge")
        #expect(user.info(for: "the") == nil)
        // A space keeps the letters as typed, and learns them at once.
        h.engine.space()
        #expect(h.text == "so tge ")
        #expect(user.info(for: "tge")?.uses == DecoderTuning().learnedWordMinimumUses)
    }

    @Test func swipeDownAfterTheRevertedWordStillOffersTheCorrections() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        h.engine.backspace()
        h.engine.swipe(.down)
        #expect(h.text != "so tge")
        #expect(h.text.hasPrefix("so "))
    }

    @Test func typingOnAfterTheRevertRedecodesTheTaps() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        h.engine.backspace()
        h.type("y ")
        #expect(h.text == "so they ")
    }

    @Test func secondBackspaceAfterACorrectedWordsFullStopPutsBackTheLetters() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("tge.")
        #expect(h.text == "so the. ")
        h.engine.backspace()
        #expect(h.text == "so the.")
        h.engine.backspace()
        #expect(h.text == "so tge")
        #expect(user.info(for: "the") == nil)
        h.engine.space()
        #expect(h.text == "so tge ")
    }

    @Test func backspaceAfterAWordKeptAsTypedPicksItUpAgain() {
        let h = EngineHarness(text: "so ")
        h.type("the ")
        h.engine.backspace()
        #expect(h.text == "so the")
        #expect(h.state.suggestionKind == .word)
        h.type("y ")
        #expect(h.text == "so they ")
    }

    @Test func backspaceAfterTheUserMovesTheCursorDeletesAtOnce() {
        // The simulator case: the cursor put after a lone "e" by tapping in the text.
        for reported in [true, false] {
            let h = EngineHarness(text: "so ")
            h.engine.setDocument(NilAtEndDocument(h.document))
            h.typeNotifying("e fox ")
            h.document.setCursor(characterIndex: 4)
            if reported { h.engine.documentDidChange() }
            h.backspaceNotifying()
            #expect(h.text == "so  fox ", "reported \(reported)")
            h.backspaceNotifying()
            #expect(h.text == "so fox ")
        }
        // Tapped after the space that follows it: that space is the character before the
        // cursor, so it goes first, and the word is picked up again.
        let h = EngineHarness(text: "so ")
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.typeNotifying("e ")
        h.document.setCursor(characterIndex: 0)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: h.text.count)
        h.engine.documentDidChange()
        h.backspaceNotifying()
        #expect(h.text == "so e")
        h.backspaceNotifying()
        #expect(h.text == "so ")
    }

    @Test func aReturnKeyThatChangesWhileTypingKeepsTheWord() {
        for identifier in [UUID(), nil] {
            let h = EngineHarness(text: "so ")
            h.document.documentIdentifier = identifier
            h.engine.setDocument(h.document)
            h.typeNotifying("te")
            // A send button that turns on once there is text, and capitals turned off.
            h.document.traits = TextFieldTraits(autocapitalisation: .none, returnKey: .send)
            h.engine.documentDidChange()
            #expect(h.state.suggestionKind == .word)
            h.typeNotifying("h ")
            #expect(h.text == "so the ")
        }
    }

    @Test func anotherFieldForgetsTheWordInProgress() {
        // Told by the host's identifier, or without one by the kind of text the field takes.
        let h = EngineHarness(text: "so ")
        h.typeNotifying("te")
        h.document.documentIdentifier = UUID()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .none)
        let plain = EngineHarness(text: "so ")
        plain.document.documentIdentifier = nil
        plain.engine.setDocument(plain.document)
        plain.typeNotifying("te")
        plain.document.traits = TextFieldTraits(keyboardType: .twitter)
        plain.engine.documentDidChange()
        #expect(plain.state.suggestionKind == .none)
    }

    @Test func anIdentifierThatComesAndGoesKeepsTheWord() {
        // A device host gives no identifier while the keyboard first loads, then gives one; a
        // host may also leave it out now and then. Neither is another field.
        let h = EngineHarness(text: "so ")
        h.document.documentIdentifier = nil
        h.engine.setDocument(h.document)
        h.typeNotifying("te")
        h.document.documentIdentifier = UUID()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .word)
        h.document.documentIdentifier = nil
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .word)
        h.typeNotifying("h ")
        #expect(h.text == "so the ")
        // An identifier turning up with other traits is another field.
        h.document.documentIdentifier = nil
        h.engine.setDocument(h.document)
        h.typeNotifying("te")
        h.document.traits = TextFieldTraits(keyboardType: .twitter)
        h.document.documentIdentifier = UUID()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .none)
    }

    @Test func swipeLeftDeletesWords() {
        let h = EngineHarness(text: "Hello there ")
        h.type("tge")
        h.engine.swipe(.left)
        #expect(h.text == "Hello there ")
        h.engine.swipe(.left)
        #expect(h.text == "Hello ")
        h.engine.swipe(.left)
        #expect(h.text == "")
        h.engine.swipe(.left)
        #expect(h.text == "")

        let p = EngineHarness(text: "Kia ora, world. ")
        p.engine.swipe(.left)
        #expect(p.text == "Kia ora, ")
        p.engine.swipe(.left)
        #expect(p.text == "Kia ")
    }

    @Test func swipeLeftAfterACommittedWordDeletesIt() {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
    }

    @Test func tappingASuggestionAcceptsIt() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        let third = h.state.suggestions[2]
        h.engine.selectSuggestion(at: 2)
        #expect(h.text == "so \(third) ")
        h.engine.selectSuggestion(at: 0)
        #expect(h.text == "so tge ")
    }

    @Test func autocorrectSettingOffKeepsLetters() {
        var settings = KeyboardSettings()
        settings.autocorrect = false
        let h = EngineHarness(text: "so ", settings: settings)
        h.type("tge")
        #expect(h.state.selectedIndex == 0)
        #expect(h.state.suggestions.contains("the"))
        h.engine.space()
        #expect(h.text == "so tge ")
    }

    @Test func learningRecordsCommittedWords() {
        let h = EngineHarness(text: "so ")
        // The "the" the keyboard chose for "tge" isn't counted; the two typed are.
        h.type("the tge the ")
        #expect(h.text == "so the the the ")
        #expect(h.resources.userDictionary(for: .enNZ)?.info(for: "the")?.uses == 2)
        h.engine.flush()
        #expect(UserDictionary(folder: h.resources.folder, language: .enNZ).info(for: "the")?.uses == 2)

        var settings = KeyboardSettings()
        settings.learnNewWords = false
        let off = EngineHarness(text: "so ", settings: settings)
        off.type("the ")
        #expect(off.resources.userDictionary(for: .enNZ)?.info(for: "the") == nil)
    }

    @Test func nothingIsLearnedInLiteralFields() {
        let literalFields = [
            TextFieldTraits(autocorrection: .no),
            TextFieldTraits(keyboardType: .emailAddress),
            TextFieldTraits(keyboardType: .url),
            TextFieldTraits(keyboardType: .webSearch),
            TextFieldTraits(keyboardType: .namePhonePad),
        ]
        for traits in literalFields {
            let h = EngineHarness(text: "", traits: traits)
            h.type("help ponga help ponga ")
            h.engine.flush()
            let user = h.resources.userDictionary(for: .enNZ)
            #expect(user?.info(for: "ponga") == nil, "learned in \(traits)")
            #expect(user?.info(for: "help") == nil, "learned in \(traits)")
            #expect(user?.items().isEmpty == true)
            #expect(UserDictionary(folder: h.resources.folder, language: .enNZ).items().isEmpty)
        }

        // Learning still works in an ordinary field.
        let normal = EngineHarness(text: "so ")
        normal.type("help help ")
        #expect(normal.resources.userDictionary(for: .enNZ)?.info(for: "help")?.uses == 2)
    }

    static let sensitiveFields: [TextFieldTraits] = [
        TextFieldTraits(isSecureEntry: true),
        TextFieldTraits(contentType: .password),
        TextFieldTraits(contentType: .newPassword),
        TextFieldTraits(contentType: .username),
        TextFieldTraits(contentType: .oneTimeCode),
        TextFieldTraits(contentType: .creditCardNumber),
        TextFieldTraits(contentType: .creditCardSecurityCode),
        TextFieldTraits(contentType: .creditCardExpiration),
        TextFieldTraits(contentType: .creditCardName),
        TextFieldTraits(contentType: .creditCardFamilyName),
        TextFieldTraits(contentType: .creditCardType),
    ]

    @Test func sensitiveFieldTraits() {
        for traits in Self.sensitiveFields {
            #expect(traits.isSensitive, "\(traits)")
            #expect(traits.isLiteral, "\(traits)")
            #expect(!traits.allowsLearning, "\(traits)")
        }
        for type in [FieldContentType.emailAddress, .url] {
            let traits = TextFieldTraits(contentType: type)
            #expect(!traits.isSensitive)
            #expect(!traits.allowsLearning)
        }
        #expect(TextFieldTraits(contentType: .other).allowsLearning)
        #expect(TextFieldTraits().allowsLearning)
    }

    @Test func sensitiveFieldsAreTypedExactlyAndRecordNothing() {
        for traits in Self.sensitiveFields {
            let folder = Fixtures.temporaryFolder()
            // A word learned earlier, which an ordinary field would suggest.
            let earlier = UserDictionary(folder: folder, language: .enNZ)
            for _ in 0..<5 { earlier.recordUse("tgex") }
            #expect(earlier.save())
            let before = earlier.snapshot.words

            let h = EngineHarness(text: "", traits: traits, resources: FixtureResources(folder: folder))
            h.type("tge")
            #expect(h.state.suggestions.isEmpty, "suggestions shown in \(traits)")
            h.engine.swipe(.down)
            h.engine.swipe(.up)
            h.engine.swipe(.up)
            h.engine.swipe(.right)
            #expect(h.text == "tge ", "changed in \(traits)")
            // Picking the word up again and accepting it again.
            h.engine.backspace()
            h.engine.space()
            h.type("ponga tgex ")
            h.engine.swipe(.down)
            h.engine.swipe(.up)
            #expect(h.text == "tge ponga tgex ", "changed in \(traits)")
            #expect(h.notices.isEmpty, "notice in \(traits)")
            h.engine.flush()
            #expect(h.resources.userDictionary(for: .enNZ)?.snapshot.words == before, "recorded in \(traits)")
            #expect(UserDictionary(folder: folder, language: .enNZ).snapshot.words == before, "saved in \(traits)")
        }
    }

    @Test func emailAndWebAddressContentTypesAreNotLearned() {
        for type in [FieldContentType.emailAddress, .url] {
            let h = EngineHarness(text: "", traits: TextFieldTraits(contentType: type))
            h.type("help ponga help ")
            h.engine.flush()
            #expect(h.resources.userDictionary(for: .enNZ)?.items().isEmpty == true)
        }
    }

    @Test func swipingACommittedWordMovesItsUse() throws {
        let h = EngineHarness(text: "so ")
        h.type("tge ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        // The keyboard's choice isn't counted; one the user swipes to is.
        #expect(user.info(for: "the") == nil)
        let third = h.state.suggestions[2]
        h.engine.swipe(.down)
        #expect(h.text == "so \(third) ")
        #expect(user.info(for: "the") == nil)
        #expect(user.info(for: third)?.uses == 1)
        h.engine.swipe(.up)
        #expect(user.info(for: "the")?.uses == 1)
        #expect(user.info(for: third) == nil)
        // Tapping another suggestion for the live word moves it too.
        h.engine.selectSuggestion(at: 2)
        #expect(user.info(for: "the") == nil)
        #expect(user.info(for: third)?.uses == 1)
        h.engine.flush()
        let saved = UserDictionary(folder: h.resources.folder, language: .enNZ)
        #expect(saved.info(for: "the") == nil)
        #expect(saved.info(for: third)?.uses == 1)
    }

    @Test func aWordPickedUpAgainIsCountedOnce() throws {
        let h = EngineHarness(text: "so ")
        h.type("the ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.engine.backspace()
        h.engine.space()
        #expect(h.text == "so the ")
        #expect(user.info(for: "the")?.uses == 1)

        // Changed into another word: the first one is taken back.
        h.engine.backspace()
        h.type("y ")
        #expect(h.text == "so they ")
        #expect(user.info(for: "the") == nil)
        #expect(user.info(for: "they")?.uses == 1)
    }

    @Test func reloadReadsEveryLanguagesWords() throws {
        let h = EngineHarness(text: "")
        let russian = try #require(h.resources.userDictionary(for: .ruRU))
        #expect(!russian.isAdded("приветик"))
        // The app adds a word to the other language and erases this one's.
        UserDictionary(folder: h.resources.folder, language: .ruRU).add("приветик")
        h.type("help ")
        h.engine.flush()
        #expect(UserDictionary(folder: h.resources.folder, language: .enNZ).info(for: "help")?.uses == 1)
        UserDictionary(folder: h.resources.folder, language: .enNZ).deleteAll()
        h.engine.reloadUserDictionaries()
        #expect(russian.isAdded("приветик"))
        #expect(h.resources.userDictionary(for: .enNZ)?.items().isEmpty == true)
    }

    @Test func swipeUpReportsAWordThatCouldNotBeSaved() {
        let resources = FixtureResources(folder: Fixtures.unwritableFolder())
        let h = EngineHarness(text: "kia ora ", resources: resources)
        h.type("ponga ")
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordSaveFailed("ponga"))
        #expect(!h.notices.contains(.wordAdded("ponga")))
        #expect(!h.feedback.contains(.wordAdded))
        // It still works for now, in memory.
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == true)

        // Removing it fails the same way.
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordSaveFailed("ponga"))
        #expect(!h.notices.contains(.wordRemoved("ponga")))
    }

    @Test func swipeUpWithoutFullAccessSaysTheWordIsKeptForNow() {
        let h = EngineHarness(text: "kia ora ", resources: FixtureResources(inMemory: true))
        h.type("ponga ")
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        h.engine.swipe(.up)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordKeptForNow("ponga", added: true))
        #expect(!h.notices.contains(.wordSaveFailed("ponga")))
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == true)

        h.engine.swipe(.up)
        #expect(h.notices.last == .wordKeptForNow("ponga", added: false))
        #expect(h.resources.userDictionary(for: .enNZ)?.isAdded("ponga") == false)
    }

    @Test func apostrophesJoinWords() {
        let h = EngineHarness(text: "I ")
        h.type("dont ")
        #expect(h.text == "I don't ")
        let typed = EngineHarness(text: "I ")
        typed.type("don't ")
        #expect(typed.text == "I don't ")
    }

    @Test func longPressAlternatesStayInTheWord() {
        let h = EngineHarness(text: "my ")
        h.type("wh")
        h.engine.insertAlternate("ā")
        h.type("nau")
        #expect(h.text == "my whānau")
        #expect(h.state.suggestions.first == "whānau")
        #expect(h.state.selectedIndex == 0)
        h.engine.space()
        #expect(h.text == "my whānau ")

        let capital = EngineHarness(text: "so ")
        capital.engine.shiftTapped()
        capital.engine.insertAlternate("ā")
        #expect(capital.text == "so Ā")
    }

    @Test func emojiAcceptsTheWordFirst() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.insertEmoji("😀")
        #expect(h.text == "so the 😀")
    }

    @Test func quickInsertIsTypedExactlyAfterAcceptingTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.insertQuickInsert("Someone@Example.co.nz")
        #expect(h.text == "so the Someone@Example.co.nz")
        h.engine.space()
        #expect(h.text == "so the Someone@Example.co.nz ")
    }

    @Test func returnKeyAcceptsTheWordAndCapitalisesTheNextLine() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.returnKey()
        #expect(h.text == "so the\n")
        #expect(h.engine.shift == .on)
    }

    @Test func worksOnTheProMaxWidth() {
        let h = EngineHarness(text: "so ", size: Fixtures.proMaxSize)
        h.type("tge morning ")
        #expect(h.text == "so the morning ")
    }

    @Test func rotatingMidWordKeepsTheTaps() {
        let h = EngineHarness(text: "so ")
        h.type("tg")
        h.size = CGSize(width: 874, height: 160)
        h.engine.updateLayout(frames: Fixtures.frames(.enNZ, size: h.size))
        h.type("e ")
        #expect(h.text == "so the ")
    }

    @Test func tapResolvesKeysFromFrames() {
        let h = EngineHarness(text: "so ")
        let frames = Fixtures.frames(.enNZ)
        func centre(_ kind: KeyDefinition.Kind) -> CGPoint { frames.first { $0.key.kind == kind }!.centre }
        h.engine.tap(at: Fixtures.centre(of: "t", in: frames)!)
        h.engine.tap(at: Fixtures.centre(of: "g", in: frames)!)
        h.engine.tap(at: Fixtures.centre(of: "e", in: frames)!)
        h.engine.tap(at: centre(.space))
        #expect(h.text == "so the ")
        h.engine.tap(at: centre(.period))
        #expect(h.text == "so the. ")
        h.engine.tap(at: centre(.backspace))
        h.engine.tap(at: centre(.page(.symbols)))
        #expect(h.state.page == .symbols)
        h.engine.handle(.tap(centre(.space)))
        #expect(h.state.page == .letters)
    }
}

@MainActor
@Suite struct TypingEnginePunctuationTests {
    @Test func normalSentencesGetAFullStopAndCapital() {
        let h = EngineHarness(text: "I typed a ")
        h.type("word")
        h.engine.space()
        h.engine.insertCharacter(".")
        #expect(h.text == "I typed a word. ")
        #expect(h.engine.shift == .on)
        h.type("next ", matchCase: false)
        #expect(h.text == "I typed a word. Next ")
    }

    @Test func fullStopStraightAfterAWordAlsoWorks() {
        let h = EngineHarness(text: "I typed a ", settings: .noSpaceAfterFullStop)
        h.type("wprd.")
        #expect(h.text == "I typed a wprd.")
        h.engine.space()
        #expect(h.text == "I typed a word. ")
        h.type("next ", matchCase: false)
        #expect(h.text == "I typed a word. Next ")
    }

    @Test func commaAndQuestionMarkMoveTheSpace() {
        let h = EngineHarness(text: "so ")
        h.type("hello")
        h.engine.insertCharacter(",")
        #expect(h.text == "so hello, ")
        h.type("mate ")
        h.engine.insertCharacter("?")
        #expect(h.text == "so hello, mate? ")
        #expect(h.engine.shift == .on)
        h.engine.insertCharacter("!")
        #expect(h.text == "so hello, mate?! ")
    }

    @Test func swipesAfterPunctuationChangeTheWordBeforeIt() throws {
        let h = EngineHarness(text: "so ")
        h.type("wprd!")
        #expect(h.text == "so word! ")
        // The row shows the word, not the marks.
        #expect(h.state.suggestionKind == .committedWord)
        let suggestions = h.state.suggestions
        let selected = try #require(h.state.selectedIndex)
        #expect(suggestions[selected] == "word")
        h.engine.swipe(.down)
        #expect(h.text == "so \(suggestions[selected + 1])! ")
        #expect(h.state.selectedIndex == selected + 1)
        h.engine.swipe(.up)
        #expect(h.text == "so word! ")
        h.engine.swipe(.up)
        #expect(h.text == "so wprd! ")
        // Still live: a mark typed now goes after it as usual.
        #expect(h.state.suggestionKind == .committedWord)
    }

    @Test func aNameCapitalisedBeforePunctuationCanBeMadeLowercase() {
        let h = EngineHarness(text: "good luck ")
        h.type("auckland!", matchCase: false)
        #expect(h.text == "good luck Auckland! ")
        // Swipe up goes back to the letters as typed; the mark stays.
        h.engine.swipe(.up)
        #expect(h.text == "good luck auckland! ")
    }

    @Test func aTappedCorrectionAfterPunctuationChangesTheWord() throws {
        let h = EngineHarness(text: "so ")
        h.type("wprd.")
        let index = try #require(h.state.suggestions.firstIndex(of: "wprd"))
        h.engine.selectSuggestion(at: index)
        #expect(h.text == "so wprd. ")
        #expect(h.state.suggestionKind == .committedWord)
    }

    @Test func swipesCyclePunctuationWithNoWordBeforeIt() {
        let h = EngineHarness(text: "it was 3")
        h.engine.insertCharacter("!")
        #expect(h.text == "it was 3! ")
        #expect(h.state.suggestionKind == .punctuation)
        h.engine.swipe(.down)
        #expect(h.text == "it was 3: ")
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.text == "it was 3? ")
    }

    @Test func doubleSpaceTypesAFullStop() {
        let h = EngineHarness(text: "so ")
        h.type("hello")
        h.clock.step = 0.1
        h.engine.space()
        h.engine.space()
        #expect(h.text == "so hello. ")
        #expect(h.engine.shift == .on)
        // Not after punctuation: a third space is swallowed (the space is already there), and
        // a fourth types a space.
        h.engine.space()
        #expect(h.text == "so hello. ")
        h.engine.space()
        #expect(h.text == "so hello.  ")
    }

    @Test func slowSpacesStayAsSpaces() {
        let h = EngineHarness(text: "so ")
        h.type("hello  ")
        #expect(h.text == "so hello  ")
    }

    @Test func doubleSpaceCanBeTurnedOff() {
        var settings = KeyboardSettings()
        settings.doubleSpaceFullStop = false
        let h = EngineHarness(text: "so ", settings: settings)
        h.type("hello")
        h.clock.step = 0.1
        h.engine.space()
        h.engine.space()
        #expect(h.text == "so hello  ")
    }

    @Test func fieldsWithAutocorrectOffTypePunctuationLiterally() {
        let h = EngineHarness(text: "so ", traits: TextFieldTraits(autocorrection: .no))
        h.type("tge,")
        #expect(h.text == "so tge,")
        h.engine.space()
        #expect(h.text == "so tge, ")
        h.engine.insertCharacter(".")
        #expect(h.text == "so tge, .")
    }

    @Test func closingBracketHugsTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("(hello ")
        h.engine.insertCharacter(")")
        #expect(h.text == "so (hello) ")
    }

    @Test func digitsAreTypedAsIs() {
        let h = EngineHarness(text: "in ")
        h.type("2026 ")
        #expect(h.text == "in 2026 ")
        h.type("3d ")
        #expect(h.text == "in 2026 3d ")
    }
}

@MainActor
@Suite struct TypingEngineFullStopTests {
    @Test func fullStopAfterAWordEndsTheSentenceWithASpace() {
        let h = EngineHarness(text: "I typed a ")
        h.type("wprd.")
        #expect(h.text == "I typed a word. ")
        #expect(h.engine.shift == .on)
        #expect(h.state.suggestionKind == .committedWord)
        h.type("next ", matchCase: false)
        #expect(h.text == "I typed a word. Next ")
    }

    @Test func backspaceTakesAwayOnlyTheSpace() throws {
        let h = EngineHarness(text: "see ")
        h.type("hello.")
        #expect(h.text == "see hello. ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        #expect(user.info(for: "hello")?.uses == 1)
        h.engine.backspace()
        #expect(h.text == "see hello.")
        // The automatic capital for the next sentence goes with the space.
        #expect(h.engine.shift == .off)
        #expect(h.state.suggestionKind == SuggestionKind.none)
        // A second backspace takes the full stop and picks the word up again.
        h.engine.backspace()
        #expect(h.text == "see hello")
        #expect(h.state.suggestionKind == .word)
        h.engine.space()
        #expect(h.text == "see hello ")
        #expect(user.info(for: "hello")?.uses == 1)
    }

    @Test func lettersAfterTheFullStopMakeAnAddress() throws {
        let h = EngineHarness(text: "go to ")
        h.type("google.")
        #expect(h.text.hasSuffix(". "))
        h.engine.backspace()
        h.engine.documentDidChange()
        h.type("com", matchCase: false)
        #expect(h.text == "go to google.com")
        #expect(h.state.suggestions == ["google.com"])
        h.engine.space()
        #expect(h.text == "go to google.com ")
        // The token is an address, typed as is, so nothing in it is learned.
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        #expect(user.items().isEmpty)
    }

    @Test func anAutocorrectedWordGoesBackToItsLettersInAnAddress() throws {
        let h = EngineHarness(text: "see ")
        h.type("hrllo.")
        #expect(h.text == "see hello. ")
        h.engine.backspace()
        h.type("co.nz ")
        #expect(h.text == "see hrllo.co.nz ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        #expect(user.info(for: "hello") == nil)
    }

    @Test func anAddressAtTheStartLosesItsAutomaticCapital() {
        let h = EngineHarness()
        h.type("google.", matchCase: false)
        #expect(h.text.hasPrefix("G"))
        h.engine.backspace()
        h.type("com/", matchCase: false)
        #expect(h.text == "google.com/")
    }

    @Test func digitsAndSymbolsAlsoCarryOnTheAddress() {
        let h = EngineHarness(text: "see ")
        h.type("hrllo.")
        h.engine.backspace()
        h.type("2")
        #expect(h.text == "see hrllo.2")
    }

    @Test func abbreviationsTypeStraightThrough() {
        let h = EngineHarness(text: "see ")
        h.type("e.g.")
        #expect(h.text == "see e.g.")
        h.engine.space()
        #expect(h.text == "see e.g. ")
        h.type("i.e. a.m. U.S. ")
        #expect(h.text == "see e.g. i.e. a.m. U.S. ")
    }

    @Test func aSentenceEndingInOneLetterKeepsItAsTyped() {
        // The trade-off for abbreviations: no automatic space after a single letter, and the
        // letter isn't corrected into a longer word. The space tapped then ends the sentence.
        let h = EngineHarness(text: "plan ")
        h.type("B.")
        #expect(h.text == "plan B.")
        h.engine.space()
        #expect(h.text == "plan B. ")
        #expect(h.engine.shift == .on)
        // A correction to another single letter is still made.
        let i = EngineHarness(text: "so do ")
        i.type("i. ")
        #expect(i.text == "so do I. ")
    }

    @Test func swipeLeftAfterTheFullStopDeletesTheMarkFirstThenTheWordAndItsUse() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("the.")
        #expect(h.text == "so the. ")
        #expect(user.info(for: "the")?.uses == 1)
        h.engine.swipe(.left)
        #expect(h.text == "so the")
        #expect(user.info(for: "the")?.uses == 1)
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "the") == nil)

        // After backspace took the space away, too.
        h.type("tge.")
        h.engine.backspace()
        #expect(h.text == "so the.")
        h.engine.swipe(.left)
        #expect(h.text == "so the")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "the") == nil)

        // Both words of a split go together.
        h.type("thisis.")
        #expect(h.text == "so this is. ")
        h.engine.swipe(.left)
        #expect(h.text == "so this is")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "this") == nil)
        #expect(user.info(for: "is") == nil)
    }

    @Test func typingAfterTheMarkSwipeMakesTheNextSwipeAnOrdinaryWordDelete() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("the.")
        h.engine.swipe(.left)
        #expect(h.text == "so the")
        h.type("x")
        h.engine.swipe(.left)
        // Only the typed letter goes, as for any word in progress, and the word's use stays.
        #expect(h.text == "so the")
        #expect(user.info(for: "the")?.uses == 1)
    }

    @Test func aSpaceRightAfterAutomaticPunctuationIsSwallowedOnce() {
        let h = EngineHarness(text: "so ")
        h.type("hello. ")
        #expect(h.text == "so hello. ")
        #expect(h.engine.shift == .on)
        h.engine.space()
        #expect(h.text == "so hello.  ")

        let comma = EngineHarness(text: "so ")
        comma.type("hello, mate ")
        #expect(comma.text == "so hello, mate ")

        // Swipe-down and backspace still work after a swallowed space.
        let s = EngineHarness(text: "so ")
        s.type("wprd. ")
        #expect(s.text == "so word. ")
        let next = s.state.suggestions[(s.state.selectedIndex ?? 0) + 1]
        s.engine.swipe(.down)
        #expect(s.text == "so \(next). ")
        s.engine.space()
        #expect(s.text == "so \(next).  ")
        let b = EngineHarness(text: "go to ")
        b.type("hello. ")
        b.engine.backspace()
        #expect(b.text == "go to hello.")
        b.type("com ")
        #expect(b.text == "go to hello.com ")
    }

    @Test func noSpaceIsSwallowedAfterTheUserMovesTheCursor() {
        // The host gives no after-context at the end of the text, as real ones do.
        let h = EngineHarness(text: "One. Two ")
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.type("here.")
        #expect(h.text == "One. Two here. ")
        h.document.setCursor(characterIndex: 5)
        h.engine.documentDidChange()
        h.engine.space()
        #expect(h.document.before == "One.  ")

        // Even if the keyboard isn't told about the move.
        let quiet = EngineHarness(text: "One. Two ")
        quiet.engine.setDocument(NilAtEndDocument(quiet.document))
        quiet.type("here.")
        quiet.document.setCursor(characterIndex: 5)
        quiet.engine.space()
        #expect(quiet.document.before == "One.  ")

        // Or the app replaced the text with other text that also ends in ". ".
        let replaced = EngineHarness(text: "")
        replaced.type("Hi.")
        replaced.document.replaceAll(with: "Other. ")
        replaced.engine.documentDidChange()
        replaced.engine.space()
        #expect(replaced.text == "Other.  ")
    }

    @Test func swipeLeftAfterAnyAutomaticPunctuationDeletesTheMarkFirstThenTheWordAndItsUse() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("hello,")
        #expect(h.text == "so hello, ")
        h.engine.swipe(.left)
        #expect(h.text == "so hello")
        #expect(user.info(for: "hello")?.uses == 1)
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "hello") == nil)

        // After swipe-down changed the word before the mark.
        h.type("wprd.")
        let next = h.state.suggestions[(h.state.selectedIndex ?? 0) + 1]
        h.engine.swipe(.down)
        #expect(h.text == "so \(next). ")
        h.engine.swipe(.left)
        #expect(h.text == "so \(next)")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: next) == nil)
        #expect(user.info(for: "word") == nil)

        // After a swallowed space, and with a split.
        h.type("thisis? ")
        #expect(h.text == "so this is? ")
        h.engine.swipe(.left)
        #expect(h.text == "so this is")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "this") == nil)
        #expect(user.info(for: "is") == nil)

        // After an accepted word and then punctuation.
        h.type("hello ")
        h.engine.insertCharacter("!")
        #expect(h.text == "so hello! ")
        h.engine.swipe(.left)
        #expect(h.text == "so hello")
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "hello") == nil)
    }

    @Test func abbreviationsInBracketsOrQuotesDontEndTheSentence() {
        for opening in ["(", "\u{201C}"] {
            let h = EngineHarness(text: "fruit ")
            h.type(opening + "e.g. ")
            #expect(h.text == "fruit \(opening)e.g. ")
            #expect(h.engine.shift == .off, "after \(opening)")
        }
    }

    @Test func initialsAreKeptAsTyped() {
        let h = EngineHarness(text: "John ")
        h.type("S. ")
        #expect(h.text == "John S. ")
    }

    @Test func noAutomaticSpaceAfterACommaInANumber() {
        let h = EngineHarness(text: "it is ")
        h.type("3,5 and 1,000 ")
        #expect(h.text == "it is 3,5 and 1,000 ")
        let ru = EngineHarness(text: "это ", language: .ruRU)
        ru.type("3,5 ")
        #expect(ru.text == "это 3,5 ")
    }

    @Test func aWordPickedUpAndDeletedLetterByLetterIsNotLearned() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("hello.")
        h.engine.backspace()
        h.engine.backspace()
        #expect(h.text == "so hello")
        for _ in 0..<5 { h.engine.backspace() }
        #expect(h.text == "so ")
        #expect(user.info(for: "hello") == nil)

        h.type("hello ")
        for _ in 0..<6 { h.engine.backspace() }
        #expect(h.text == "so ")
        #expect(user.info(for: "hello") == nil)
    }

    @Test func numbersAndAddressesKeepTheirFullStop() {
        let h = EngineHarness(text: "pi is ")
        h.type("3.14 ")
        #expect(h.text == "pi is 3.14 ")
        h.type("www.")
        #expect(h.text == "pi is 3.14 www.")
        h.type("rnz.co.nz ")
        #expect(h.text == "pi is 3.14 www.rnz.co.nz ")
        h.type("me@hello.nz ")
        #expect(h.text == "pi is 3.14 www.rnz.co.nz me@hello.nz ")
    }

    @Test func colonStaysInsideTheWord() {
        let h = EngineHarness(text: "time ")
        h.type("wprd:")
        #expect(h.text == "time wprd:")
    }

    @Test func fullStopAfterAnAcceptedWordAlsoKeepsItsFullStopOnBackspace() {
        let h = EngineHarness(text: "go to ")
        h.type("hello ")
        h.engine.insertCharacter(".")
        #expect(h.text == "go to hello. ")
        h.engine.backspace()
        h.type("com ")
        #expect(h.text == "go to hello.com ")
    }

    @Test func doubleSpaceFullStopThenBackspace() {
        let h = EngineHarness(text: "go to ")
        h.type("hello")
        h.clock.step = 0.1
        h.engine.space()
        h.engine.space()
        h.clock.step = 1
        #expect(h.text == "go to hello. ")
        h.engine.backspace()
        #expect(h.text == "go to hello.")
        h.type("com ")
        #expect(h.text == "go to hello.com ")
    }

    @Test func theFullStopStillWorksAfterTheWordBeforeItChanges() throws {
        let h = EngineHarness(text: "go to ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("wprd.")
        let next = h.state.suggestions[(h.state.selectedIndex ?? 0) + 1]
        h.engine.swipe(.down)
        h.engine.backspace()
        #expect(h.text == "go to \(next).")
        // Swipe left takes the full stop, then the word and its use.
        h.engine.swipe(.left)
        #expect(h.text == "go to \(next)")
        h.engine.swipe(.left)
        #expect(h.text == "go to ")
        #expect(user.info(for: next) == nil)

        // A tapped correction keeps it too.
        let t = EngineHarness(text: "go to ")
        t.type("wprd.")
        let index = (t.state.selectedIndex ?? 0) + 1
        let tapped = t.state.suggestions[index]
        t.engine.selectSuggestion(at: index)
        t.engine.backspace()
        t.engine.swipe(.left)
        #expect(t.text == "go to \(tapped)")
    }

    @Test func anAutocorrectedWordBeforeAnAddressGoesBackToTheLettersTyped() {
        let h = EngineHarness(text: "go to ")
        h.type("wprd.")
        #expect(h.text == "go to word. ")
        h.engine.backspace()
        h.type("com ")
        #expect(h.text == "go to wprd.com ")
    }

    @Test func swipeDownChangesTheWordBeforeTheFullStop() {
        let h = EngineHarness(text: "go to ")
        h.type("wprd.")
        #expect(h.text == "go to word. ")
        let next = h.state.suggestions[(h.state.selectedIndex ?? 0) + 1]
        h.engine.swipe(.down)
        #expect(h.text == "go to \(next). ")
        // Backspace still takes only the space, so an address can be typed on; the word chosen
        // by the swipe stays.
        h.engine.backspace()
        #expect(h.text == "go to \(next).")
        h.type("com ")
        #expect(h.text == "go to \(next).com ")
    }

    @Test func anythingElseAfterTheFullStopIsTypedAsUsual() {
        let h = EngineHarness(text: "so ")
        h.type("hello.")
        h.engine.backspace()
        h.engine.space()
        #expect(h.text == "so hello. ")
        h.type("next ", matchCase: false)
        #expect(h.text == "so hello. Next ")
    }

    @Test func literalFieldsAndTheSettingOffKeepTheFullStopInTheWord() {
        let url = EngineHarness(text: "", traits: TextFieldTraits(keyboardType: .url, autocapitalisation: .none))
        url.type("hello.")
        #expect(url.text == "hello.")
        let off = EngineHarness(text: "so ", settings: .noSpaceAfterFullStop)
        off.type("hello.")
        #expect(off.text == "so hello.")
    }

    /// A host like Notes shares only the sentence the cursor is in, so straight after "the. "
    /// the context is empty, and it reports every change.
    private func hostLike(_ text: String) -> EngineHarness {
        let h = EngineHarness(text: text)
        h.engine.setDocument(SentenceContextDocument(h.document))
        return h
    }

    @Test func secondBackspaceUndoesTheCorrectionWhenTheHostSharesOnlyTheSentence() throws {
        let h = hostLike("Hi there. So ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.typeNotifying("tge.")
        #expect(h.text == "Hi there. So the. ")
        h.backspaceNotifying()
        #expect(h.text == "Hi there. So the.")
        h.backspaceNotifying()
        #expect(h.text == "Hi there. So tge")
        #expect(user.info(for: "the") == nil)
        h.engine.space()
        #expect(h.text == "Hi there. So tge ")
    }

    @Test func secondBackspaceUndoesASplitWhenTheHostSharesOnlyTheSentence() {
        let h = hostLike("so ")
        h.typeNotifying("thisis.")
        #expect(h.text == "so this is. ")
        h.backspaceNotifying()
        #expect(h.text == "so this is.")
        h.backspaceNotifying()
        #expect(h.text == "so thisis")
    }

    @Test func backspaceAfterACorrectedWordUndoesItWhenTheHostSharesOnlyTheSentence() {
        let h = hostLike("Hi there. So ")
        h.typeNotifying("tge ")
        h.backspaceNotifying()
        #expect(h.text == "Hi there. So tge")
        h.typeNotifying(" thisis ")
        h.backspaceNotifying()
        #expect(h.text == "Hi there. So tge thisis")
    }

    @Test func sendingClearsTheFullStopEvenWhenTheHostSharesOnlyTheSentence() {
        let h = hostLike("so ")
        h.typeNotifying("hello.")
        #expect(h.text == "so hello. ")
        // A message app empties the field after sending; the empty context alone can't show it.
        h.document.replaceAll(with: "")
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "")
        h.backspaceNotifying()
        #expect(h.text == "")
    }

    @Test func swipeDownChangesTheWordBeforeTheFullStopWhenTheHostSharesOnlyTheSentence() {
        let h = hostLike("so ")
        h.typeNotifying("wprd.")
        #expect(h.text == "so word. ")
        let next = h.state.suggestions[(h.state.selectedIndex ?? 0) + 1]
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "so \(next). ")
    }
}

@MainActor
@Suite struct TypingEngineAddressTests {
    nonisolated static let addresses = ["google.co.nz", "example@test.co.nz", "https://nzherald.co.nz/", "www.rnz.co.nz", "kia.ora@whanau.nz"]

    nonisolated static let fields: [(String, TextFieldTraits)] = [
        ("default", TextFieldTraits()),
        ("url", TextFieldTraits(keyboardType: .url, autocapitalisation: .none)),
        ("email", TextFieldTraits(keyboardType: .emailAddress, autocapitalisation: .none)),
        ("web search", TextFieldTraits(keyboardType: .webSearch)),
        ("autocorrect off", TextFieldTraits(autocorrection: .no)),
    ]

    /// Without a space after a full stop, addresses are typed straight through. With it (the
    /// default), the user takes the automatic space away with backspace where it appears.
    @Test(arguments: addresses)
    func addressesAreTypedExactlyMidSentence(_ address: String) {
        for (name, traits) in Self.fields {
            for settings in [KeyboardSettings.noSpaceAfterFullStop, KeyboardSettings()] {
                let h = EngineHarness(text: "see ", traits: traits, settings: settings)
                h.typeAddress(address)
                #expect(h.text == "see " + address, "\(name) field, space after full stop \(settings.spaceAfterFullStop)")
                h.engine.space()
                #expect(h.text == "see \(address) ", "\(name) field, space after full stop \(settings.spaceAfterFullStop)")
            }
        }
    }

    @Test(arguments: addresses)
    func addressesAreTypedExactlyAtTheStart(_ address: String) {
        for (name, traits) in Self.fields {
            for settings in [KeyboardSettings.noSpaceAfterFullStop, KeyboardSettings()] {
                let h = EngineHarness(traits: traits, settings: settings)
                // The user doesn't fight the automatic capital; an address loses it by itself.
                h.typeAddress(address, matchCase: false)
                #expect(h.text == address, "\(name) field, space after full stop \(settings.spaceAfterFullStop)")
            }
        }
    }

    @Test func noAutoCapitalsOrAutoSpaceInAddressFields() {
        let h = EngineHarness(traits: TextFieldTraits(keyboardType: .url, autocapitalisation: .sentences))
        #expect(h.engine.shift == .off)
        h.type("tge")
        #expect(h.state.selectedIndex == 0)
        h.engine.insertCharacter(",")
        #expect(h.text == "tge,")
    }

    @Test func addressLookingTokensAreNeverAutocorrected() {
        #expect(TypingEngine.looksLikeAddress("www.thing"))
        #expect(TypingEngine.looksLikeAddress("a@b"))
        #expect(TypingEngine.looksLikeAddress("http://"))
        #expect(TypingEngine.looksLikeAddress("rnz.co"))
        #expect(!TypingEngine.looksLikeAddress("hello."))
        #expect(!TypingEngine.looksLikeAddress("3.5"))

        let h = EngineHarness(text: "see ")
        h.type("www.")
        #expect(h.state.selectedIndex == 0)
        h.engine.space()
        #expect(h.text == "see www. ")
    }

    @Test func lettersAfterExistingTextJoinIt() {
        // The cursor sits after "google." with no state (for example after reopening the keyboard).
        let h = EngineHarness(text: "go to google.")
        h.type("com ")
        #expect(h.text == "go to google.com ")
    }

    @Test func colonInsideAWordIsKept() {
        let h = EngineHarness(text: "time ")
        h.type("wprd:")
        #expect(h.text == "time wprd:")
        h.engine.space()
        #expect(h.text == "time word: ")
    }
}

@MainActor
@Suite struct TypingEngineShiftTests {
    @Test func capitalisesTheStartOfSentences() {
        let h = EngineHarness()
        #expect(h.engine.shift == .on)
        h.type("hello ", matchCase: false)
        #expect(h.text == "Hello ")
        #expect(h.engine.shift == .off)
    }

    @Test func followsTheFieldsCapitalisationType() {
        let none = EngineHarness(traits: TextFieldTraits(autocapitalisation: .none))
        #expect(none.engine.shift == .off)
        let words = EngineHarness(text: "kia ", traits: TextFieldTraits(autocapitalisation: .words))
        #expect(words.engine.shift == .on)
        words.type("ora ", matchCase: false)
        #expect(words.text == "kia Ora ")
        let all = EngineHarness(traits: TextFieldTraits(autocapitalisation: .allCharacters))
        all.type("nz", matchCase: false)
        #expect(all.text == "NZ")
    }

    @Test func autoCapitalSettingOff() {
        var settings = KeyboardSettings()
        settings.autoCapitalise = false
        let h = EngineHarness(settings: settings)
        #expect(h.engine.shift == .off)
    }

    @Test func singleShiftCapitalisesOneLetter() {
        let h = EngineHarness(text: "so ")
        h.engine.shiftTapped()
        #expect(h.engine.shift == .on)
        h.type("he", matchCase: false)
        #expect(h.text == "so He")
        #expect(h.engine.shift == .off)
    }

    @Test func doubleTapShiftIsCapsLock() {
        let h = EngineHarness(text: "so ")
        h.clock.step = 0.1
        h.engine.shiftTapped()
        h.engine.shiftTapped()
        #expect(h.engine.shift == .capsLock)
        h.type("tge", matchCase: false)
        #expect(h.text == "so TGE")
        #expect(h.state.suggestions.contains("THE"))
        h.engine.space()
        #expect(h.text == "so THE ")
        #expect(h.engine.shift == .capsLock)
        h.engine.shiftTapped()
        #expect(h.engine.shift == .off)
    }

    @Test func suggestionsFollowAnInitialCapital() {
        let h = EngineHarness(text: "so ")
        h.engine.shiftTapped()
        h.type("tge", matchCase: false)
        #expect(h.state.suggestions.prefix(2) == ["Tge", "The"])
        h.engine.space()
        #expect(h.text == "so The ")
    }

    @Test func properNounsKeepTheirCapitals() {
        let h = EngineHarness(text: "in ")
        h.type("auckland ")
        #expect(h.text == "in Auckland ")
    }
}

@MainActor
@Suite struct TypingEngineDocumentTests {
    @Test func cursorDragForgetsTheWordAndMoves() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.handle(.spaceCursorModeBegan)
        h.engine.handle(.spaceCursorDrag(deltaCharacters: -2))
        #expect(h.document.before == "so t")
        #expect(h.document.after == "ge")
        #expect(h.state.suggestionKind == .none)
        h.engine.moveCursor(by: 1)
        #expect(h.document.before == "so tg")
    }

    @Test func cursorMovesOverEmojiAsOneCharacter() {
        let h = EngineHarness(text: "a👍🏽b")
        h.engine.moveCursor(by: -2)
        #expect(h.document.before == "a")
        h.engine.moveCursor(by: 1)
        #expect(h.document.before == "a👍🏽")
    }

    @Test func externalChangesResetTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.document.replaceAll(with: "something else")
        h.engine.documentDidChange()
        // The word in progress is forgotten; the word now before the cursor is shown instead.
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "else")
        #expect(h.text == "something else")
        h.engine.space()
        #expect(h.text == "something else ")
    }

    @Test func movingTheCursorInTheTextResetsTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.document.setCursor(characterIndex: 1)
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .none)
    }

    @Test func ownEditsDoNotResetTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .word)
        h.engine.space()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
    }

    @Test func missingContextNeverCrashes() {
        let h = EngineHarness(text: "so ")
        h.document.hidesContext = true
        h.type("tge")
        h.engine.documentDidChange()
        h.engine.swipe(.left)
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        h.type("tge ")
        h.engine.insertCharacter(".")
        h.engine.moveCursor(by: -3)
        h.engine.backspace()
        #expect(!h.text.isEmpty)
    }

    @Test func truncatedContextStillReplacesWords() {
        let h = EngineHarness(text: "a long sentence before the word ")
        h.document.contextLimit = 3
        h.type("keyboaed ")
        #expect(h.text == "a long sentence before the word keyboard ")
    }

    @Test func emptyDocumentEdgeCases() {
        let h = EngineHarness()
        h.engine.backspace()
        h.engine.swipe(.left)
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        h.engine.insertCharacter(".")
        #expect(h.text == ".")
    }
}

@MainActor
@Suite struct TypingEngineLanguageTests {
    @Test func quickSwipeOnSpaceCyclesLanguages() {
        let h = EngineHarness(text: "so ")
        h.engine.handle(.spaceQuickSwipe(.right))
        #expect(h.engine.language == .ruRU)
        #expect(h.state.language == .ruRU)
        #expect(h.notices.last == .languageChanged(.ruRU))
        #expect(h.resources.dictionaryRequests.contains(.ruRU))
        h.engine.handle(.spaceQuickSwipe(.left))
        #expect(h.engine.language == .enNZ)
    }

    @Test func singleEnabledLanguageDoesNotSwitch() {
        var settings = KeyboardSettings()
        settings.enabledLanguages = [.enNZ]
        let h = EngineHarness(settings: settings)
        h.engine.cycleLanguage(forward: true)
        #expect(h.engine.language == .enNZ)
    }

    @Test func russianTyping() {
        let h = EngineHarness(text: "да ", language: .ruRU)
        h.type("спасиьо ")
        #expect(h.text == "да спасибо ")
        h.type("елка ")
        #expect(h.text == "да спасибо ёлка ")
        h.engine.insertCharacter(".")
        h.type("привет", matchCase: false)
        #expect(h.text == "да спасибо ёлка. Привет")
    }

    @Test func switchingLanguageForgetsTheWord() {
        let h = EngineHarness(text: "so ")
        h.type("tge")
        h.useLanguage(.ruRU)
        #expect(h.state.suggestionKind == .none)
        #expect(h.text == "so tge")
        h.type(" привет ")
        #expect(h.text == "so tge привет ")
    }

    @Test func missingDictionaryStillTypesLetters() {
        let resources = FixtureResources()
        resources.dictionaries[.ruRU] = nil
        let h = EngineHarness(text: "", language: .ruRU, resources: resources)
        h.type("абв ", matchCase: false)
        #expect(h.text == "Абв ")
    }
}

/// Corrections are chosen only when the taps nearly spell them; a word with no close match is
/// kept as typed, with the best guess one swipe down.
@MainActor
@Suite struct CorrectionGateTests {
    nonisolated static var hasRealDictionaries: Bool { DecoderAccuracyTests.hasRealDictionary }

    @Test(.enabled(if: hasRealDictionaries)) func wordsWithNoCloseMatchAreKeptAsTyped() throws {
        let resources = try #require(SplitTypingTests.realResources)
        let h = EngineHarness(text: "so ", resources: resources)
        for typo in ["intwntikalm", "fleksy", "brownfx"] {
            h.type(typo)
            #expect(h.state.selectedIndex == 0, "\(typo): \(h.state.suggestions)")
            h.engine.space()
            #expect(h.text.hasSuffix(" \(typo) "), "\(typo) → \(h.text)")
        }
        // Swipe right and a full stop keep it too.
        h.type("fleksy")
        h.engine.swipe(.right)
        #expect(h.text.hasSuffix(" fleksy "))
        h.type("fleksy.")
        #expect(h.text.hasSuffix(" fleksy. "))
    }

    @Test(.enabled(if: hasRealDictionaries)) func swipeDownStillReachesTheBestGuess() throws {
        let resources = try #require(SplitTypingTests.realResources)
        let h = EngineHarness(text: "so ", resources: resources)
        h.type("fleksy")
        #expect(h.state.selectedIndex == 0)
        #expect(h.state.suggestions.count > 1)
        let guess = h.state.suggestions[1]
        #expect(guess == "flesh")
        h.engine.swipe(.down)
        #expect(h.text == "so \(guess)")
        h.engine.space()
        #expect(h.text == "so \(guess) ")
    }

    @Test(.enabled(if: hasRealDictionaries)) func closeTyposAreStillCorrected() throws {
        let resources = try #require(SplitTypingTests.realResources)
        let h = EngineHarness(text: "so ", resources: resources)
        for (typo, expected) in [("tge", "the"), ("teh", "the"), ("becuase", "because"), ("shoukd", "should"),
                                 ("qyicj", "quick"), ("hwllp", "hello"), ("jmps", "jumps")] {
            h.type(typo + " ")
            #expect(h.text.hasSuffix(" \(expected) "), "\(typo) → \(h.text)")
        }
    }

    @Test func theBudgetGrowsWithTheTaps() {
        #expect(TypingEngine.correctionBudget(forTaps: 1) == 2.5)
        #expect(TypingEngine.correctionBudget(forTaps: 2) == 4.5)
        #expect(TypingEngine.correctionBudget(forTaps: 3) == 5.5)
        #expect(TypingEngine.correctionBudget(forTaps: 4) == 5.5)
        #expect(abs(TypingEngine.correctionBudget(forTaps: 11) - 11.4) < 0.001)
    }

    @Test func aWordOnlyOnNeighbouringKeysIsNotChosen() {
        // Every tap on the centre of a key next to the one meant: too far to correct unasked.
        let h = EngineHarness(text: "so ")
        h.type("yjod")
        #expect(h.state.selectedIndex == 0)
        h.engine.space()
        #expect(h.text == "so yjod ")
    }
}

/// Corrections the user turns down aren't chosen again, words kept on purpose are learned at
/// once, and swipe up needs a second swipe to add a word.
@MainActor
@Suite struct RetypingAndLearningTests {
    /// "flesh" is a dictionary word here, and "fleksy" isn't.
    private static let extra: [KeyboardLanguage: [DictionaryWriter.Word]] = [.enNZ: [DictionaryWriter.Word("flesh", frequency: 200)]]

    /// Like a real host: it shares only the sentence before the cursor and reports every change.
    private func hostLike(_ text: String, resources: FixtureResources = FixtureResources(extra: extra)) -> EngineHarness {
        let h = EngineHarness(text: text, resources: resources)
        h.engine.setDocument(SentenceContextDocument(h.document))
        return h
    }

    /// The last tap lands a little towards "h", so "flesh" is close enough to be chosen.
    private static func fleksyOffsets() -> [CGVector] {
        let p = SpatialDecoderTests.pitch(Fixtures.frames(.enNZ))
        return [.zero, .zero, .zero, .zero, .zero, CGVector(dx: p.width / 4, dy: p.height * 0.4)]
    }

    private func tapFleksy(_ h: EngineHarness) {
        let offsets = Self.fleksyOffsets()
        for (i, c) in "fleksy".enumerated() {
            h.tap(String(c), offsets: [offsets[i]])
            h.engine.documentDidChange()
        }
    }

    private func notifying(_ h: EngineHarness, _ action: () -> Void) {
        action()
        h.engine.documentDidChange()
    }

    @Test func aCorrectionSwipedAwayIsntChosenAgainForTheSameTaps() {
        let h = hostLike("so ")
        tapFleksy(h)
        notifying(h) { h.engine.space() }
        #expect(h.text == "so flesh ")
        notifying(h) { h.engine.swipe(.left) }
        #expect(h.text == "so ")
        tapFleksy(h)
        notifying(h) { h.engine.space() }
        #expect(h.text == "so fleksy ")
        #expect(h.state.selectedIndex == 0)
        #expect(h.state.suggestions.contains("flesh"))
        // Other words are still corrected.
        h.typeNotifying("tge ")
        #expect(h.text == "so fleksy the ")
    }

    @Test func nearlyTheSameLettersWithTheSameGuessAreKeptToo() {
        let h = hostLike("so ")
        h.typeNotifying("tge ")
        #expect(h.text == "so the ")
        h.backspaceNotifying()
        h.typeNotifying(". ")
        // One letter different, and still "the" is the best guess: kept as typed.
        h.typeNotifying("tgw ")
        #expect(h.text.hasSuffix(" tgw "))
        // Where nothing was turned down, it is corrected.
        let other = hostLike("so ")
        other.typeNotifying("tgw ")
        #expect(other.text == "so the ")
        #expect(TypingEngine.isWithinOneEdit("tge", "tgw"))
        #expect(TypingEngine.isWithinOneEdit("fleksy", "flesy"))
        #expect(TypingEngine.isWithinOneEdit("flesy", "fleksy"))
        #expect(!TypingEngine.isWithinOneEdit("fleksy", "flesh"))
    }

    @Test func aChangeOfCaseUndoneOnTheWayToDeletingIsntRemembered() {
        let h = EngineHarness(text: "so ")
        h.type("i ")
        #expect(h.text == "so I ")
        h.engine.backspace()
        #expect(h.text == "so i")
        h.engine.backspace()
        h.type("i ")
        #expect(h.text == "so I ")
    }

    @Test func undoingACorrectionLearnsTheLettersAtOnce() throws {
        let resources = FixtureResources(extra: Self.extra)
        let h = hostLike("so ", resources: resources)
        let user = try #require(resources.userDictionary(for: .enNZ))
        tapFleksy(h)
        notifying(h) { h.engine.space() }
        #expect(h.text == "so flesh ")
        #expect(user.info(for: "flesh") == nil)
        h.backspaceNotifying()
        #expect(h.text == "so fleksy")
        h.typeNotifying(". ")
        #expect(h.text == "so fleksy. ")
        #expect(user.info(for: "fleksy")?.uses == DecoderTuning().learnedWordMinimumUses)

        // From then on the same taps spell it exactly.
        h.engine.flush()
        let decoder = SpatialDecoder(dictionary: try #require(resources.dictionaries[.enNZ]), language: .enNZ)
        decoder.applyUserDictionary(user.snapshot)
        let frames = Fixtures.frames(.enNZ)
        let best = decoder.decode(SpatialDecoderTests.taps("fleksy", frames: frames, offsets: Self.fleksyOffsets()), keyFrames: frames).first
        #expect(best?.word == "fleksy")
        #expect(best?.isExactMatch == true)

        // A new keyboard (nothing remembered in memory) keeps it from what was learned.
        let fresh = hostLike("so ", resources: FixtureResources(extra: Self.extra, folder: resources.folder))
        tapFleksy(fresh)
        #expect(fresh.state.selectedIndex.map { fresh.state.suggestions[$0] } == "fleksy")

        // The uses are taken back exactly, as any use is: picked up again and deleted.
        h.backspaceNotifying()
        h.backspaceNotifying()
        #expect(h.text == "so fleksy")
        notifying(h) { h.engine.swipe(.left) }
        #expect(h.text == "so ")
        #expect(user.info(for: "fleksy") == nil)
    }

    @Test func swipingBackToTheLettersLearnsThemAtOnce() throws {
        let h = EngineHarness(text: "so ", resources: FixtureResources(extra: Self.extra))
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        tapFleksy(h)
        h.engine.swipe(.right)
        #expect(h.text == "so flesh ")
        h.engine.swipe(.up)
        #expect(h.text == "so fleksy ")
        #expect(user.info(for: "fleksy")?.uses == DecoderTuning().learnedWordMinimumUses)
        #expect(user.info(for: "flesh") == nil)
        // Swiping on to the correction moves the uses back exactly.
        h.engine.swipe(.down)
        #expect(h.text == "so flesh ")
        #expect(user.info(for: "fleksy") == nil)
        #expect(user.info(for: "flesh")?.uses == 1)
    }

    @Test func lettersKeptWithoutAskingNeedThreeUses() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("zxcvb zxcvb ")
        #expect(user.info(for: "zxcvb")?.uses == 2)
        h.type("zxcvb ")
        #expect(user.info(for: "zxcvb")?.uses == 3)
    }

    @Test func aCorrectionTheKeyboardChoseRecordsNoUse() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("tge thisis ")
        #expect(h.text == "so the this is ")
        #expect(user.info(for: "the") == nil)
        #expect(user.info(for: "this") == nil)
        #expect(user.info(for: "is") == nil)
        // Chosen by the user (a swipe down then back, or a tap), it counts.
        h.type("tge ")
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        #expect(h.text == "so the this is the ")
        #expect(user.info(for: "the")?.uses == 1)
        h.type("tge")
        h.engine.space()
        #expect(user.info(for: "the")?.uses == 1)
        h.engine.selectSuggestion(at: 1)
        #expect(h.text == "so the this is the the ")
        #expect(user.info(for: "the")?.uses == 2)
        // Words typed exactly still count.
        h.type("help ")
        #expect(user.info(for: "help")?.uses == 1)
    }

    @Test func nothingIsLearnedFromAKeepWhereLearningIsOff() {
        var settings = KeyboardSettings()
        settings.learnNewWords = false
        let off = EngineHarness(text: "so ", settings: settings)
        off.type("tge ")
        off.engine.backspace()
        off.engine.space()
        #expect(off.text == "so tge ")
        #expect(off.resources.userDictionary(for: .enNZ)?.items().isEmpty == true)
        // The correction is still not chosen again for now.
        off.type("tge ")
        #expect(off.text == "so tge tge ")

        let literal = EngineHarness(text: "", traits: TextFieldTraits(keyboardType: .webSearch))
        literal.type("tge ")
        literal.engine.backspace()
        literal.engine.space()
        #expect(literal.resources.userDictionary(for: .enNZ)?.items().isEmpty == true)
    }

    @Test func swipeUpOnADictionaryWordDoesNothing() throws {
        // After a comma no word comes straight before, so swipes change the word in progress.
        let h = EngineHarness(text: "the quick, ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("brown")
        #expect(h.state.selectedIndex == 0)
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.notices.isEmpty)
        #expect(!user.isAdded("brown"))
        #expect(!h.feedback.contains(.wordAdded))
        #expect(h.text == "the quick, brown")
        // Nor on the word just committed.
        h.engine.space()
        h.engine.swipe(.up)
        h.engine.swipe(.up)
        #expect(h.notices.isEmpty)
        #expect(!user.isAdded("brown"))
        // A word the user did add is still removed with one swipe.
        user.add("ponga")
        h.engine.reloadUserDictionaries()
        h.type("ponga ")
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordRemoved("ponga"))
        #expect(!user.isAdded("ponga"))
    }

    @Test func addingNeedsASecondSwipeUpWithinFourSeconds() throws {
        // After a comma no word comes straight before, so swipes change the word in progress.
        let h = EngineHarness(text: "kia ora, ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        #expect(TypingEngine.addConfirmationInterval == 4)
        h.type("ponga")
        // The fixture corrects it; swipe up first goes back to the letters as typed.
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        #expect(h.notices.isEmpty)
        h.engine.swipe(.up)
        #expect(h.notices == [.swipeUpAgainToAdd("ponga")])
        #expect(!user.isAdded("ponga"))

        // Too late: the second swipe only asks again.
        h.clock.now += 5
        h.engine.swipe(.up)
        #expect(h.notices == [.swipeUpAgainToAdd("ponga"), .swipeUpAgainToAdd("ponga")])
        #expect(!user.isAdded("ponga"))

        // Any other input in between cancels it.
        h.engine.backspace()
        h.type("a")
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        let asked = h.notices.count
        h.engine.swipe(.up)
        #expect(h.notices.count == asked + 1)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        #expect(!user.isAdded("ponga"))
        h.engine.shiftTapped()
        h.engine.shiftTapped()
        h.engine.swipe(.up)
        #expect(h.notices.count == asked + 2)
        #expect(h.notices.last == .swipeUpAgainToAdd("ponga"))
        #expect(!user.isAdded("ponga"))

        // In time, it adds.
        h.engine.swipe(.up)
        #expect(h.notices.last == .wordAdded("ponga"))
        #expect(user.isAdded("ponga"))

        // The same for the word just committed.
        let live = EngineHarness(text: "kia ora ")
        live.type("ponga ")
        while live.state.selectedIndex != 0 { live.engine.swipe(.up) }
        live.engine.swipe(.up)
        #expect(live.notices.last == .swipeUpAgainToAdd("ponga"))
        live.engine.swipe(.up)
        #expect(live.notices.last == .wordAdded("ponga"))
        #expect(live.text == "kia ora ponga ")
    }
}

/// A correction undone with backspace is only remembered as turned down once the letters are
/// committed as typed, and only for that correction.
@MainActor
@Suite struct RejectedCorrectionTests {
    /// With learning off, so letters kept on purpose aren't learned as a word, and only the
    /// memory of turned-down corrections keeps them.
    private func withoutLearning() -> EngineHarness {
        var settings = KeyboardSettings()
        settings.learnNewWords = false
        return EngineHarness(text: "", settings: settings)
    }

    @Test func undoingOnTheWayToDeletingTheWordRemembersNothing() {
        let h = EngineHarness(text: "")
        h.typeNotifying("I said teh ")
        #expect(h.text == "I said the ")
        // The first backspace puts "teh" back; the rest delete it.
        for _ in 0..<4 { h.backspaceNotifying() }
        #expect(h.text == "I said ")
        h.typeNotifying("teh ")
        #expect(h.text == "I said the ")
        // Nor for letters one different.
        let near = EngineHarness(text: "")
        near.typeNotifying("I said teh ")
        for _ in 0..<4 { near.backspaceNotifying() }
        near.typeNotifying("tej ")
        #expect(near.text == "I said the ")
    }

    @Test func undoingThenKeepingTheLettersRemembersIt() {
        let h = withoutLearning()
        h.typeNotifying("I said teh ")
        h.backspaceNotifying()
        #expect(h.text == "I said teh")
        h.typeNotifying(" and teh ")
        #expect(h.text == "I said teh and teh ")
    }

    @Test func changingTheLettersAfterAnUndoRemembersNothing() {
        // "teh" undone, then edited to "tex" and kept: "the" isn't turned down for "tex", which
        // would keep "teh" from being corrected later (it is one letter away).
        let h = withoutLearning()
        h.typeNotifying("I said teh ")
        h.backspaceNotifying()
        h.backspaceNotifying()
        h.typeNotifying("x")
        #expect(h.text == "I said tex")
        for _ in 0..<h.state.suggestions.count where h.state.selectedIndex != 0 {
            h.engine.swipe(.up)
            h.engine.documentDidChange()
        }
        h.typeNotifying(" and teh ")
        #expect(h.text == "I said tex and the ")
    }

    @Test func undoingACorrectionTheUserChoseRemembersNothing() {
        let h = withoutLearning()
        h.typeNotifying("I said teh ")
        // A swipe down and back up chooses "the" on purpose.
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text != "I said the ")
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(h.text == "I said the ")
        h.backspaceNotifying()
        #expect(h.text == "I said teh")
        h.typeNotifying(" and teh ")
        #expect(h.text == "I said teh and the ")
    }

    @Test func onlyTheCorrectionTurnedDownIsBlocked() {
        let h = EngineHarness(text: "")
        h.engine.rememberRejection(typed: "Fleksy", correction: "Flesh")
        #expect(h.engine.correctionWasRejected(typed: "fleksy", best: "flesh"))
        // One letter different, with the same best guess.
        #expect(h.engine.correctionWasRejected(typed: "flekst", best: "flesh"))
        // Another correction for the same letters is still allowed.
        #expect(!h.engine.correctionWasRejected(typed: "fleksy", best: "flash"))
        #expect(!h.engine.correctionWasRejected(typed: "fleksy", best: nil))
        // Two letters different is not covered.
        #expect(!h.engine.correctionWasRejected(typed: "flekxt", best: "flesh"))
        // Both corrections can be turned down for the same letters.
        h.engine.rememberRejection(typed: "fleksy", correction: "flash")
        #expect(h.engine.correctionWasRejected(typed: "fleksy", best: "flash"))
        #expect(h.engine.correctionWasRejected(typed: "fleksy", best: "flesh"))
    }
}
