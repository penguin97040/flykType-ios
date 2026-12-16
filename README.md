<img src="docs/screenshots/icon.png" width="96" alt="flykType icon">

# flykType

![flykType on iPhone](docs/screenshots/hero.png)

flykType is a keyboard for iPhone that you don't have to type precisely on. Tap roughly where the letters are and it works out the word. Then use swipes to fix things: accept the word, delete it or pick a different suggestion, all without reaching for small buttons.

It types English (New Zealand) and Russian, with full dictionaries for both. It has no ads, no GIFs and no tracking, and it never goes online.

[Download the latest release](https://github.com/penguin97040/flykType-ios/releases)

## Gestures

| Swipe | What it does |
|---|---|
| Right | Accept the word and add a space |
| Left | Delete the last word |
| Down | Next suggestion for the last word, even once you've started typing the next one |
| Up | Previous suggestion. Past the word you typed, adds it to your dictionary, or removes it if you added it before |
| Sideways on the suggestion bar | Show your quick inserts, such as an email address or phone number, ready to type with one tap |
| Quick swipe on the space bar | Change language |
| Hold the space bar, then drag | Move the cursor |

Hold a key for accents and other characters. Web addresses and email addresses stay exactly as you type them: a full stop, @ or / inside a word never adds a space or corrects anything.

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/joined-dark.png" width="260" alt="Dark keyboard with joined keys and suggestions"></td>
    <td><img src="docs/screenshots/russian-light.png" width="260" alt="Russian layout in light mode"></td>
    <td><img src="docs/screenshots/outline-free.png" width="260" alt="Keys with no outlines"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/emoji.png" width="260" alt="Emoji panel"></td>
    <td><img src="docs/screenshots/quick-inserts.png" width="260" alt="Quick inserts on the suggestion bar"></td>
    <td><img src="docs/screenshots/look.png" width="260" alt="Look settings with themes and key sizes"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/pro-max.png" width="260" alt="flykType on a larger iPhone"></td>
    <td colspan="2">The keyboard scales to the phone: this is the iPhone 18 Pro Max at the default Large key size.</td>
  </tr>
</table>

## Features

- **Layouts:** English (New Zealand) QWERTY and compact Russian ЙЦУКЕН, with Ё and Ъ on long-press.
- **Dictionaries:** about 95,000 English words with NZ spelling, te reo Māori words with macrons and NZ place names. About 194,000 Russian word forms, with ё used correctly.
- **Your words:** words you add or use are remembered. You can review, add, remove or block them in the app, clear your recent emoji, or erase everything the keyboard has learned. Nothing is learned in fields that say they are for passwords, user names, one-time codes, card details, email addresses or web addresses, and password, user name, code and card fields show no suggestions at all. Without Full Access, learned words are kept only while the keyboard is open and never saved.
- **Quick inserts:** save text you type often, such as your email address or phone number, and type it with one tap from the suggestion bar. They're kept in the iPhone's Keychain, not in the plain settings file, and removed when you delete the app. If the Keychain isn't available to the app (for example in some sideloaded builds), they stay in the settings file and the app says so.
- **Emoji:** the full Emoji 18 set, with search in English and Russian, recents and skin tones. Emoji your iOS version can't show are hidden.
- **Look:** six colour themes or your own colours, light and dark, Geist Sans or Geist Mono, five key sizes from Compact to Huge, and three key styles (separate, joined or no outlines). An optional number row.
- **Practice area:** try the keyboard inside the app before you switch it on.

## Install

flykType needs iOS 26 or later.

**From a release:** the IPA on the [releases page](https://github.com/penguin97040/flykType-ios/releases) is unsigned. Sign and install it with your own Apple account, for example with a sideloading tool such as Sideloadly. If settings you change in the app don't reach the keyboard after sideloading, build from source instead.

**From source:**

1. Install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and fill in your Apple Developer Team ID.
3. Run `xcodegen generate`, open `FlykType.xcodeproj` and run the FlykType scheme on your phone.

To build an unsigned release IPA like the one on the releases page, run `Tools/build_release_ipa.sh`. It writes `build/flykType-<version>-unsigned.ipa`, prints its SHA-256, and stops if the package contains signing files or paths from your Mac.

**Then switch it on:**

1. Go to Settings › General › Keyboard › Keyboards › Add New Keyboard and choose flykType.
2. Turn on Allow Full Access if you want your settings and learned words shared between the app and the keyboard. Without it, words the keyboard learns aren't saved. flykType still never goes online.

In password fields iOS always switches to its own keyboard. No third-party keyboard can change that.

## How it's built

- `Packages/KeyboardCore`: the typing engine, the spatial decoder, gestures, dictionaries and settings, as a Swift package with its own tests (`swift test`).
- `Shared/KeyboardUI`: the keyboard's interface, used by both the keyboard and the app's practice area.
- `Keyboard/`: the keyboard extension.
- `App/`: the settings app.
- `Tools/`: the scripts that build the dictionaries and emoji data from their sources (see `Tools/SOURCES.md`), and `make_screenshots.sh`, which retakes the screenshots on this page in the simulator.

More detail is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Credits and licences

The word lists come from SCOWL and the Russian Hunspell dictionary. Word frequencies come from FrequencyWords (OpenSubtitles counts), and emoji data from Unicode and CLDR. The typeface is Geist. Licences for all of these are in `Assets/Licences/` and shown in the app.

The frequency data is CC BY-SA 4.0, so the bundled dictionary files (`Assets/Dictionaries/*.fkd`) are shared under CC BY-SA 4.0 too. That licence covers the data only, not the app's source code.
