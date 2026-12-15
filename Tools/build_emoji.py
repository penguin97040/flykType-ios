#!/usr/bin/env python3
"""Builds Assets/Emoji/emoji.json from Unicode emoji-test.txt and CLDR annotations.

Usage (from the repository root):

    python3 -I Tools/build_emoji.py --emoji-test Tools/.cache/emoji-test/emoji-test.txt \
        --cldr Tools/.cache/cldr/cldr-common-49.zip --out Assets/Emoji/emoji.json

Only fully-qualified emojis are listed, in the order of emoji-test.txt. Skin-tone
variants are not listed; the base emoji that takes tones gets "t": true. Names
and keywords come from the CLDR `annotations` and `annotationsDerived` files for
English and Russian. The CLDR zip is read as data and never extracted or run.
Only the Python standard library is used.
"""

import argparse
import json
import re
import sys
import zipfile
import xml.etree.ElementTree as ElementTree
from pathlib import Path

LANGUAGES = ("en", "ru")
SKIN_TONES = {chr(c) for c in range(0x1F3FB, 0x1F400)}
VS16 = "️"

# Group display names (emoji-test.txt group name -> id, English, Russian).
GROUPS = {
    "Smileys & Emotion": ("smileys_emotion", "Smileys & emotion", "Смайлики и эмоции"),
    "People & Body": ("people_body", "People & body", "Люди и части тела"),
    "Animals & Nature": ("animals_nature", "Animals & nature", "Животные и природа"),
    "Food & Drink": ("food_drink", "Food & drink", "Еда и напитки"),
    "Travel & Places": ("travel_places", "Travel & places", "Путешествия и места"),
    "Activities": ("activities", "Activities", "Занятия и спорт"),
    "Objects": ("objects", "Objects", "Предметы"),
    "Symbols": ("symbols", "Symbols", "Символы"),
    "Flags": ("flags", "Flags", "Флаги"),
}

LINE = re.compile(r"^([0-9A-F]+(?: [0-9A-F]+)*)\s*;\s*([a-z-]+)\s*#\s*\S+\s+E(\d+(?:\.\d+)?)\s+(.*)$")


def strip_vs16(text):
    return text.replace(VS16, "")


def parse_emoji_test(path):
    version = None
    groups = []          # [(group name, [entries])]
    current = None
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if line.startswith("# Version:"):
            version = line.split(":", 1)[1].strip()
        elif line.startswith("# group:"):
            current = (line.split(":", 1)[1].strip(), [])
            groups.append(current)
        elif line and not line.startswith("#"):
            match = LINE.match(line)
            if not match:
                raise ValueError(f"unrecognised line: {line!r}")
            codepoints, status, since, name = match.groups()
            emoji = "".join(chr(int(c, 16)) for c in codepoints.split())
            current[1].append((emoji, status, since, name))
    return version, groups


def read_annotations(archive, language):
    """Returns ({cp: [keywords]}, {cp: name}) merged from annotations and annotationsDerived."""
    keywords, names = {}, {}
    for folder in ("annotations", "annotationsDerived"):
        member = f"common/{folder}/{language}.xml"
        with archive.open(member) as handle:
            root = ElementTree.parse(handle).getroot()
        for node in root.iter("annotation"):
            cp = strip_vs16(node.get("cp"))
            text = (node.text or "").strip()
            if node.get("type") == "tts":
                names.setdefault(cp, text)
            else:
                keywords.setdefault(cp, [part.strip() for part in text.split("|") if part.strip()])
    return keywords, names


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--emoji-test", type=Path, default=here / ".cache" / "emoji-test" / "emoji-test.txt")
    parser.add_argument("--cldr", type=Path, default=here / ".cache" / "cldr" / "cldr-common-49.zip")
    parser.add_argument("--out", type=Path, default=here.parent / "Assets" / "Emoji" / "emoji.json")
    args = parser.parse_args()

    version, raw_groups = parse_emoji_test(args.emoji_test)
    with zipfile.ZipFile(args.cldr) as archive:
        keywords = {lang: read_annotations(archive, lang)[0] for lang in LANGUAGES}
        names = {lang: read_annotations(archive, lang)[1] for lang in LANGUAGES}

    # Which base emojis take skin tones: the base of any toned variant.
    tone_bases = set()
    for _, entries in raw_groups:
        for emoji, status, _, _ in entries:
            if status == "fully-qualified" and any(c in SKIN_TONES for c in emoji):
                tone_bases.add(strip_vs16("".join(c for c in emoji if c not in SKIN_TONES)))

    groups = []
    total = 0
    toned = 0
    missing_names = {"en": 0, "ru": 0}
    missing_keywords = {"en": 0, "ru": 0}
    for group_name, entries in raw_groups:
        emojis = []
        for emoji, status, since, test_name in entries:
            if status != "fully-qualified" or any(c in SKIN_TONES for c in emoji):
                continue
            cp = strip_vs16(emoji)
            name = names["en"].get(cp) or test_name
            entry_keywords = {}
            for lang in LANGUAGES:
                words = list(keywords[lang].get(cp, []))
                if lang == "ru":
                    # The Russian name is searchable too.
                    ru_name = names["ru"].get(cp)
                    if ru_name and ru_name not in words:
                        words.insert(0, ru_name)
                    if not names["ru"].get(cp):
                        missing_names["ru"] += 1
                if not keywords[lang].get(cp):
                    missing_keywords[lang] += 1
                entry_keywords[lang] = words
            takes_tone = cp in tone_bases
            toned += takes_tone
            total += 1
            emojis.append({"e": emoji, "v": since, "n": name, "k": entry_keywords, "t": takes_tone})
        if not emojis:
            continue
        if group_name not in GROUPS:
            raise SystemExit(f"Unknown group {group_name!r}: add its id and names to GROUPS")
        group_id, en_name, ru_name = GROUPS[group_name]
        groups.append({"id": group_id, "name": {"en": en_name, "ru": ru_name}, "emojis": emojis})

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as handle:
        handle.write('{\n  "emojiVersion": %s,\n  "groups": [\n' % json.dumps(version))
        group_texts = []
        for group in groups:
            lines = ",\n".join("      " + json.dumps(e, ensure_ascii=False, separators=(",", ":"))
                               for e in group["emojis"])
            head = json.dumps({"id": group["id"], "name": group["name"]}, ensure_ascii=False,
                              separators=(",", ":"))[:-1]
            group_texts.append("    " + head + ',"emojis":[\n' + lines + "\n    ]}")
        handle.write(",\n".join(group_texts))
        handle.write("\n  ]\n}\n")

    print(f"emoji version {version}: {total} emojis in {len(groups)} groups, {toned} take skin tones")
    print(f"without CLDR keywords: en {missing_keywords['en']}, ru {missing_keywords['ru']}; "
          f"without Russian name: {missing_names['ru']}")
    print(f"wrote {args.out} ({args.out.stat().st_size / 1024:.0f} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
