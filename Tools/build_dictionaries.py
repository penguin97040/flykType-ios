#!/usr/bin/env python3
"""Builds the flykType binary dictionaries (Assets/Dictionaries/*.fkd).

Usage (from the repository root):

    python3 -I Tools/build_dictionaries.py --cache Tools/.cache --data Tools/data \
        --out Assets/Dictionaries [--lang en-NZ|ru-RU|all]

The sources are downloaded by hand into Tools/.cache/<source>/ (see
Tools/SOURCES.md). Nothing downloaded is ever executed; it is only read as data.
The .fkd layout is the contract in docs/ARCHITECTURE.md ("Data formats"). Only
the Python standard library is used.
"""

import argparse
import math
import re
import struct
import sys
import unicodedata
from collections import defaultdict
from pathlib import Path

# --------------------------------------------------------------------------
# Constants

FLAG_CAPITAL = 1
FLAG_OFFENSIVE = 2
FLAG_NZ = 4

MAX_KEY_LENGTH = 30          # keys longer than this are not useful for tapping

EN_LETTERS = set("abcdefghijklmnopqrstuvwxyz")
# Letters that make a lowercase English entry look like a word rather than an
# abbreviation ("ltd", "mph"); see clean_english.
EN_VOWELS = set("aeiouy")
# Roman numerals the word lists carry as words ("iii", "xvi").
EN_ROMAN_NUMERAL = re.compile(r"x{0,3}(ix|iv|v?i{0,3})")
RU_LAYOUT = set("йцукенгшщзхфывапролджэячсмитьбю")
RU_SINGLE_WORDS = {"а", "я", "и", "в", "с", "к", "у", "о"}
EN_SINGLE_WORDS = {"a", "i"}

# English words from the large list are only kept when the corpus shows them in
# real use; the standard lists are kept whole.
EN_LARGE_MIN_COUNT = 50
# Possessives ("colour's") are left to the typing engine; only contractions are
# kept as entries (see CONTRACTION_SHARES).
# Russian forms need at least this many corpus occurrences to be kept.
RU_MIN_COUNT = 8
# An ё form whose usage is below this share of its е twin is treated as a
# spurious dictionary entry (the corpus rarely writes ё, so the bar is low).
RU_YO_MIN_RATIO = 0.01
# An е spelling that has an ё twin and is also a derived form of another word is
# kept only when it is common enough, and its count is divided by this much.
RU_YO_TWIN_MIN_COUNT = 300
RU_YO_TWIN_DEMOTION = 10
# A capitalised entry that has a lowercase twin shares the corpus count of the
# lowercase word, so it is pushed down on the log scale (about one tenth).
CAPITAL_TWIN_PENALTY = 34
# In English the twin ("Will", "Good", "May") is pushed further down (about one
# hundredth): the lowercase word is nearly always what was meant, and the keyboard
# capitalises it when the user types a capital. The twin is kept for proper nouns
# ("English", "God", "Japan"), which the word-pair builder writes capitalised.
EN_CAPITAL_TWIN_PENALTY = 68

# The English frequency list was tokenised at apostrophes ("don't" became "don" and
# "'t"), so contraction counts are estimated from the pieces. Each ending's total
# is shared between the words that take it, using rough proportions.
CONTRACTION_SHARES = {
    "'s": {"it": .30, "that": .17, "what": .12, "let": .10, "he": .09, "there": .08,
           "she": .06, "here": .03, "who": .02, "where": .015, "how": .01},
    "'m": {"i": 1.0},
    "'re": {"you": .72, "we": .14, "they": .14},
    "'ve": {"i": .40, "you": .25, "we": .15, "they": .12, "who": .02, "what": .01},
    "'ll": {"i": .35, "you": .25, "we": .10, "he": .08, "she": .06, "they": .06,
            "it": .05, "that": .03, "there": .02},
    "'d": {"i": .30, "you": .22, "he": .14, "she": .08, "we": .10, "they": .08, "it": .03},
}
# Stems of negative contractions: the token before "'t".
NEGATIVE_STEMS = ["don", "didn", "doesn", "isn", "aren", "wasn", "weren", "haven", "hasn",
                  "hadn", "couldn", "wouldn", "shouldn", "mustn", "needn", "mightn", "ain"]
# Pieces that only exist because of the tokenisation; their own counts are not real.
TOKEN_ARTEFACTS = NEGATIVE_STEMS + ["ll", "ve", "re", "m", "d", "s", "t"]
MISC_CONTRACTIONS = {"y'all": 60000, "ma'am": 120000, "o'clock": 150000}

# --------------------------------------------------------------------------
# Hunspell expansion (just enough of the format for SCOWL and the Russian list)


def load_aff(path):
    prefixes = defaultdict(list)
    suffixes = defaultdict(list)
    cross = {}
    only_in_compound = None
    no_suggest = None
    for line in open(path, encoding="utf-8"):
        parts = line.split("#")[0].split()
        if not parts:
            continue
        kind = parts[0]
        if kind in ("PFX", "SFX"):
            if len(parts) == 4 and parts[2] in ("Y", "N") and parts[3].isdigit():
                cross[(kind, parts[1])] = parts[2] == "Y"
                continue
            flag, strip, add = parts[1], parts[2], parts[3].split("/")[0]
            cond = parts[4] if len(parts) > 4 else "."
            strip = "" if strip == "0" else strip
            add = "" if add == "0" else add
            if cond == ".":
                rx = None
            elif kind == "PFX":
                rx = re.compile("^" + cond)
            else:
                rx = re.compile(cond + "$")
            (prefixes if kind == "PFX" else suffixes)[flag].append((strip, add, rx))
        elif kind == "ONLYINCOMPOUND":
            only_in_compound = parts[1]
        elif kind == "NOSUGGEST":
            no_suggest = parts[1]
    return prefixes, suffixes, cross, only_in_compound, no_suggest


def expand_hunspell(dic_path, aff_path):
    """Returns ({form: hunspell_taboo_flag}, derived) for every word form in the dictionary.

    `derived` is the set of forms that an affix rule produced (as opposed to forms
    that are listed on their own line in the .dic file)."""
    prefixes, suffixes, cross, only_in_compound, no_suggest = load_aff(aff_path)
    forms = {}
    derived = set()
    lines = open(dic_path, encoding="utf-8").read().split("\n")
    for line in lines[1:]:
        line = line.split("\t")[0].strip()
        if not line:
            continue
        word, _, flag_text = line.partition("/")
        flags = set(flag_text.strip())
        if only_in_compound and only_in_compound in flags:
            continue
        results = [word]
        suffixed = []
        for flag in flags:
            for strip, add, rx in suffixes.get(flag, ()):
                if rx and not rx.search(word):
                    continue
                if strip and not word.endswith(strip):
                    continue
                suffixed.append((flag, (word[: len(word) - len(strip)] if strip else word) + add))
        results.extend(form for _, form in suffixed)
        for flag in flags:
            for strip, add, rx in prefixes.get(flag, ()):
                if rx and not rx.search(word):
                    continue
                if strip and not word.startswith(strip):
                    continue
                results.append(add + word[len(strip):])
                if not cross.get(("PFX", flag), True):
                    continue
                for sflag, sform in suffixed:
                    if not cross.get(("SFX", sflag), True):
                        continue
                    if strip and not sform.startswith(strip):
                        continue
                    results.append(add + sform[len(strip):])
        taboo = no_suggest is not None and no_suggest in flags
        derived.update(results[1:])
        for form in results:
            if form not in forms or taboo:
                forms[form] = forms.get(form, False) or taboo
    return forms, derived


# --------------------------------------------------------------------------
# Small helpers


def read_counts(path):
    counts = {}
    for line in open(path, encoding="utf-8"):
        word, _, number = line.rstrip("\n").rpartition(" ")
        if word and number.isdigit():
            counts[word] = int(number)
    return counts


def read_pairs(path):
    """Reads '<word> <value>' lines, ignoring comments and blanks."""
    pairs = []
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line:
            continue
        word, _, value = line.rpartition(" ")
        pairs.append((word.strip(), int(value)))
    return pairs


def read_keep(path):
    """Reads '<form>' or '<form> <frequency floor>' lines: {form: floor or None}."""
    keep = {}
    for line in open(path, encoding="utf-8"):
        parts = line.split("#")[0].split()
        if not parts:
            continue
        form = parts[0].replace("’", "'")
        if len(parts) > 2 or (len(parts) == 2 and not (parts[1].isdigit() and 1 <= int(parts[1]) <= 255)):
            raise SystemExit(f"{path}: bad line {line.strip()!r} (the floor must be 1-255)")
        if form in keep:
            raise SystemExit(f"{path}: {form!r} is listed twice")
        keep[form] = int(parts[1]) if len(parts) == 2 else None
    return keep


def read_words(path):
    words = []
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if line:
            words.append(line)
    return words


def strip_marks(text):
    decomposed = unicodedata.normalize("NFD", text)
    return unicodedata.normalize("NFC", "".join(c for c in decomposed if not unicodedata.combining(c)))


def key_en(display):
    text = strip_marks(display.lower().replace("’", "'"))
    return text.replace("'", "").replace("-", "")


def key_ru(display):
    text = display.lower().replace("’", "'").replace("ё", "е").replace("ъ", "ь")
    return text.replace("'", "").replace("-", "")


def scale_frequency(count, max_count):
    if count <= 1:
        return 1
    return max(1, min(255, round(255 * math.log(count) / math.log(max_count))))


def make_offensive_matcher(path, key_function):
    exact = set()
    stems = []
    for word in read_words(path):
        folded = key_function(word.rstrip("*"))
        if word.endswith("*"):
            stems.append(folded)
        else:
            exact.add(folded)
    stems = tuple(stems)

    def matches(key):
        return key in exact or (bool(stems) and key.startswith(stems))

    return matches


# --------------------------------------------------------------------------
# English (New Zealand)


def english_display_ok(display):
    if not display or len(display.encode("utf-8")) > 255:
        return False
    for ch in display:
        if ch in "'-":
            continue
        if not ch.isalpha():
            return False
    if display[0] in "'-" or display[-1] in "'-":
        return False
    key = key_en(display)
    if not key or len(key) > MAX_KEY_LENGTH or not set(key) <= EN_LETTERS:
        return False
    if len(key) == 1 and key not in EN_SINGLE_WORDS:
        return False
    # Single letters only count when written as the word itself.
    if len(display) == 1 and display not in ("a", "I"):
        return False
    return True


def estimate_contractions(freq):
    """Estimates corpus counts for contractions and removes the tokenisation artefacts.

    Changes `freq` in place and returns {contraction (lowercase): estimated count}."""
    counts = {}
    for ending, shares in CONTRACTION_SHARES.items():
        total = freq.get(ending, 0)
        norm = sum(shares.values())
        for pronoun, share in shares.items():
            counts[pronoun + ending] = int(total * share / norm)
    others = 0
    for stem in NEGATIVE_STEMS:
        counts[stem + "'t"] = freq.get(stem, 0)
        others += freq.get(stem, 0)
    counts["won't"] = int(freq.get("won", 0) * 0.6)
    others += counts["won't"]
    counts["can't"] = max(freq.get("'t", 0) - others, 1_000_000)
    for word, count in MISC_CONTRACTIONS.items():
        counts[word] = count
    # Real words that were inflated by the split: take the contraction share off.
    freq["can"] = max(freq.get("can", 0) - counts["can't"], 1)
    freq["won"] = max(int(freq.get("won", 0) * 0.4), 1)
    freq["let"] = max(freq.get("let", 0) - counts["let's"], 1)
    for artefact in TOKEN_ARTEFACTS:
        if artefact in freq:
            freq[artefact] = min(freq[artefact], 3000)
    freq.update(counts)
    return counts


def clean_english(forms, keep, supplement):
    """Drops two-letter junk, vowel-less abbreviations, Roman numerals and
    all-capitals, mixed-case and apostrophe twins.

    `forms` are the word-list forms, `keep` the forms en-NZ-keep.txt protects and
    `supplement` the NZ supplement's forms (never dropped here, but they count as
    twins: "KIA" goes because the supplement has "kia"). Returns (kept forms,
    {rule: number dropped})."""
    dropped = {"two-letter": 0, "no vowel": 0, "Roman numeral": 0, "capital twin": 0}
    words = set()
    for form in forms:
        if form in keep or form in supplement:
            words.add(form)
            continue
        key = key_en(form)
        if len(key) == 2:
            # Abbreviations, symbols and letter names: only listed ones are words.
            dropped["two-letter"] += 1
        elif form == form.lower() and not set(key) & EN_VOWELS:
            dropped["no vowel"] += 1
        elif form == form.lower() and EN_ROMAN_NUMERAL.fullmatch(key):
            dropped["Roman numeral"] += 1
        else:
            words.add(form)

    # Forms that differ only in capitals. The engine matches the case the user
    # typed, so "NOW" or "NeWS" next to "now" or "news" ("MIA" next to "Mia") is
    # never shown and only takes candidate slots. A twin with just its first letter
    # capitalised stays, ranked well below (EN_CAPITAL_TWIN_PENALTY), because it is
    # often a proper noun ("English", "God"). A capitalised form with an apostrophe
    # that taps the same letters as a lowercase word ("OD'd" and "odd", "Ch'in" and
    # "chin") takes that word's count, so it goes too ("I'll" stays).
    other_case = {f.lower() for f in words | supplement
                  if f == f.lower() or (f[0].isupper() and f[1:] == f[1:].lower())}
    lowercase_keys = {key_en(f) for f in words | supplement if f == f.lower()}
    kept = set()
    for form in words:
        if form != form.lower() and form not in keep and form not in supplement:
            first_only = form[0].isupper() and form[1:] == form[1:].lower()
            if (not first_only and form.lower() in other_case) or (
                    "'" in form and not form.startswith("I'") and key_en(form) in lowercase_keys):
                dropped["capital twin"] += 1
                continue
        kept.add(form)
    return kept, dropped


def build_english(cache, data):
    freq = read_counts(cache / "freq-en" / "en_full.txt")
    max_count = max(freq.values())

    contraction_counts = estimate_contractions(freq)

    def count_of(display):
        lower = display.lower().replace("\u2019", "'")
        if lower in freq:
            return freq[lower]
        return freq.get(key_en(display), 0)

    sources = {
        "au": ("scowl-en_AU", "en_AU"),
        "gb": ("scowl-en_GB-ise", "en_GB-ise"),
        "aul": ("scowl-en_AU-large", "en_AU-large"),
    }
    expanded = {}
    for name, (folder, stem) in sources.items():
        expanded[name], _ = expand_hunspell(cache / folder / f"{stem}.dic", cache / folder / f"{stem}.aff")
        print(f"  {stem}: {len(expanded[name])} forms")

    standard = set(expanded["au"]) | set(expanded["gb"])
    candidates = set(standard)
    for form in expanded["aul"]:
        if form in standard:
            continue
        if count_of(form) >= EN_LARGE_MIN_COUNT:
            candidates.add(form)
    # Contractions the word lists lack ("it's", "that's", "let's"...).
    for token in contraction_counts:
        candidates.add("I" + token[1:] if token.startswith("i'") else token)

    excluded = set(read_words(data / "en-NZ-exclude.txt"))
    candidates = {f for f in candidates if f.lower() not in excluded}

    # Normalise apostrophes, then drop anything that cannot be shown or tapped.
    cleaned = set()
    for form in candidates:
        form = form.replace("’", "'")
        if not english_display_ok(form):
            continue
        cleaned.add(form)

    # American -ize spellings never belong in NZ English: drop a form when its
    # -ise twin exists in the list.
    def has_ise_twin(form):
        if "iz" not in form.lower():
            return False
        lowered = re.sub(r"iz(e|es|ed|ing|er|ers|ation|ations|able)\b", lambda m: "is" + m.group(1), form)
        lowered = re.sub(r"iz(e|es|ed|ing|er|ers|ation|ations|able)$", lambda m: "is" + m.group(1), form)
        return lowered != form and lowered in cleaned

    cleaned = {f for f in cleaned if not has_ise_twin(f)}

    # Possessives are not entries of their own; contractions are.
    kept = set()
    for form in cleaned:
        lower = form.lower()
        if lower.endswith("'s") and lower not in contraction_counts:
            continue
        kept.add(form)

    supplement = [(display.replace("’", "'"), frequency)
                  for display, frequency in read_pairs(data / "en-NZ-extra.txt")]
    keep = read_keep(data / "en-NZ-keep.txt")
    for form in keep:
        if not english_display_ok(form):
            raise SystemExit(f"en-NZ-keep.txt: {form!r} is not a valid entry")
    # A capitalised form keeps its twin penalty when the clean-up drops its
    # lowercase twin ("Blvd" after "blvd"): the count is still the lowercase word's.
    lower_set = {f for f in kept if f == f.lower()}
    kept, dropped = clean_english(kept | set(keep), keep, {d for d, _ in supplement})
    print("  dropped: " + ", ".join(f"{rule} {number}" for rule, number in dropped.items()))
    lower_set |= {f for f in kept if f == f.lower()}
    entries = {}
    for display in kept:
        count = count_of(display)
        frequency = scale_frequency(count, max_count) if count else 1
        if keep.get(display):
            frequency = max(frequency, keep[display])
        flags = 0
        if display != display.lower():
            flags |= FLAG_CAPITAL
            if display.lower() in lower_set and count:
                # A listed form whose lowercase twin was dropped ("Dr", "St") has no
                # rival left, so it only pays for sharing the count, as before.
                alone = display in keep and display.lower() not in kept
                frequency = max(1, frequency - (CAPITAL_TWIN_PENALTY if alone else EN_CAPITAL_TWIN_PENALTY))
        entries[display] = [display, key_en(display), frequency, flags]

    # NZ supplement.
    nz_count = 0
    for display, frequency in supplement:
        if not english_display_ok(display):
            print(f"  skipped NZ extra (not valid): {display!r}")
            continue
        flags = FLAG_NZ | (FLAG_CAPITAL if display != display.lower() else 0)
        if display in entries:
            entry = entries[display]
            entry[2] = max(entry[2], frequency)
            entry[3] |= flags
        else:
            entries[display] = [display, key_en(display), frequency, flags]
        nz_count += 1
    print(f"  NZ supplement entries: {nz_count}")

    is_offensive = make_offensive_matcher(data / "offensive-en.txt", key_en)
    for entry in entries.values():
        # "who're" folds to the same key as a flagged word but is not that word.
        if "'" not in entry[0] and is_offensive(entry[1]):
            entry[3] |= FLAG_OFFENSIVE

    return list(entries.values()), "en-NZ"


# --------------------------------------------------------------------------
# Russian


def russian_display_ok(display):
    if not display or len(display.encode("utf-8")) > 255:
        return False
    for ch in display:
        if ch == "-":
            continue
        if not ("а" <= ch.lower() <= "я" or ch.lower() == "ё"):
            return False
    if display[0] == "-" or display[-1] == "-":
        return False
    key = key_ru(display)
    if not key or len(key) > MAX_KEY_LENGTH or not set(key) <= RU_LAYOUT:
        return False
    if len(key) == 1 and key not in RU_SINGLE_WORDS:
        return False
    return True


def build_russian(cache, data):
    freq = read_counts(cache / "freq-ru" / "ru_full.txt")
    max_count = max(freq.values())
    forms, derived = expand_hunspell(cache / "hunspell-ru" / "index.dic", cache / "hunspell-ru" / "index.aff")
    print(f"  ru hunspell: {len(forms)} forms")

    homographs = set(read_words(data / "ru-yo-homographs.txt"))
    candidates = {f for f in forms if russian_display_ok(f)}
    lowered = {f.lower() for f in candidates}

    entries = {}
    dropped_listed = dropped_spurious = demoted = 0
    for display in candidates:
        lower = display.lower()
        has_yo = "ё" in lower
        plain = lower.replace("ё", "е")
        count_plain = freq.get(plain, 0)
        count_exact = freq.get(lower, 0)
        if has_yo:
            if plain in lowered and plain != lower:
                # The dictionary also has the е spelling of this word.
                if plain in homographs:
                    count = count_exact
                elif count_exact >= RU_YO_MIN_RATIO * max(count_plain, 1):
                    count = count_exact + count_plain
                else:
                    dropped_spurious += 1
                    continue
            else:
                # Subtitles mostly write е for ё, so the е count belongs to this word too.
                count = count_exact + count_plain
        else:
            twin_yo = None
            if "е" in lower:
                twin_yo = next(
                    (lower[:i] + "ё" + lower[i + 1:] for i, ch in enumerate(lower)
                     if ch == "е" and (lower[:i] + "ё" + lower[i + 1:]) in lowered),
                    None,
                )
            count = count_exact
            if twin_yo is not None and lower not in homographs:
                yo_is_real = freq.get(twin_yo, 0) >= RU_YO_MIN_RATIO * max(count_plain, 1)
                if yo_is_real:
                    if display not in derived or count_exact < RU_YO_TWIN_MIN_COUNT:
                        # A plain alternative spelling ("еще"): the ё form replaces it.
                        dropped_listed += 1
                        continue
                    # Also a genuine form of another word ("сестры" next to "сёстры"):
                    # keep it, ranked well below the ё form.
                    count = count_exact // RU_YO_TWIN_DEMOTION
                    demoted += 1
        if count < RU_MIN_COUNT:
            continue
        flags = FLAG_CAPITAL if display != lower else 0
        entries[display] = [display, key_ru(display), scale_frequency(count, max_count), flags]
    print(f"  dropped alternative е spellings: {dropped_listed}; demoted е forms kept: {demoted}; "
          f"dropped spurious ё forms: {dropped_spurious}")

    # Penalise capitalised entries that have a lowercase twin.
    lower_forms = {d for d in entries if d == d.lower()}
    for display, entry in entries.items():
        if display != display.lower() and display.lower() in lower_forms:
            entry[2] = max(1, entry[2] - CAPITAL_TWIN_PENALTY)

    is_offensive = make_offensive_matcher(data / "offensive-ru.txt", key_ru)
    for entry in entries.values():
        if is_offensive(entry[1]):
            entry[3] |= FLAG_OFFENSIVE

    return list(entries.values()), "ru-RU"


# --------------------------------------------------------------------------
# .fkd writer


def write_fkd(path, entries, locale):
    """entries: list of [display, key, frequency, flags]."""
    for entry in entries:
        assert 1 <= entry[2] <= 255 or entry[2] == 0, entry
    entries = sorted(entries, key=lambda e: (len(e[1]), -e[2], e[1], e[0]))
    max_key_length = max(len(e[1]) for e in entries)

    pool = bytearray()
    offsets = {}

    def intern(text):
        if text not in offsets:
            offsets[text] = len(pool)
            pool.extend(text.encode("utf-8"))
        return offsets[text]

    entry_bytes = bytearray()
    key_bytes = []
    for display, key, frequency, flags in entries:
        d_off = intern(display)
        k_off = intern(key)
        d_len = len(display.encode("utf-8"))
        k_len = len(key.encode("utf-8"))
        assert d_len <= 255 and k_len <= 255
        entry_bytes += struct.pack("<IIBBBB", d_off, k_off, d_len, k_len, frequency, flags)
        key_bytes.append(key.encode("utf-8"))

    # Length index.
    first = [0] * (max_key_length + 1)
    count = [0] * (max_key_length + 1)
    for number, entry in enumerate(entries):
        length = len(entry[1])
        if count[length] == 0:
            first[length] = number
        count[length] += 1
    length_index = b"".join(struct.pack("<II", first[i], count[i]) for i in range(max_key_length + 1))

    order = sorted(range(len(entries)), key=lambda n: (key_bytes[n], -entries[n][2], n))
    sorted_index = struct.pack(f"<{len(order)}I", *order)

    header_size = 64
    length_index_offset = header_size
    entries_offset = length_index_offset + len(length_index)
    sorted_index_offset = entries_offset + len(entry_bytes)
    string_pool_offset = sorted_index_offset + len(sorted_index)

    header = bytearray()
    header += b"FKD1"
    header += struct.pack("<I", 1)
    header += struct.pack("<I", len(entries))
    header += struct.pack("<I", max_key_length)
    header += struct.pack("<I", length_index_offset)
    header += struct.pack("<I", entries_offset)
    header += struct.pack("<I", sorted_index_offset)
    header += struct.pack("<I", string_pool_offset)
    header += struct.pack("<I", len(pool))
    header += locale.encode("utf-8").ljust(16, b"\0")
    header += b"\0" * 12
    assert len(header) == header_size

    with open(path, "wb") as handle:
        handle.write(header)
        handle.write(length_index)
        handle.write(entry_bytes)
        handle.write(sorted_index)
        handle.write(pool)
    return len(entries), max_key_length, path.stat().st_size


# --------------------------------------------------------------------------


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cache", type=Path, default=here / ".cache")
    parser.add_argument("--data", type=Path, default=here / "data")
    parser.add_argument("--out", type=Path, default=here.parent / "Assets" / "Dictionaries")
    parser.add_argument("--lang", choices=["en-NZ", "ru-RU", "all"], default="all")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    jobs = []
    if args.lang in ("en-NZ", "all"):
        jobs.append(("en-NZ", build_english))
    if args.lang in ("ru-RU", "all"):
        jobs.append(("ru-RU", build_russian))
    for name, builder in jobs:
        print(f"Building {name}")
        entries, locale = builder(args.cache, args.data)
        target = args.out / f"{locale}.fkd"
        total, longest, size = write_fkd(target, entries, locale)
        offensive = sum(1 for e in entries if e[3] & FLAG_OFFENSIVE)
        print(f"  wrote {target}: {total} words, max key length {longest}, "
              f"{size / 1024 / 1024:.2f} MB, {offensive} flagged offensive")
    return 0


if __name__ == "__main__":
    sys.exit(main())
