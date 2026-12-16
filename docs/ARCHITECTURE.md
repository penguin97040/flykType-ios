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

Swipes are made anywhere over the letter keys. A touch that moves less than about 18 pt is a **tap**, however long it is held, unless the key has alternates and is held still for 0.45 s, which opens the alternates bubble. A movement of 30 pt or more within 35° of one direction is a **swipe**, even after a pause.

| Gesture | Effect |
|---|---|
| Tap a letter area | Adds a tap point to the current word. The word shown is the decoder's best guess. |
| Swipe right | Accepts the current suggestion and adds a space. With no word in progress, adds a space. |
| Swipe left | Deletes the word in progress; with none, deletes the previous word (and the space before it). Each further swipe deletes one more word. |
| Swipe left and hold | Keeps deleting words while the finger stays down: the first after 0.3 s in a swipe-left position, then one every 0.32 s, speeding up to every 0.16 s after the fourth. Lifting the finger stops it and deletes nothing more. |
| Swipe down | Next suggestion (replaces the word in the text). After punctuation, cycles through common punctuation. |
| Swipe up | Previous suggestion. When the selection is already on the exact letters typed (the leftmost item), swipe up **adds that word to the user dictionary**, or **removes it** if the user added it before. |
| Quick swipe on the space bar | Switches language (left or right through `enabledLanguages`). |
| Touch and hold the space bar, then drag | Moves the cursor one character per ~9 pt of drag. |
| Long-press a key | Shows its alternates (for example ā ē ī ō ū, ё, ъ). The key's own letter comes first and is pre-selected, so letting go without sliding types the plain letter. |
| Double-tap space | Types ". " when enabled. |
| Tap a word in the strip's top row | Types that prediction and a space (replacing the word in progress, if any). The bottom row can't be tapped. |

A recognised swipe briefly washes the keys in the accent colour (no trail is drawn). Each finger's key popup lingers and fades for about a quarter of a second after a tap, so fast typing leaves a short trail of fading letters; a swipe makes it go at once. Pressed keys fade back too. With Reduce Motion, popups and keys go at once and the wash is shorter.

Haptics (`KeyboardSettings.haptics`): Off, Light or Normal. Off means no haptics at all; Light uses softer taps and a light bump for gestures. They need Full Access. Settings from older builds map `hapticFeedback` true/false to Normal/Off, and `hapticFeedback` is still written for them.

### URLs, emails and full stops

Typing a full stop must not break web addresses or email addresses.

- In URL, email and web-search fields (`UIKeyboardType.URL`, `.emailAddress`, `.webSearch`), and whenever autocorrect is off for the field: no autocorrect, no auto-space, no auto-capitalising, and the full stop is typed as is.
- In ordinary fields, a full stop tapped **inside** a token (no space before it) keeps the token as typed and does not add a space or commit an autocorrection. So do `@`, `/` and `:`. A token that looks like an address (contains `://`, `www.`, `@`, or a dot followed by letters) is never autocorrected.
- Long-press on the full stop key in URL and email fields offers `.co.nz`, `.nz`, `.com` and similar.

## Look

### Suggestion strip

The strip (72 pt portrait, 58 pt landscape) has two rows:

- **Top row, predictions:** up to three words, best in the middle and a little bolder, in equal slots centred on the strip. With no word in progress they are the likely next words after the previous word (or at the start of a sentence), from the bundled word-pair data; nothing typed is recorded for this. While a word is being typed they are completions of it: likely next words that start with the letters typed (or with the start of the best two corrections, since taps are rough), then the most common dictionary words that do. Blocked and offensive words are left out, and nothing is predicted in sensitive, address or autocorrect-off fields. Tapping one types it and a space.
- **Bottom row, corrections (60% of the size):** what swiping down and up step through, with the letters as typed first. It can't be tapped, so it also works as a buffer between the keys and the tappable row. When the row fits, it is centred on the strip (or as near as it can be without reaching the page dots at the right edge) and doesn't scroll. When it doesn't fit, it scrolls in code so the selected word is at the strip's centre, clamped so it never scrolls past either end. Swiping down or up moves the accent capsule and scrolls the row with the same spring, so the words roll through a fixed point; with Reduce Motion both move instantly.

A sideways drag on the strip moves the pages with the finger; letting go past 24 pt or with a flick finishes the switch to quick inserts (or back) with a 0.2 s spring that carries on at the finger's speed, otherwise the pages spring back. Quick inserts are centred only when they all fit.

### Key size and style

`KeyboardSettings.keyScale` (0.85–1.4, default 1.1; out-of-range values are clamped when set or decoded) multiplies the row pitch (54 pt portrait, 40 pt landscape at 1.0), the letter labels (23 pt at 1.0) and, more gently, function-key symbols, small labels and the key popup. It never changes the keyboard's width, the strip height or which rows are shown. The Look tab offers named sizes (`KeySizePreset`: Compact 90%, Standard 100%, Large 110%, Extra large 125%, Huge 140%) above a slider in 5% steps; a preset is only a value of `keyScale`, and any other value is shown as a custom size. The whole keyboard (strip and keys) is capped at 48% of the screen height in portrait and 55% in landscape; if the setting would go past that, a smaller scale is used (`KeyboardMetrics.effectiveKeyScale`).

`KeyboardSettings.keyStyle`:

| Style | Drawing | Layout metrics |
|---|---|---|
| Separate | Rounded caps with a thin edge underneath. | Standard gaps and insets. |
| Joined | Square caps that fill each key's whole touch area (so short rows such as a–l reach the screen edges), divided by one-pixel lines in the board colour. Labels stay centred on the key's own frame. Function keys keep their own fill, so the grid has two tones. | No gaps and no insets. |
| No outlines | No caps: labels sit on the board. Function keys show only a dimmed symbol, the space bar only its language. The active shift, action return key and a pressed key still get a fill, and popups still show. | Standard gaps and insets. |

The bottom row is built on the columns of the row above it, so its edges line up with that row's in every style: en-NZ is `123` 1.5, emoji 1, space 5, full stop 1, return 1.5 (with a globe key: 123 1.5, globe 1, emoji 1, space 4, full stop 1, return 1.5); ru-RU is 1, 1, 7, 1, 1 (with a globe: 1, 1, 1, 6, 1, 1). The symbol pages use the same bottom row.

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
- When a swipe changes a word just committed, or the word is picked up again by deleting its space and committed again, the use recorded for the earlier choice is taken back, so a word is counted once.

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

- `TextDocument` protocol: mirrors the parts of `UITextDocumentProxy` the engine needs (`documentContextBeforeInput`, `documentContextAfterInput`, `insertText`, `deleteBackward`, `adjustTextPosition`) plus field traits (keyboard type, autocorrect and autocapitalisation types, return key type, content type and secure entry). The extension adapts the real proxy; tests use an in-memory document.
- `TypingEngine`: takes key frames (`LayoutGeometry`), taps, key actions and gestures, edits the `TextDocument`, and publishes a `TypingState` (suggestions, selected index, shift state, current page and language) for the view to draw.
- `GestureClassifier`: turns raw touch samples into taps, swipes, long-presses and space-bar gestures. Pure and tested.
- `SpatialDecoder`: scores dictionary words against tap positions using key-centre distance (Gaussian), word frequency, the user dictionary and a small allowance for an extra or missing tap or two neighbouring letters swapped. Forms that differ only in capitals are listed once, and names and acronyms carry a small penalty (not "I" forms, NZ words or words the user has used or added). An optional context score from the word-pair data (`TypingEngine.contextScorer`, up to +2.5 for a word that often follows the previous word) re-ranks the best candidates; it never adds a word the taps rank far lower.
