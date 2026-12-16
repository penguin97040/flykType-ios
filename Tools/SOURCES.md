# Data sources and rebuild commands

Everything bundled in `Assets/` is built from the sources below. All data was fetched on **15/12/2026**. Every download is pinned in `Tools/sources.lock` (URL, SHA-256, local path) and verified by `Tools/fetch.sh`, which stops on any mismatch. The only source without a versioned URL is the Creative Commons legal code, which is pinned by checksum alone. Downloads are untrusted data: each goes in its own empty folder under `Tools/.cache/` (gitignored), is only ever read, and is never executed. The scripts use only the Python standard library and are run as `python3 -I`.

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

`Tools/data/` holds the lists written for this project: `en-NZ-extra.txt` (te reo Māori, NZ place names, NZ English), `en-NZ-exclude.txt` (American-only spellings), `offensive-en.txt`, `offensive-ru.txt` and `ru-yo-homographs.txt`.

Newest versions checked on 15/12/2026: Emoji 18.0 (served at the versioned path `unicode.org/Public/18.0.0/emoji/`, byte-identical to `Public/emoji/latest/`), CLDR 49.0.0 (newest release on the `unicode-org/cldr-json` releases page and `unicode.org/Public/cldr/`), SCOWL 2026.02.25, Geist v1.10.0.

## Licence notes

- FrequencyWords content is CC BY-SA 4.0. The frequency numbers in `en-NZ.fkd` and `ru-RU.fkd` are derived from it, so those two files should be treated as shared under CC BY-SA 4.0 (attribution is in `Assets/Licences/` and the in-app acknowledgements). This is a data licence and does not apply to the app's source code. If a permissive-only dictionary is needed later, replace the frequency source (for example with counts from a corpus you own) and rebuild.
- Subtitle-derived frequencies favour spoken, conversational language, which suits a phone keyboard; they also contain the odd typo, which is why the word list itself comes from SCOWL and the Russian Hunspell dictionary, with the corpus only used for ranking.
- Hunspell/SCOWL is only a word list here; no code from it is shipped.

## How the dictionaries are built

- **en-NZ**: union of SCOWL `en_AU` and `en_GB-ise` (all forms, affixes expanded), plus words from `en_AU-large` that occur at least 50 times in the corpus. American spellings are not in the Australian or British lists; `en-NZ-exclude.txt` removes the few stragglers and any `-ize` form that has an `-ise` twin is dropped. Possessives are dropped. Contractions are added with counts estimated from the tokenised corpus (it splits at apostrophes). The NZ supplement is merged with flag bit 2.
- **ru-RU**: every form from the Russian Hunspell dictionary that appears at least 8 times in the corpus. The corpus mostly writes е for ё, so an ё word takes the count of its е spelling too. Plain alternative spellings of an ё word ("еще") are dropped in favour of the ё form ("ещё"). Real homographs listed in `ru-yo-homographs.txt` (все/всё, чем/чём, сестры/сёстры and so on) keep both forms; other е forms that are also derived forms of another word are kept only when common, ranked about a tenth as high. Rare ё forms the corpus never uses ("перёд") are treated as dictionary noise and dropped.
- Both: frequency is `round(255 × ln(count) / ln(maxCount))`, minimum 1 (extras use the value written in the file); capitalised entries that have a lowercase twin are lowered by 34 because the corpus is lowercased; offensive flags come from `Tools/data/offensive-<lang>.txt`; sizes and formats follow `docs/ARCHITECTURE.md`.

## Rebuild everything

Run from the repository root.

```sh
# Download and verify every source (each folder under Tools/.cache is recreated empty)
sh Tools/fetch.sh

# Build
python3 -I Tools/build_dictionaries.py --cache Tools/.cache --data Tools/data --out Assets/Dictionaries
python3 -I Tools/verify_dictionary.py Assets/Dictionaries/en-NZ.fkd Assets/Dictionaries/ru-RU.fkd
python3 -I Tools/build_emoji.py --emoji-test Tools/.cache/emoji-test/emoji-test.txt \
    --cldr Tools/.cache/cldr/cldr-common-49.zip --out Assets/Emoji/emoji.json
sh Tools/fetch_fonts.sh        # re-fetches and verifies the Geist zip itself
python3 -I Tools/build_licences.py --cache Tools/.cache --out Assets/Licences
```

To rebuild somewhere other than `Assets/`, point the `--out` options at another folder, and set `FONTS_OUT` and `LICENCES_OUT` for `fetch_fonts.sh`. All outputs were rebuilt this way on 15/12/2026 and are byte-identical to the committed files. `sh Tools/fetch.sh geist` fetches one cache folder only.

`Assets/Licences/acknowledgements.json` is written by hand; update it when a source is added. To use a newer Unicode, CLDR or Geist release, change the URL in `Tools/sources.lock`, update its SHA-256 (review the new file first; `shasum -a 256`) and, for Geist or CLDR, the file names in `fetch.sh` and `fetch_fonts.sh`, then rebuild; `build_emoji.py` stops with a clear message if a new emoji group appears that it has no display names for.
