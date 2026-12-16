#!/usr/bin/env python3
"""Assembles the licence texts in Assets/Licences from the downloaded sources.

Usage (from the repository root):

    python3 -I Tools/build_licences.py --cache Tools/.cache --out Assets/Licences

Geist-OFL.txt is written by Tools/fetch_fonts.sh. acknowledgements.json is
written by hand. Only the Python standard library is used.
"""

import argparse
import re
import sys
import textwrap
from html.parser import HTMLParser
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
    # Tatoeba sentences (word-pair models).
    (out / "Tatoeba-CC-BY-2.0-FR.txt").write_text(
        "Tatoeba (https://tatoeba.org), sentences contributed by the Tatoeba community\n"
        "English and Russian sentence exports from https://downloads.tatoeba.org/exports/per_language/\n"
        "(export of 12/12/2026). Contributors are listed with each sentence on tatoeba.org.\n\n"
        "Tatoeba releases its sentences under Creative Commons Attribution 2.0 France (CC BY 2.0 FR);\n"
        "some are also available under CC0 1.0. The flykType word-pair models (en-NZ.fkb, ru-RU.fkb)\n"
        "contain word-pair counts derived from these sentences (no sentences are included).\n"
        "Licence: https://creativecommons.org/licenses/by/2.0/fr/\n\n"
        "The full licence text (in French, the official version) follows.\n\n"
        + "=" * 70 + "\n\n" + legal_code_text(read("cc-by-2.0-fr", "legalcode.fr.html")) + "\n",
        encoding="utf-8")
    print(f"wrote licence texts to {out}")
    return 0


class _LegalCodeText(HTMLParser):
    """Collects the text of the legal code (the element with id "plain-text-marker")."""

    BLOCKS = {"p", "div", "h1", "h2", "h3", "h4", "li", "ol", "ul", "br", "blockquote"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.depth = 0          # nesting depth inside the legal code, 0 when outside
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if self.depth:
            if tag not in ("br",):
                self.depth += 1
            if tag in self.BLOCKS:
                self.parts.append("\n\n" if tag != "br" else "\n")
        elif tag == "div" and ("id", "plain-text-marker") in attrs:
            self.depth = 1

    def handle_startendtag(self, tag, attrs):
        if self.depth and tag == "br":
            self.parts.append("\n")

    def handle_endtag(self, tag):
        if self.depth and tag not in ("br",):
            self.depth -= 1
            if tag in self.BLOCKS:
                self.parts.append("\n\n")

    def handle_data(self, data):
        if self.depth:
            self.parts.append(re.sub(r"\s+", " ", data))


def legal_code_text(page):
    """Plain text of a Creative Commons legal code page, wrapped at 90 columns."""
    parser = _LegalCodeText()
    parser.feed(page)
    parser.close()
    text = "".join(parser.parts)
    paragraphs = []
    for block in re.split(r"\n\s*\n", text):
        lines = [line.strip() for line in block.split("\n")]
        lines = [line for line in lines if line]
        if lines:
            paragraphs.append("\n".join(textwrap.fill(line, 90) for line in lines))
    if not paragraphs:
        raise SystemExit("legal code text not found in the licence page")
    return "\n\n".join(paragraphs)


if __name__ == "__main__":
    sys.exit(main())
