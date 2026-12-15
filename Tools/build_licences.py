#!/usr/bin/env python3
"""Assembles the licence texts in Assets/Licences from the downloaded sources.

Usage (from the repository root):

    python3 -I Tools/build_licences.py --cache Tools/.cache --out Assets/Licences

Geist-OFL.txt is written by Tools/fetch_fonts.sh. acknowledgements.json is
written by hand. Only the Python standard library is used.
"""

import argparse
import sys
from pathlib import Path


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cache", type=Path, default=here / ".cache")
    parser.add_argument("--out", type=Path, default=here.parent / "Assets" / "Licences")
    args = parser.parse_args()
    cache, out = args.cache, args.out
    out.mkdir(parents=True, exist_ok=True)

    def read(*parts):
        return cache.joinpath(*parts).read_text(encoding="utf-8")

    # Unicode (emoji-test.txt and CLDR annotations).
    text = read("cldr-licence", "LICENSE")
    body = text[text.index("NOTICE TO USER"):]
    (out / "Unicode-License-v3.txt").write_text(
        "UNICODE LICENSE V3\n\nCopyright © 1991-2026 Unicode, Inc.\n\n"
        "Applies to: the Unicode emoji-test.txt data file and the CLDR annotation data "
        "(names and keywords).\n\n" + body.strip() + "\n", encoding="utf-8")

    # SCOWL.
    readme = read("scowl-en_AU-large", "README_en_AU-large.txt")
    start = readme.index("COPYRIGHT, SOURCES, and CREDITS:")
    end = readme.index("Build Date:")
    (out / "SCOWL.txt").write_text(
        "SCOWL (Spell Checker Oriented Word Lists) and the Hunspell dictionaries built from it, "
        "release 2026.02.25\nhttps://wordlist.aspell.net\n\n" + readme[start:end].strip() + "\n",
        encoding="utf-8")

    # Russian Hunspell dictionary.
    (out / "Russian-hunspell-BSD.txt").write_text(
        "Russian spelling dictionary (ru_RU) by Alexander I. Lebedev, from the LibreOffice dictionaries\n"
        "https://github.com/LibreOffice/dictionaries\n\n" + read("hunspell-ru", "license").strip() + "\n",
        encoding="utf-8")

    # FrequencyWords.
    (out / "FrequencyWords-CC-BY-SA-4.0.txt").write_text(
        "FrequencyWords by Hermit Dave (https://github.com/hermitdave/FrequencyWords)\n"
        "Word counts derived from the OpenSubtitles corpus (https://opus.nlpl.eu/OpenSubtitles-v2018.php).\n\n"
        'The repository states: "MIT License for code. CC-by-sa-4.0 for content."\n'
        "The word-frequency lists (content) are used under Creative Commons Attribution-ShareAlike 4.0 "
        "International.\nThe flykType dictionaries (en-NZ.fkd, ru-RU.fkd) contain frequency values derived "
        "from these lists and are\nshared under the same licence. The full licence text follows.\n\n"
        + "=" * 70 + "\n\n" + read("cc-by-sa", "legalcode.txt").strip() + "\n\n" + "=" * 70 + "\n"
        "The repository code licence (not applied to the data):\n\n" + read("freq-en", "LICENSE").strip() + "\n",
        encoding="utf-8")
    print(f"wrote licence texts to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
