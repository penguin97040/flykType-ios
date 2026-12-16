# Data sources and rebuild commands

Everything bundled in `Assets/` is built from the sources below. All data was fetched on **15/12/2026**, except the Tatoeba exports and the CC BY 2.0 FR legal code, fetched on **16/12/2026** (UTC). Every download is pinned in `Tools/sources.lock` (URL, SHA-256, local path) and verified by `Tools/fetch.sh`, which stops on any mismatch. The sources without a versioned URL are the Creative Commons BY-SA 4.0 legal code and the Tatoeba exports, which are pinned by checksum alone. Downloads are untrusted data: each goes in its own empty folder under `Tools/.cache/` (gitignored), is only ever read, and is never executed. The scripts use only the Python standard library and are run as `python3 -I`.

## Sources

| Source | Version | Licence | URL | Used for |
|---|---|---|---|---|
| SCOWL / Hunspell dictionaries `en_AU`, `en_AU-large`, `en_GB-ise` | release 2026.02.25 | SCOWL licence (permissive, MIT-style; affix file BSD) | https://github.com/en-wl/wordlist/releases/tag/rel-2026.02.25 (site: https://wordlist.aspell.net) | en-NZ word list (Commonwealth spelling, -ise) |
| FrequencyWords `en_full.txt`, `ru_full.txt` (2018) | commit `525f9b5` (head of `master`, last changed 2022) | CC BY-SA 4.0 for content, MIT for code | https://github.com/hermitdave/FrequencyWords | word frequencies (counts from OpenSubtitles) |
| Russian Hunspell dictionary (LibreOffice `ru_RU`, packaged by `wooorm/dictionaries`) | commit `8cfea40` (head of `main`, `dictionaries/ru` last changed 2023) | BSD-style (Alexander I. Lebedev) | https://github.com/wooorm/dictionaries/tree/main/dictionaries/ru | ru-RU word forms (with ё) |
| Unicode `emoji-test.txt` | Emoji 18.0 (file dated 2026-04-30) | Unicode License v3 | https://unicode.org/Public/18.0.0/emoji/emoji-test.txt | emoji list, order, groups, versions |
| CLDR `cldr-common-49.zip` (`annotations` and `annotationsDerived`, `en` and `ru`) | CLDR 49 (released 2026-10-21) | Unicode License v3 | https://unicode.org/Public/cldr/49/cldr-common-49.zip | emoji names and keywords |
| Geist and Geist Mono | v1.10.0 | SIL Open Font License 1.1 | https://github.com/vercel/geist-font/releases/tag/v1.10.0 | typefaces |
| Creative Commons legal code | BY-SA 4.0 | (licence text) | https://creativecommons.org/licenses/by-sa/4.0/legalcode.txt | licence text for FrequencyWords |
| Tatoeba per-language sentence exports `eng_sentences.tsv.bz2`, `rus_sentences.tsv.bz2` | weekly export of 12/12/2026 (2,043,114 English and 1,245,428 Russian sentences) | CC BY 2.0 FR (some sentences also CC0 1.0) | https://downloads.tatoeba.org/exports/per_language/ (site: https://tatoeba.org/en/downloads) | word-pair (next-word) models |
| Creative Commons legal code | BY 2.0 FR (French, the official text) | (licence text) | https://github.com/creativecommons/cc-legal-tools-data (commit `826555d`, `docs/licenses/by/2.0/fr/legalcode.fr.html`) | licence text for Tatoeba |

`Tools/data/` holds the lists written for this project: `en-NZ-extra.txt` (te reo Māori, NZ place names, NZ English), `en-NZ-exclude.txt` (American-only spellings), `en-NZ-keep.txt` (the two-letter words, vowel-less words and capitalised forms the en-NZ clean-up keeps), `offensive-en.txt`, `offensive-ru.txt`, `ru-yo-homographs.txt`, and `bigram-skip-en.txt` and `bigram-skip-ru.txt` (Tatoeba's stock names, never predicted).

Newest versions checked on 15/12/2026: Emoji 18.0 (served at the versioned path `unicode.org/Public/18.0.0/emoji/`, byte-identical to `Public/emoji/latest/`), CLDR 49.0.0 (newest release on the `unicode-org/cldr-json` releases page and `unicode.org/Public/cldr/`), SCOWL 2026.02.25, Geist v1.10.0.

## Licence notes

- FrequencyWords content is CC BY-SA 4.0. The frequency numbers in `en-NZ.fkd` and `ru-RU.fkd` are derived from it, so those two files should be treated as shared under CC BY-SA 4.0 (attribution is in `Assets/Licences/` and the in-app acknowledgements). This is a data licence and does not apply to the app's source code. If a permissive-only dictionary is needed later, replace the frequency source (for example with counts from a corpus you own) and rebuild.
- Subtitle-derived frequencies favour spoken, conversational language, which suits a phone keyboard; they also contain the odd typo, which is why the word list itself comes from SCOWL and the Russian Hunspell dictionary, with the corpus only used for ranking.
- Hunspell/SCOWL is only a word list here; no code from it is shipped.
- Tatoeba sentences are CC BY 2.0 FR, which asks for the author to be credited. The word-pair files hold only counts of word pairs drawn from about 3.3 million sentences by many contributors, with no sentence text, so they credit "the contributors to tatoeba.org" as a group, with a link (each sentence's author is listed on tatoeba.org), in `Assets/Licences/Tatoeba-CC-BY-2.0-FR.txt` and the in-app acknowledgements. CC BY 2.0 is not share-alike, so it puts no conditions on how the rest of the app is licensed.
- Tatoeba replaces its exports every week at the same URLs and keeps no older copies. After the next export, `fetch.sh` reports a checksum mismatch for `tatoeba/`: to rebuild, review the new files, update both SHA-256 values in `Tools/sources.lock`, the export date above and in `Tools/build_licences.py`, and rebuild. The models will change a little with the newer sentences.
- Tatoeba's sentences are short example sentences for language learners, so the predictions lean towards plain conversational English and Russian (and towards its recurring example topics: "in Australia" is a likely pair).

## How the dictionaries are built

- **en-NZ**: union of SCOWL `en_AU` and `en_GB-ise` (all forms, affixes expanded), plus words from `en_AU-large` that occur at least 50 times in the corpus. American spellings are not in the Australian or British lists; `en-NZ-exclude.txt` removes the few stragglers and any `-ize` form that has an `-ise` twin is dropped. Possessives are dropped. Contractions are added with counts estimated from the tokenised corpus (it splits at apostrophes). Then a clean-up removes forms that are not words but that the subtitle counts would rank like words: an entry whose key form is two letters is kept only if `en-NZ-keep.txt` lists it (the lists hold hundreds of abbreviations, symbols and letter names such as "dd", "th", "Lt" and "In", while "in", "I'm", "eh", "mo", "op", "OK" and "NZ" are listed); a lowercase entry with no a, e, i, o, u or y is dropped unless listed ("ltd" and "mph" go, "hmm" and "shh" stay), and so is a lowercase Roman numeral ("iii", "xvi"); an all-capitals or mixed-case entry is dropped when the same word is there in lowercase or with only its first letter capitalised ("NOW", "LOL", "NeWS", "MIA" next to "Mia", "KIA" next to the supplement's "kia"), unless listed ("PIN", "GPS"); and a capitalised entry with an apostrophe that taps the same letters as a lowercase word ("OD'd" next to "odd") is dropped too, apart from the "I" forms. A first-letter-capital twin ("Will", "English") stays, lowered by 68 (about a hundredth of its lowercase twin), because the keyboard already capitalises what the user typed with a capital and the twin is only needed for proper nouns. The penalty still applies when the clean-up drops the lowercase twin ("Blvd" after "blvd"), since the count is that word's; a listed form whose lowercase twin is dropped ("Dr", "St", "ID") is lowered by 34 instead, as it has no rival left. Every form in `en-NZ-keep.txt` is in the dictionary, and a number after it is a frequency floor: that is how "lol" is in lowercase, level with "nah" (subtitles rarely write it). Forms in the NZ supplement are never dropped by the clean-up; the supplement is merged afterwards with flag bit 2.
- **ru-RU**: every form from the Russian Hunspell dictionary that appears at least 8 times in the corpus. The corpus mostly writes е for ё, so an ё word takes the count of its е spelling too. Plain alternative spellings of an ё word ("еще") are dropped in favour of the ё form ("ещё"). Real homographs listed in `ru-yo-homographs.txt` (все/всё, чем/чём, сестры/сёстры and so on) keep both forms; other е forms that are also derived forms of another word are kept only when common, ranked about a tenth as high. Rare ё forms the corpus never uses ("перёд") are treated as dictionary noise and dropped.
- **Word pairs** (`Assets/Bigrams/<language>.fkb`): counted from the Tatoeba sentences, keeping only next words that are in the built dictionary and not flagged offensive, written in the dictionary's display form. Pairs seen fewer than 3 times are dropped and each previous word keeps its 8 most frequent next words. Format, tokenising and scores are in `docs/ARCHITECTURE.md` ("Word-pair file"). The dictionaries must be built first.
- Both dictionaries: frequency is `round(255 × ln(count) / ln(maxCount))`, minimum 1 (extras use the value written in the file); capitalised entries that have a lowercase twin are lowered because the corpus is lowercased (by 34, about a tenth, in Russian; by 68 in English, above); offensive flags come from `Tools/data/offensive-<lang>.txt`; sizes and formats follow `docs/ARCHITECTURE.md`.

## Rebuild everything

Run from the repository root.

```sh
# Download and verify every source (each folder under Tools/.cache is recreated empty)
sh Tools/fetch.sh

# Build
python3 -I Tools/build_dictionaries.py --cache Tools/.cache --data Tools/data --out Assets/Dictionaries
python3 -I Tools/verify_dictionary.py Assets/Dictionaries/en-NZ.fkd Assets/Dictionaries/ru-RU.fkd
python3 -I Tools/build_bigrams.py --cache Tools/.cache --data Tools/data \
    --dictionaries Assets/Dictionaries --out Assets/Bigrams      # about 40 s
python3 -I Tools/build_emoji.py --emoji-test Tools/.cache/emoji-test/emoji-test.txt \
    --cldr Tools/.cache/cldr/cldr-common-49.zip --out Assets/Emoji/emoji.json
sh Tools/fetch_fonts.sh        # re-fetches and verifies the Geist zip itself
python3 -I Tools/build_licences.py --cache Tools/.cache --out Assets/Licences
```

To rebuild somewhere other than `Assets/`, point the `--out` options at another folder, and set `FONTS_OUT` and `LICENCES_OUT` for `fetch_fonts.sh`. All outputs were rebuilt this way on 15/12/2026 (UTC) and are byte-identical to the committed files; `en-NZ.fkd` and `en-NZ.fkb` were rebuilt again on 16/12/2026 (UTC) for the en-NZ clean-up, twice each with the same SHA-256. `sh Tools/fetch.sh geist` fetches one cache folder only (`sh Tools/fetch.sh tatoeba cc-by-2.0-fr` for the word-pair sources). `swift test` in `Packages/KeyboardCore` checks that the bundled `.fkb` files open, that the Swift writer gives the same bytes, and that every next word is in the dictionary.

`Assets/Licences/acknowledgements.json` is written by hand; update it when a source is added. To use a newer Unicode, CLDR or Geist release, change the URL in `Tools/sources.lock`, update its SHA-256 (review the new file first; `shasum -a 256`) and, for Geist or CLDR, the file names in `fetch.sh` and `fetch_fonts.sh`, then rebuild; `build_emoji.py` stops with a clear message if a new emoji group appears that it has no display names for.
