# flykType architecture

flykType is a gesture-driven iOS keyboard: you tap roughly where letters are and the spatial autocorrect works out the word, then swipe to accept, delete or change it. It is an original, clean-room implementation. No code, artwork, data or text from any other keyboard is used.

## Parts

| Path | What it is |
|---|---|
| `Packages/KeyboardCore` | Swift package with all logic that doesn't need UIKit: layouts, key geometry, gesture classification, dictionaries, the spatial decoder, the typing engine, emoji data and settings. Tested with `swift test` on the Mac. |
| `Keyboard/` | The keyboard extension (UIKit). Draws keys, turns touches into gestures and passes them to the typing engine. |
| `App/` | The container app (SwiftUI): setup guide, settings, colours and font, learned words. |
| `Assets/` | Bundled into both the app and the extension: `Dictionaries/`, `Bigrams/`, `Emoji/`, `Fonts/`, `Licences/`. (A top-level folder named `Resources` breaks iOS bundles, so it is `Assets`.) |
| `Tools/` | Python scripts that build the dictionary, word-pair and emoji files from open data. Run by hand, not at build time; their output is committed. |
| `project.yml` | XcodeGen spec. `FlykType.xcodeproj` is generated and not committed. |

## Gestures

Swipes are made anywhere over the letter keys. A touch that moves less than about 18 pt is a **tap**, however long it is held, unless the key has alternates and is held still for 0.45 s, which opens the alternates bubble. A movement within 35° of one direction is a **swipe**, even after a pause, if it covers 30 pt or more left or right, or 40 pt or more up or down (so a tap that drifts upward isn't read as a swipe up). On a key that only types a character (letters, digits, symbols and the full stop), a quick touch (under 0.3 s) that drifts 18 pt or more but ends short of a swipe in its direction is still a tap on the key and at the point where it went down, so fast typing doesn't lose letters; it keeps its popup like any typed letter. A slower one, or one that went as far as a swipe before coming back, does nothing. A move of 30 pt or more that is too diagonal for a swipe also does nothing. Keys that act (return, shift, 123 and the other page keys, the globe, emoji and backspace) never turn a drift into a tap, so a short flick that starts on return can't send a message. The space bar keeps its own rules: there a drifting touch that is neither a tap nor a swipe does nothing. When another finger lands, a finger still held still on a typing key (under 18 pt) types its key first, so letters stay in order. A finger that has drifted further may be starting a swipe ("k" at the start of a swipe right), so it is never typed early. Instead, while it is undecided (on a typing key, 18 pt or more but less than 40 pt from where it went down, and down less than 0.3 s; `TouchTracker.isUndecided`), whatever fingers that touched down after it do (taps, swipes, backspace, alternates, the space bar) waits in `TouchActionQueue`, and goes ahead in touch-down order as soon as it is decided: it lifts (its own tap or swipe goes first), goes 40 pt (a swipe; the waiting actions go then, and its swipe when it lifts) or reaches 0.3 s. So nothing waits more than 0.3 s, and nothing is dropped or done twice: a cancelled finger does nothing more and holds nothing back, and when the layout changes or the keyboard goes away whatever is waiting still goes ahead, in order (if one of those actions itself changes the layout, the ones after it still go ahead in order once it is done, not from inside it). Popups, pressed keys, haptics and the swipe glow still show at once.

| Gesture | Effect |
|---|---|
| Tap a letter area | Adds a tap point to the current word. The word shown is the decoder's best guess when the taps nearly spell it, otherwise the letters as typed (see "Keeping a typo as typed"). |
| Swipe right | Accepts the current suggestion and adds a space. With no word in progress, adds a space. |
| Swipe left | Deletes the word in progress; with none, deletes the previous word (and the space before it). Each further swipe deletes one more word. Deleting a correction the keyboard chose, straight after it, turns it down for those letters (see "Retyping and learning"). |
| Swipe left and hold | Keeps deleting words while the finger stays down, with Fleksy's rhythm: the first after 0.12 s held in a swipe-left position, then the next two 0.5 s apart, then 0.25 s, 0.14 s and every 0.1 s after that. Lifting the finger stops it and deletes nothing more. |
| Backspace straight after a corrected word | Undoes the correction, as Fleksy does: the word and its space go back to the letters as typed ("tge" corrected to "the ", backspace, "tge"; a split "helloworld" → "hello world " comes back whole), with the letters as typed selected and the other corrections still on offer. Any use recorded for it is taken back. A space then keeps the letters and learns them at once, and turns the correction down for those letters (see "Retyping and learning"), unless the user had chosen the correction themselves; swipe down picks a correction; typing on re-decodes. The same happens on the second backspace after "the. " (the first takes only the space). A case-only correction ("i" → "I") is undone too. Not after a word typed by tapping a prediction (chosen on purpose) or one kept as typed: there backspace just deletes the space and picks the word up again. |
| Swipe down | Next suggestion (replaces the word in the text). After punctuation, cycles through common punctuation. With no word in progress, picks up the word just before the cursor (see "Going back to change a word") and puts its first correction in its place. |
| Swipe up | Previous suggestion. When the selection is already on the exact letters typed (the leftmost item), swipe up **adds that word to the user dictionary**, or **removes it** if the user added it before. Adding takes two swipes: the first only shows "Swipe up again to add “word”" (in Russian when the keyboard is), and a second within 4 s (`TypingEngine.addConfirmationInterval`, on the engine's clock) adds it; any other input in between cancels, so a tap that drifts upward can't add a word by itself. Removing takes one swipe. A word the bundled dictionary already has (ignoring case) and the user didn't add is left alone, with no notice. With no word in progress, picks up the word just before the cursor and only shows its corrections, changing nothing. |
| Quick swipe on the space bar | Switches language (left or right through `enabledLanguages`). |
| Touch and hold the space bar, then drag | Moves the cursor one character per ~9 pt of drag. Letting go right after a word shows that word's corrections, as moving the cursor there in the text does. |
| Long-press a key | Shows its alternates (for example ā ē ī ō ū, ё, ъ). The key's own letter comes first and is pre-selected, so letting go without sliding types the plain letter. |
| Double-tap space | Types ". " when enabled. |
| Tap a word in the strip's top row | Types that prediction and a space (replacing the word in progress, if any). The bottom row can't be tapped. |

### Going back to change a word

Swipe down or up with no word in progress (no word being typed, just committed or just punctuated) picks up the word just before the cursor from the text, so a word typed earlier can still be changed, as Fleksy allows. Swipe down puts its first correction in its place; swipe up only shows the corrections. Further swipes step through them as for a word just committed, and back to the word as it was. It works for the last word ("browns " → "brown ") and for a word in the middle of the text with the cursor straight after it ("browns| fox"); only the text before the cursor is changed.

- **Which words:** letters, apostrophes and hyphens only, at most 24 characters, starting after a space, an opening bracket or quote, or the start of what the host shares, with the cursor straight after it or after one space. A host may cut what it shares in the middle of a word ("I like browns" shared as "owns"), so the start of the shared text only counts as the start of a word when the host has shared more than this before for the field, counted both in characters and in UTF-16 units (so it isn't cut at the host's limit, whichever way the host counts; an emoji is one character but two units), or when the word there is exactly one the keyboard committed lately; otherwise nothing is picked up. A change of field (the host's `documentIdentifier`, or where a document gives none, its keyboard type, content type or secure entry) shows the host has moved to another field even if the keyboard wasn't set up again: the word in progress, the longest context and the words committed lately are then forgotten. A change of return key or auto-capitals alone doesn't count, since apps change those while the user types (a send button that turns on once there is text). Not with a letter or digit straight after the cursor, nor glued to digits, full stops or other symbols, nor an address ("google|.com"). Never in sensitive or literal fields (passwords, codes, addresses, autocorrect off) or with text selected. Two words split from one run of taps aren't offered.
- **Its corrections:** the latest 20 words committed are remembered in memory only (never from sensitive or literal fields, and forgotten when the keyboard reappears), with their taps. A word still remembered comes back with them, so "brownfx" corrected to "browns" offers the letters as typed first and the word in the text selected. Any other word is read from its letters, each as a tap on the centre of its key, with the word as it is in the text first and selected. A word picked up again by deleting its space is read the same way when the text shows a correction.
- **Cursor inside a word** ("bro|wns"): the swipe first moves the cursor to the end of the word, then picks it up once the host shows the cursor there (at once, or when it reports a change within 0.5 s, `TypingEngine.pickUpWaitInterval`, on the engine's clock). Any other input, a report showing the cursor somewhere else, or the wait running out cancels it. The cursor stays at the end of the word. A word that was known to start where it does before the move still counts as starting there after it, even though the context is then longer than any the host has shared before (the first word of the text).
- **Shown when the cursor lands:** when the user moves the cursor (in the text, or by letting go of the space bar) to straight after a word, the bottom row shows that word's corrections without changing the text, so swipes change it as above (swipe up there then steps back, or on the word as it was asks to add it, as for a word just committed). The word is decoded again only when it changes.
- **Hosts that lag behind the space bar** (`CursorMove`): some hosts share the text from before the space bar's last move for a moment, and while catching up may report the states in between. So the engine works out the context it expects after each move from its own (moving left by n characters takes the last n off the text before the cursor; moving right adds the first n of the text after it), and also works out the move's size in UTF-16 units from that (so emoji count right). Every point of a run of moves (where it started, and where each move should have left the cursor) is kept as its trail. While the host shows a point on the trail without showing the move (below), the next move starts from where the last one should have left the cursor rather than from what the host shows; anything else the host shows is the user moving the cursor (tapping in the text, say), and the next move starts from that. No word is shown or picked up (a swipe down or up changes nothing) until the host's context matches the expected one, as far as the host shares it, and no earlier point of the trail agrees with it too (a host that cuts its context short may otherwise show a stale context that agrees as far as it goes). A host that shares no before-context (nil) is taken to be at the start of the text only if it shares text after the cursor; one that shares nothing either side shows nothing. A move past what the host shares expects only text not yet seen, of the right length (a host that cuts its context at the start of a sentence or the end of a line, say): the cursor stopping at the end of the text, or the start, can't be told from a host that hasn't shown the move yet, so a drag past the end shows nothing, and where the cursor is after it isn't known until the host shows something new. Once the space bar lets go, a fresh report is read at once: something the host hadn't shown last, with some text, that no point of the trail agrees with (the user tapping in the text, or the host at last catching up somewhere no move expected). If the host still doesn't show the move after 0.5 s (`pickUpWaitInterval`), the last thing it showed until then, and anything on the trail, is never read; a fresh report still is. Typing, tapping a key or a swipe left or right ends the wait, since the engine's own checks then apply.
- **Safety and learning:** every change replaces only the text just before the cursor, and only while it still shows the word; otherwise nothing is changed and the word is forgotten. After a space-bar move, a host may also report a stale context after showing the move (out of order), so for 2 s after the host showed it (`shownMoveInterval`), until the user types, taps a key or drags again, a swipe changes the text only if the host shares just the context it showed the move with (or the one the engine's own last change left), and no earlier point of the trail agrees with it; otherwise the corrections stay shown but the text isn't changed. This is checked as the swipe changes the text, not only when the host reports. A report that no point of the trail agrees with is the user moving the cursor, and ends this at once. A swipe inside a word moves the cursor to the word's end from what the host showed then, and its pick-up then waits for the text before the cursor to end with the word, as above. A correction chosen this way counts as the user's choice, and a remembered word's earlier use moves to it. Swiping back to the word as it was in the text is only looking: it counts as it did before it was picked up (a word read from the text, not at all), and isn't a keep of the letters as typed. For a word committed lately whose letters as typed differ from the text ("teh" corrected to "the"), the first item is those letters, and swiping back to them is a keep on purpose, learned at once as for a word just committed. Backspace after a picked-up word just deletes (it doesn't undo it); swipe left deletes it and takes back its use.
- **Known limits:** the engine only refuses; it never guesses where a lagging host's cursor is. So a drag past the end (or start) of the text shows nothing; after a drag on a host that lags, swipe down may only show the corrections row, or nothing, until the host shows the move; and a tap in the text while the space bar still holds the cursor isn't read until the host reports something new after it lets go. Past 2 s, a host that is still sharing a stale context from before the move is trusted like any other (the engine's usual check that the text before the cursor shows the word still applies). Swipe left and right after a drag rely on the engine's usual checks only.

A recognised swipe lights the whole middle row of letters (the a–l row in English, with or without the number row) with a full-width accent band whose top and bottom edges soften, timed on Fleksy's: it comes on at 70% at once, reaches its peak over about 0.18 s and fades out over about 0.18 s (0.4 s in all). Each word of a held swipe left lights it again from wherever it is, so it stays lit while words are deleted quickly. No trail is drawn. A pressed key's highlight eases in over 50 ms and fades out over 0.2 s, the same in every key style: with outlines it is the pressed key colour over the whole cap, without outlines a soft rounded shape behind the label. Each finger's key popup appears at once, fully shown, and after a tap stays until it has been up 0.2 s, then fades over 0.15 s while sinking and shrinking a little (about 0.35 s in all, measured from Fleksy), so fast typing leaves a short trail of fading letters; a swipe makes it go at once. With Reduce Motion, popups still stay their 0.2 s but vanish without fading, pressed keys go at once and the glow is fainter and only fades.

Haptics (`KeyboardSettings.haptics`): Off, Light or Normal. Off means no haptics at all; Light uses softer taps and a light bump for gestures. They need Full Access. Settings from older builds map `hapticFeedback` true/false to Normal/Off, and `hapticFeedback` is still written for them.

### URLs, emails and full stops

Typing a full stop must not break web addresses or email addresses.

- In URL, email and web-search fields (`UIKeyboardType.URL`, `.emailAddress`, `.webSearch`), and whenever autocorrect is off for the field: no autocorrect, no auto-space, no auto-capitalising, and the full stop is typed as is.
- A token that looks like an address (contains `://`, `www.`, `@`, or a dot followed by letters) is never autocorrected or learned. `@`, `/` and `:` typed inside a token keep it as typed, with no space.
- Long-press on the full stop key in URL and email fields offers `.co.nz`, `.nz`, `.com` and similar.

In ordinary fields the full stop straight after a word depends on `KeyboardSettings.spaceAfterFullStop`:

- **On (the default):** the full stop ends the sentence. The word is accepted (with its correction, as a comma does), ". " is typed and the next word gets a capital. Swipe-down still changes the full stop to other punctuation. Not after a token that is already kept as typed or looks like an address (`www`, so "www." stays), and never after digits ("3.5" is typed as is).
  - **After a single letter** the full stop stays in the token with no space, so abbreviations type straight through and are kept as typed: "e.g.", "i.e.", "a.m.", "U.S.". A single letter with a full stop is an initial or abbreviation and is kept as typed ("John S. Smith"); only its case may change ("i." → "I."). The trade-off: a sentence ending in a one-letter word ("plan B.") gets no automatic space; the space tapped then ends the sentence as usual. "e.g. " and other single letters with full stops between them (also in brackets or quotes, "(e.g. ") don't start a new sentence, so the next word gets no automatic capital, and an automatic capital at their start is kept ("E.g.").
  - **Backspace** straight after that ". " takes away **only the space** (and the automatic capital), leaving "word.". A second backspace takes the full stop too and, as deleting the space after a word does, puts back the letters as typed if the word was corrected, or else picks the word up again.
  - **Letters, digits or symbols** typed after "word." carry on the token as an address: the word goes back to the letters as typed (an address is never autocorrected), its use is taken back, and the whole token is kept as typed. So "google", full stop, backspace, "com", space gives "google.com ". A space, punctuation or anything else after "word." is typed as usual.
  - **Swipe left** straight after "word. " (or "word." once backspace took the space away) deletes only the punctuation; a second swipe left deletes the word as committed, both words of a split, and takes back its use.
  - The same backspace and swipe left work after a full stop typed after an accepted word ("word ." → "word. ") and after a double-space full stop.

In every mode, a space tapped straight after punctuation the keyboard followed with a space (". ", ", ", "? ", the double-space full stop) is swallowed once, since the space is already there: "hello", full stop, space gives "hello. ". A second space types a space. Only while the text before the cursor is exactly as the keyboard left it: after the user moves the cursor or the app changes the text, a space is a space. Swipe-down and backspace still work on the punctuation after a swallowed space. A space after an automatic ") " or "” " is not swallowed.

Swipe left straight after a word and the punctuation the keyboard typed after it ("word, ", "word. ", also after swipe-down changed the mark or a space was swallowed) deletes the word as committed (both words of a split), the mark and the space, and takes back the word's use.

After digits, "." ":" and "," get no automatic space, so numbers such as "3.5", "3,5" and "1,000" are typed as is.
- **Off:** a full stop tapped inside a token (no space before it) keeps the token as typed, adds no space and commits nothing until the token ends, so addresses can be typed straight through; on space, the word before the full stop is corrected as usual ("wprd." then space → "word. ").

## Look

### Suggestion strip

The strip has two rows. Only the top row (34 pt portrait, 30 pt landscape) takes height above the keys; the corrections row (22 pt portrait, 20 pt landscape) lies over the top of the key area and lets touches through to the keys. With separate or joined caps, the first row's caps start 2 pt below it (`KeyboardMetrics.correctionClearance`; joined first-row caps start at the key's top while their touch areas still reach the top of the key area), so the capsule touches neither the line above nor the keys; without outlines there are no caps, and the corrections lie over the top of the first row as Fleksy's do. The top row's key popups are kept inside the keyboard, so with the slimmer strip they cover more of the pressed key's top.

- **Top row, predictions:** up to three words, best in the middle and a little bolder, in equal slots centred on the strip. With no word in progress they are the likely next words after the previous word (or at the start of a sentence), from the bundled word-pair data; nothing typed is recorded for this. While a word is being typed they are completions of it: likely next words that start with the letters typed (or with the start of the best two corrections, since taps are rough), then the most common dictionary words that do. Blocked and offensive words are left out, and nothing is predicted in sensitive, address or autocorrect-off fields. After a word the word-pair data has fewer than three next words for (a rare word, or one it doesn't know, such as "browns"), the empty slots are filled from a short list of common words (English: and, is, the, to, in, I; Russian: и, в, не, на, что), never the word just typed or a blocked word; not at the start of a sentence, nor after a number or an address. Tapping one types it and a space.
- **Bottom row, corrections (13 pt text):** what swiping down and up step through, with the letters as typed first. It can't be tapped: touches on it go to the keys underneath. The selected word, in a soft capsule of the accent colour at 30% (16 pt tall portrait, 14 pt landscape, with room above and below) and in the text colour, is always at the strip's centre, with the others at their natural widths either side (so with the best guess selected, the letters as typed sit just to its left). Swiping down or up slides the whole row in a 0.18 s ease so the new selection lands under the capsule, and the two words' colours cross-fade over the same time; words that go past the edges fade out over the last 28 pt. With Reduce Motion the row moves instantly.

A one-pixel hairline in the theme's text colour at low opacity (`KeyboardStyle.divider`) runs along the bottom of the top row, above the keys and the corrections, in every theme and key style. It stays put on the quick inserts page and during emoji search, which use the top row's height.

A sideways drag on the strip moves the pages with the finger; letting go past 24 pt or with a flick finishes the switch to quick inserts (or back) with a 0.2 s spring that carries on at the finger's speed, otherwise the pages spring back. Quick inserts are centred only when they all fit.

### Key size and style

`KeyboardSettings.keyScale` (0.85–1.4, default 1.1; out-of-range values are clamped when set or decoded) multiplies the row pitch (54 pt portrait, 40 pt landscape at 1.0), the letter labels (23 pt at 1.0) and, more gently, function-key symbols, small labels and the key popup. It never changes the keyboard's width, the strip height or which rows are shown. The Look tab offers named sizes (`KeySizePreset`: Compact 90%, Standard 100%, Large 110%, Extra large 125%, Huge 140%) above a slider in 5% steps; a preset is only a value of `keyScale`, and any other value is shown as a custom size. The whole keyboard (strip and keys) is capped at 48% of the screen height in portrait and 55% in landscape; if the setting would go past that, a smaller scale is used (`KeyboardMetrics.effectiveKeyScale`).

`KeyboardSettings.keyStyle`:

| Style | Drawing | Layout metrics |
|---|---|---|
| Separate | Rounded caps with a thin edge underneath. | Standard gaps and insets. |
| Joined | Square caps that fill each key's whole touch area (so short rows such as a–l reach the screen edges), divided by one-pixel lines in the board colour. Labels stay centred on the key's own frame. Function keys keep their own fill, so the grid has two tones. | No gaps and no insets. |
| No outlines | No caps: labels sit on the board. Function keys show only a dimmed symbol, the space bar only its language. The active shift and action return key still get a fill, a pressed key gets a soft rounded highlight behind its label, and popups still show. | Standard gaps and insets. |

`KeyboardSettings.shadeAlternateRows` (Look tab, "Shade alternate rows"; off by default) puts a full-width band, the board colour moved a little towards the text colour (`KeyboardStyle.rowShade`, so lighter on a dark board and darker on a light one), behind every second row counting up from the bottom row, which is shaded. Every page shares the bottom row (123, space, return), so it looks the same on the letters and symbol pages whether or not the number row is on: without the number row the shaded rows are the bottom row and a–l; with it, also the number row; on the symbol pages, the bottom row and the second row of symbols. Each band runs from the top to the bottom of its row's touch area, so bands and unshaded rows meet with no gap. Joined caps cover the band, so in that style the caps of shaded rows are tinted instead. The in-app previews honour it.

The bottom row is built on the columns of the row above it, so its edges line up with that row's in every style: en-NZ is `123` 1.5, emoji 1, space 5, full stop 1, return 1.5 (with a globe key: 123 1.5, globe 1, emoji 1, space 4, full stop 1, return 1.5); ru-RU is 1, 1, 7, 1, 1 (with a globe: 1, 1, 1, 6, 1, 1). The symbol pages use the same bottom row.

In English every letter row fills the full width, as Fleksy's does: ten keys on top, then nine wider keys (10/9 units each) in the a–l row and in the shift, z–m, backspace row. The bottom row's keys sit under them (page key under shift, emoji under z, full stop under m, return under backspace), with the space bar filling the rest. Russian keeps its 11/11/9 rows.

Whatever the style, `LayoutGeometry` makes touch areas tile the whole key area, and the frames the view draws are the frames passed to `TypingEngine.updateLayout`, so decoding always matches what is on screen.

## Data formats

### Dictionary file (`.fkd`, little-endian, version 1)

One file per language, `Assets/Dictionaries/<language>.fkd` (`en-NZ.fkd`, `ru-RU.fkd`). It is designed to be memory-mapped, so the keyboard opens it with no parsing. A keyboard extension is killed above roughly 60 MB of memory.

**Key form:** the word lowercased, with diacritics folded to the base key (`ā→a`, `é→e`, `ё→е`, `ъ→ь`), and apostrophes and hyphens removed (`don't→dont`, `whānau→whanau`). Only letters on that language's layout remain. Words whose key form contains other characters are left out.

```
Header, 64 bytes
  0   4  magic "FKD1"
  4   4  u32 version = 1
  8   4  u32 wordCount
 12   4  u32 maxKeyLength          (in Unicode scalars)
 16   4  u32 lengthIndexOffset
 20   4  u32 entriesOffset
 24   4  u32 sortedIndexOffset
 28   4  u32 stringPoolOffset
 32   4  u32 stringPoolSize
 36  16  locale, UTF-8, zero-padded ("en-NZ")
 52  12  reserved, zero

Length index: (maxKeyLength + 1) × { u32 firstEntry, u32 count }
  Entries are grouped by key-form length. Within a length, highest frequency first.

Entries: wordCount × 12 bytes
  u32 displayOffset   into the string pool (UTF-8, as shown to the user: "don't", "Māori")
  u32 keyOffset       into the string pool (UTF-8 key form: "dont", "maori")
  u8  displayLength   bytes
  u8  keyLength       bytes
  u8  frequency       0–255, logarithmic; 255 = most common
  u8  flags           bit 0: has capital letters in display form (proper noun or acronym)
                      bit 1: offensive; only offered when it is an exact match of the taps
                      bit 2: NZ-specific addition

Sorted index: wordCount × u32 entry numbers, ordered by key-form bytes then frequency (desc),
  for binary-search lookup of exact key forms.

String pool: UTF-8 bytes.
```

Several entries may share a key form (`dont` → "dont", "don't"; `maori` → "Māori"). Frequency for a given word is the number of times in a large corpus mapped to `round(255 × log(count) / log(maxCount))`, minimum 1. The corpus is lowercased, so a capitalised twin of a lowercase word is ranked lower (about a hundredth as high in English, a tenth in Russian). The en-NZ build also drops two-letter abbreviations and symbols, lowercase forms with no vowel, lowercase Roman numerals, and all-capitals and mixed-case twins, apart from a listed few (`Tools/SOURCES.md` has the rules).

### Word-pair file (`.fkb`, little-endian, version 1)

One file per language, `Assets/Bigrams/<language>.fkb` (`en-NZ.fkb`, `ru-RU.fkb`), built by `Tools/build_bigrams.py` from Tatoeba sentences and read by `BigramModel` (`BigramWriter` writes the same bytes, for tests). For each previous word it lists the words most likely to come next, best first, so the keyboard can predict the next word and rank corrections by what came before. Like the dictionary it is memory-mapped and opened with no parsing; lookups are a binary search. `BigramModel` checks every offset, range and word number when it opens a file and rejects a damaged one with `DictionaryError`.

The previous word is stored by its key form (see above), so case, accents and apostrophes don't matter ("I", "i"; "don't", "dont"; "ещё", "еще"). The empty key form stands for the start of a sentence, so the first word of a sentence can be predicted too. Next words are stored in the dictionary's display form ("I", "don't", "Māori"); every one is in that language's `.fkd` file and none is flagged offensive.

```
Header, 64 bytes
  0   4  magic "FKB1"
  4   4  u32 version = 1
  8   4  u32 contextCount           (previous words, including the start of a sentence)
 12   4  u32 wordCount              (different next words)
 16   4  u32 pairCount
 20   4  u32 contextsOffset
 24   4  u32 wordsOffset
 28   4  u32 pairsOffset
 32   4  u32 stringPoolOffset
 36   4  u32 stringPoolSize
 40  16  locale, UTF-8, zero-padded ("en-NZ")
 56   8  reserved, zero

Contexts: contextCount × 12 bytes, in strictly increasing order of key-form bytes
  (so the start of a sentence, with the empty key, comes first), for binary search
  u32 keyOffset       into the string pool (UTF-8 key form of the previous word; "" = start)
  u8  keyLength       bytes
  u8  pairCount       1–255 next words for this previous word
  u16 reserved, zero
  u32 firstPair       index of its first pair; its pairs are consecutive

Words: wordCount × 12 bytes, ordered by display-form bytes
  u32 displayOffset   into the string pool ("don't", "Māori")
  u32 keyOffset       into the string pool ("dont", "maori")
  u8  displayLength   bytes
  u8  keyLength       bytes
  u16 reserved, zero

Pairs: pairCount × u32, grouped by context; within one, score descending, then display bytes
  bits 0–23   word number (into Words)
  bits 24–31  score 1–255

String pool: UTF-8 bytes. Each context key, then each word's display and key form, each
  string written once and shared by every later use.
```

**Score:** how often the next word followed the previous word, as a probability on a log scale: `score = round(255 + 51 × log10(p))`, clamped to 1–255, so `p = 10^((score − 255) / 51)`. 255 is certain, 204 is 1 in 10, 1 is about 1 in 100,000, and a stored value is within about 2.3% of the real one. `p` is the number of times the pair was seen divided by the number of times the previous word was followed by any dictionary word (including the left-out ones below), so the scores of one previous word add up to less than 1.

**How the files are built:** sentences are split into words at spaces and punctuation; a word followed by `.`, `!`, `?` or `…` ends a sentence ("Mr." and similar don't), and other punctuation, numbers and words not in the dictionary break the chain, so no pair spans them. Each word is matched to its dictionary entry: the same spelling if there is one, otherwise ignoring case, otherwise ignoring accents and ё ("maori" → "Māori", "еще" → "ещё"); at the start of a sentence the more frequent of a capitalised and a lowercase twin is used ("Will" → "will"). Pairs seen fewer than 3 times are dropped, and each previous word keeps its 8 most frequent next words. Tatoeba's stock names and places ("Tom", "Mary", "Boston", "Том") are so common in its sentences that they are never predicted (`Tools/data/bigram-skip-<lang>.txt`), though they still count as a previous word. Rebuilding from the same sources gives the same bytes.

### User dictionary

Learned and user-added words, per language, as JSON in the App Group container: `UserDictionary/<language>.json` → `{"version":1,"words":{"<display form>":{"added":bool,"blocked":bool,"uses":int,"lastUsed":<unix seconds>}}}`. `added` words are suggested even if missing from the bundled dictionary; `blocked` words are never suggested. Both the app and the keyboard read and write it, with file coordination. Each keeps its changes as a list of operations until they are saved, and merges them into the latest file when saving.

Erasing, deleting every word and deleting learned words also write markers at the top level: `erasedAt` and `learnedClearedAt` (Unix seconds, with fractions) and `generation` (a counter that goes up with each of these). A copy with unsaved changes drops, when it next reloads or saves, every change made before an `erasedAt`, and every use made before a `learnedClearedAt` of a word that isn't added or blocked (deleting learned words keeps those, with their counts). A change is dropped only if it is older than the marker by both measures: made before that time, and stamped with an older generation. So a clock that was wrong when the marker was written can't stop learning afterwards. Each clear sets its marker to its own time, so a marker written by a clock that was ahead is replaced by the next clear. Unsaved changes carry a sequence number, and a save removes exactly the ones it handled. Files without markers (from earlier builds) read as before; a marker that isn't a valid number is ignored. The version stays 1, because older readers ignore the extra keys.

- A single bad entry is skipped, and so is any word longer than 64 characters. `uses` is clamped to 0–1,000,000 and never overflows; a `lastUsed` that is negative or not a finite number reads as 0, and one too large for `Int` is clamped.
- A file that exists but can't be read (no permission, larger than 4 MB, not valid JSON) or has a newer `version` is never overwritten: changes stay in memory and the app says so. Only a file that doesn't exist reads as empty.
- When a swipe changes a word just committed, or the word is picked up again by deleting its space and committed again, the use recorded for the earlier choice is taken back, so a word is counted once. A word picked up again and then deleted (by swipe or letter by letter) has its use taken back too.

**Retyping and learning.**

- A correction the keyboard chose on its own records no use: only words typed exactly or chosen by the user (kept as typed, or picked with a swipe, a tap or a prediction) are counted. So a wrong correction the user doesn't notice ("humps" for "jumps") doesn't make itself likelier.
- Letters kept as typed because no correction was close need `learnedWordMinimumUses` (3) uses before they are offered as a word, so junk typed twice isn't learned. Letters the user keeps on purpose (undoing a correction with backspace, or swiping or tapping back to them) are given enough uses at once to reach it, so "fleksy" is an exact match from then on. The uses are recorded with their count, so a swipe or delete takes back exactly that many.
- Use lifts a word's frequency term at most to an added word's (frequency 200): `boost = min(useBoost, max(0, (200 − frequency) × frequencyWeight))`. A rare word used often can rival an added one; a common word ("know", 205) gains nothing.
- **Turned-down corrections** are remembered in memory only (never saved, the latest 32), as the letters typed and the correction: when the user undoes a correction the keyboard chose with backspace and then commits the letters as typed (not at the undo itself, which may only be on the way to deleting the word and typing it again; and only if they are still the letters it was undone for, so "teh" undone, edited to "tex" and kept turns nothing down), or swipes left straight after a correction the keyboard chose. Undoing a correction the user chose (by a swipe, a tap or a prediction) remembers nothing. A later word whose best guess is that correction, with the same letters (ignoring case) or one letter different, is kept as typed, with the correction one swipe down; another correction for those letters can still be chosen. Not for a change of case only ("i" → "I"). This works whether or not learning is on.
- All of this stays behind `learnNewWords`, the field's `allowsLearning` and the sensitive-field rules above.

**What is never learned.** Words are not learned in URL, email, web-search, autocorrect-off or phone/name keyboards, nor in fields whose content type is email address or URL. Fields marked as secure entry, or with a password, new password, user name, one-time code or credit card content type, are *sensitive*: they are typed exactly as tapped (no autocorrect), show no suggestions, and nothing typed there is recorded by any route (committing, re-committing, swipes or swipe-up to add). The extension reads `textContentType` and `isSecureTextEntry` from the text document proxy; iOS normally switches to its own keyboard in secure fields anyway.

**Without the shared container.** Without Full Access the keyboard can't write to the App Group container, and in an unsigned build the container may not exist. The keyboard then keeps learned words, use counts and recent emojis in memory only, writing nothing to disk, and a swipe-up add reports that the word couldn't be saved. Earlier builds kept these in the extension's own `Application Support/flykType` folder instead; when the shared container is available, anything left there is merged into the shared files and the old files are deleted. After merging a language's words, a marker (`LegacyMigration/<language>.done` in the shared container) is written before the old file is deleted, so if the delete fails the words are never merged (and their uses counted) a second time; an old file found after the marker exists is deleted without merging. An old file last changed at or before the shared file's `erasedAt` is deleted without merging, so words erased in the app don't come back when Full Access is turned on later; one changed at or before `learnedClearedAt` contributes only its added and blocked words. The app's Words tab shows a notice when it has no shared container.

**Clearing.** The Words tab can delete learned words, clear recent emojis, or erase all keyboard data (added, learned and blocked words in every language, and recent emojis; quick inserts and appearance settings stay). Erasing replaces each word file with one that has no words and an erase marker (see above), rather than deleting it, so words the keyboard or the practice area typed just before but hadn't saved don't come back.

**Change notifications.** Two Darwin notifications tell the other process to re-read shared data. `app.flyktype.settingsChanged` is posted whenever settings (including quick inserts) are saved, by the app or by the keyboard when it remembers the language chosen on the space bar; the keyboard then re-reads only the settings. `app.flyktype.wordsChanged` is posted by the app after it adds, blocks, unblocks, deletes or erases words or clears recent emojis; the keyboard then re-reads every language's words and the recent emojis. It also re-reads all of these whenever it appears.

### Quick inserts

Quick inserts (`[QuickInsert]`: label and text, such as an email address or phone number) are kept as one generic password item in the Keychain, as JSON, not in the App Group settings: service `app.flyktype.quickInserts`, account `quickInserts`, readable after first unlock (not limited to this device, so an encrypted backup restores them). The access group is shared by the app and the keyboard: both entitlements files list `$(AppIdentifierPrefix)$(FLYK_KEYCHAIN_GROUP)` (`FLYK_KEYCHAIN_GROUP` is `$(FLYK_BUNDLE_ID).shared`, set in `Config/Base.xcconfig`), and both Info.plist files carry the same value as `FlykKeychainGroup`, read at run time. The prefix is only filled in for signed builds. When the value has no prefix (the unsigned release IPA, which whoever installs it re-signs), and always on the simulator, `SharedKeychainItem` finds the prefix itself: it adds a throwaway item (fixed name, so one left by an earlier run is removed first) without naming a group, reads which group it went in (the default group's name starts with the prefix), and deletes it. It then writes and deletes the throwaway item in `<prefix>.<FLYK_KEYCHAIN_GROUP>`; if that works, it names that group from then on. The write is the test because iOS may answer a read or delete in a group the build can't use with "not found" rather than an error. Otherwise, if the default group is itself the shared group (an unsigned simulator build), no group is named, and an item that ends up anywhere else is removed again. If neither works (such as each target having only its own group, which the other can't see), the Keychain counts as unavailable from the first load, before anything is written. A group that was found is kept for the life of the process. Nothing with the Team ID is written to any tracked file.

`SettingsStore` does this, through `QuickInsertStore`; the Security calls sit behind the small `KeychainItemAccess` and `KeychainBackend` protocols so tests use in-memory fakes. `KeyboardSettings` no longer writes `quickInserts` with the other settings, but still reads them from older settings.

- **Moving them.** When the app or the keyboard loads settings and finds quick inserts there, it reads the Keychain first and merges the two lists by `id` (the settings' copy wins where both have one, since it was saved while the Keychain couldn't be used), writes the result to the Keychain and, if that worked, removes only `quickInserts` and the deletion record from the latest settings (re-read, so a setting the other process saved meanwhile isn't lost). They are removed only if they are still what was merged; if the other process changed them meanwhile, they are left for the next load. A Keychain item that can't be decoded counts as the Keychain being unavailable, so it is never written over.
- **Saving.** A save writes quick inserts to the Keychain only when they changed and this copy's last load read the Keychain; otherwise they are kept in the settings, to be merged later. So a copy that couldn't read the Keychain never writes a partial or empty list over it. While they are kept in the settings, the ids of quick inserts deleted there are recorded too (`deletedQuickInsertIDs`, which older versions ignore), and the merge leaves those out of the Keychain's list, so a deleted one doesn't come back. The record is removed with the quick inserts once the merged list is in the Keychain.
- **Fallback.** If the Keychain can't be used (no entitlement, or the keyboard without Full Access), quick inserts stay in the settings as before, so nothing is lost, and the Quick inserts and Typing screens say so; the keyboard shows whatever it can read. A Keychain failure is remembered and the Keychain left alone until the app comes to the front again, or the keyboard appears again (`retryKeychain()`).
- **Deleting the app.** Keychain items outlive the app, so on the first run after a fresh install the quick inserts item is deleted. A fresh install means no settings and no install marker (`installChecked.v1`) in the App Group defaults; the marker is set once checked, by whichever of the app or the keyboard runs first. Settings already there (an upgrade) mean it isn't fresh. A fresh install is noted first (`quickInsertWipePending.v1`); if the delete fails, it is tried again later, and until it succeeds no copy reads or merges into the Keychain item, so settings saved meanwhile can't make it look like an upgrade. The Quick inserts screens only promise removal on deleting the app where this check can run. The keyboard only does this with Full Access, and neither does it without the App Group container, so a copy that can't see the shared settings never mistakes that for a fresh install.

### Emoji file (`Assets/Emoji/emoji.json`)

```json
{
  "emojiVersion": "17.0",
  "groups": [
    {
      "id": "smileys_emotion",
      "name": {"en": "Smileys & emotion", "ru": "Смайлики и эмоции"},
      "emojis": [
        {"e": "😀", "v": "1.0", "n": "grinning face",
         "k": {"en": ["face", "grin"], "ru": ["лицо", "улыбка"]},
         "t": true}
      ]
    }
  ]
}
```

`e` is the fully-qualified sequence, `v` the emoji version it arrived in, `n` the CLDR short name, `k` search keywords per language and `t` whether it takes skin tones (`"t": true` → the keyboard builds the five toned variants with U+1F3FB–U+1F3FF). The keyboard hides any emoji the system font cannot draw, so newer emojis appear by themselves as iOS adds them. Recently used emojis are kept in the App Group container (`RecentEmoji.json`), or in memory only when the keyboard has no shared container.

## Typing engine contract (KeyboardCore)

The extension talks to the engine through these types (exact names in the source):

- `TextDocument` protocol: mirrors the parts of `UITextDocumentProxy` the engine needs (`documentContextBeforeInput`, `documentContextAfterInput`, `insertText`, `deleteBackward`, `adjustTextPosition`) plus field traits (keyboard type, autocorrect and autocapitalisation types, return key type, content type and secure entry) and the host's `documentIdentifier` for the field. The extension adapts the real proxy; tests use an in-memory document.
- `TypingEngine`: takes key frames (`LayoutGeometry`), taps, key actions and gestures, edits the `TextDocument`, and publishes a `TypingState` (suggestions, selected index, shift state, current page and language) for the view to draw.
- Picking up a word (`TypingEngine.pickUpWordBeforeCursor`, `LiveWord.tail`): with no word in progress, swipe down or up treats the word just before the cursor as a word just committed, with `tail` ("" or " ") standing for what lies between it and the cursor. The extension calls `documentDidChange` on every `textDidChange` and `selectionDidChange`, and `beginCursorMovement`, `moveCursor(by:)` and `endCursorMovement` around a space-bar drag; a change the engine didn't make, or the end of a drag, shows the corrections for the word before the cursor.
- `GestureClassifier`: turns raw touch samples into taps, swipes, long-presses and space-bar gestures. Pure and tested.
- `SpatialDecoder`: scores dictionary words against tap positions using key-centre distance (Gaussian), word frequency, the user dictionary and a small allowance for an extra or missing tap or two neighbouring letters swapped. Forms that differ only in capitals are listed once, and names and acronyms carry a small penalty (not "I" forms, NZ words or words the user has used or added). An optional context score from the word-pair data (`TypingEngine.contextScorer`, up to +2.5 for a word that often follows the previous word) re-ranks the best candidates; it never adds a word the taps rank far lower.
- **Keeping a typo as typed** (`DecoderCandidate.typingCost`, `TypingEngine.correctionBudget`): every candidate carries its typing cost, what the nearest keys score on the taps less what the word's letters score, with any extra-tap, missing-letter or swap cost (one tap on the centre of a neighbouring key costs about 2, a swap 3, a missed letter 4, or 1.5 for one of a doubled pair). Frequency, context and the user's boosts don't count. The engine chooses the best-scoring candidate whose cost is within the budget for the number of taps (1 tap: 2.5; 2: 4.5; 3 or more: the larger of 5.5 and 1.5 + 0.9 per tap); if none is, the letters as typed stay selected, so space, swipe right and a full stop keep them ("fleksy", "intwntikalm", "brownfx"), while "tge", "teh", "becuase", "shoukd", "qyicj" and "hwllp" are still corrected and "jmps" becomes "jumps", not the commoner "know". Candidates within the budget are listed first, by score, then the rest, so swipe down from the letters as typed reaches the best guess. A word with every tap on the centre of a neighbouring key ("yjod" for "this") is no longer corrected unasked; taps between keys cost far less. On the real dictionary this changes what is chosen in under 1% of noisy trials (very sloppy taps: 92.2% to 91.7% right).
- **Two words run together** (`SpatialDecoder.bestSplit`): the taps can also be read as two words with the space forgotten ("thisis" → "this is", "helloqorld" → "hello world"). Every split point divides the taps in two; each side is matched against words of exactly its length (one pair of neighbouring letters may be swapped), using only words at least `splitMinimumFrequency` (100) common, one-letter words at least `splitOneLetterFrequency` (200, so only "a", "I" and the like), and never names, acronyms, offensive or blocked words. The pair scores both sides' spatial and frequency terms, one exact-match bonus if both sides are exact, the context score for the first word and a word-pair score for the second after the first, less `splitPenalty` (14). Each word carries its own frequency term, so the penalty stands for the second word's share of the corpus (about 10 in these units) plus the odds against a forgotten space. A split must also look like a forgotten space rather than a typo, or it isn't offered at all: one word must be close to its taps (typing cost at most `splitCloseCost`, 1.0, a tap a quarter of a key into the next key), and the other close too, or at least 4 letters long with a cost of at most 3 (one key off or one swap). A one-letter word must also make a pair the word-pair data knows, so "ause" isn't "a use". This rules out "intentioakcks" → "intentions cos", "humosvsr" → "bumps get" and "thwwui" → "the who", while "helloworld", "thequick", "thisis" and "helloqorld" still split. Measured on the real dictionary: 84% of run-together pairs from everyday messages are split (90% before these rules; the rest mostly had both words sloppy), 41% when the first word has two letters swapped (86% before, as a swap in a three-letter word now rules the split out), none of the 5,000 common compounds ("into", "notebook", "cannot", "already", "someone") is split, and 2 of 12,330 noisy or slipped single words are ("mybe" → "my be"). Scanning stops at the first word under the frequency floor (words of one length are stored most frequent first), and each side's search is cut off early by what the other side could add at best and by the closeness rules, so a decode with splits averages about 0.5 ms (English) and 0.8 ms (Russian) on a Mac in a release build, against 0.3 and 0.5 ms without, and the worst seen is about 2 ms for 17 taps.
  - `TypingEngine` tries a split on every tap of a word in progress, but only when autocorrect applies, the taps don't spell a dictionary word exactly, there are at least three taps, no apostrophe or hyphen was typed, and the letters as typed (or the best single word) aren't a word the user added. A split scoring within `splitShowMargin` (3) of the best single word is listed among the corrections by score, so it is chosen only when it beats every single word (and, like any candidate, is within the typing-cost budget); swiping up reaches the letters as typed as usual. The split is shown and committed with a space between the words, the first word in the case typed ("This is").
  - Learning: a split the user chose counts one use of each word (both taken back together when it is swiped away or changed); one the keyboard chose on its own isn't counted. Swipe left straight after it (or after it and an automatic ". ") deletes both words. Deleting the space after it picks up only the second word, which takes that word's use with it; the first word stays in the text and stays counted. Three or more words run together are not split.
