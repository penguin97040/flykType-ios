#!/usr/bin/env python3
"""Builds the flykType word-pair (bigram) models (Assets/Bigrams/*.fkb).

Usage (from the repository root, after building the dictionaries):

    python3 -I Tools/build_bigrams.py --cache Tools/.cache --data Tools/data \
        --dictionaries Assets/Dictionaries --out Assets/Bigrams [--lang en-NZ|ru-RU|all]

The sentences come from the Tatoeba per-language exports, downloaded by
Tools/fetch.sh into Tools/.cache/tatoeba/ (see Tools/SOURCES.md). Nothing
downloaded is ever executed; it is only read as data. Every next word must be in
the language's .fkd dictionary and not flagged offensive, and it is written in the
dictionary's display form. The .fkb layout is the contract in docs/ARCHITECTURE.md
("Data formats"). Only the Python standard library is used.
"""

import argparse
import bz2
import math
import re
import struct
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

# --------------------------------------------------------------------------
# Constants

FLAG_CAPITAL = 1
FLAG_OFFENSIVE = 2

# A pair must be seen at least this many times to be kept.
MIN_PAIR_COUNT = {"en-NZ": 3, "ru-RU": 3}
# Most next words kept for one previous word.
TOP_NEXT_WORDS = 8
# Scores are log10(probability) on a fixed scale: 255 is certain, and each step down
# is 1/51 of a power of ten, so 1 is about 1 in 100,000. Docs/ARCHITECTURE.md has
# the same numbers.
SCORE_STEPS_PER_DECADE = 51

# Sentence-ending punctuation: the next word starts a new sentence.
SENTENCE_END = set(".!?…")
# English abbreviations whose full stop doesn't end a sentence ("Mr. Smith").
EN_ABBREVIATIONS = {"mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs", "mt", "prof"}

# A word: letters, with single apostrophes or hyphens between them.
WORD = r"[^\W\d_]+(?:['\-][^\W\d_]+)*"
CHUNK = re.compile(r"(\W*?)(" + WORD + r")(\W*)")

# Context states while reading a sentence.
START = ""      # the key form of "start of sentence" (empty, so it sorts first)
NONE = None     # no usable previous word (compared with `is`)

# --------------------------------------------------------------------------
# Reading the dictionary


def read_fkd(path):
    """Returns [(display, key, frequency, flags)] from a .fkd file."""
    data = path.read_bytes()
    if data[:4] != b"FKD1":
        raise SystemExit(f"{path} is not a flykType dictionary")
    (version, count, _max_key, _length_index, entries_offset, _sorted_index,
     pool_offset, _pool_size) = struct.unpack_from("<8I", data, 4)
    if version != 1:
        raise SystemExit(f"{path}: unsupported dictionary version {version}")
    result = []
    for i in range(count):
        d_off, k_off, d_len, k_len, frequency, flags = struct.unpack_from(
            "<IIBBBB", data, entries_offset + 12 * i)
        display = data[pool_offset + d_off: pool_offset + d_off + d_len].decode("utf-8")
        key = data[pool_offset + k_off: pool_offset + k_off + k_len].decode("utf-8")
        result.append((display, key, frequency, flags))
    return result


def read_words(path):
    words = []
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if line:
            words.append(line)
    return words


def make_skip_matcher(path):
    """Case-sensitive match on the word as written; a trailing * matches a stem."""
    exact = set()
    stems = []
    for word in read_words(path):
        if word.endswith("*"):
            stems.append(word[:-1])
        else:
            exact.add(word)
    stems = tuple(stems)

    def matches(token):
        return token in exact or (bool(stems) and token.startswith(stems))

    return matches


def strip_marks(text):
    decomposed = unicodedata.normalize("NFD", text)
    return unicodedata.normalize("NFC", "".join(c for c in decomposed if not unicodedata.combining(c)))


# --------------------------------------------------------------------------
# Language rules


class Language:
    def __init__(self, locale, entries, skip):
        self.locale = locale
        self.skip = skip
        self.by_key = defaultdict(list)
        # Lowercase display -> entries, and accent-free lowercase display -> entries.
        self.by_lower = defaultdict(list)
        self.by_fold = defaultdict(list)
        for entry in entries:
            display, key, frequency, flags = entry
            self.by_key[key].append(entry)
            self.by_lower[display.lower()].append(entry)
            self.by_fold[self.fold(display)].append(entry)
        self.cache = {}

    def fold(self, text):
        """Lowercase without accents (and ё as е), for matching corpus spellings."""
        text = text.lower()
        if self.locale == "ru-RU":
            return text.replace("ё", "е")
        return strip_marks(text)

    def clean(self, sentence):
        sentence = unicodedata.normalize("NFC", sentence)
        sentence = sentence.replace("’", "'").replace("‘", "'").replace("ʼ", "'")
        sentence = sentence.replace("‐", "-").replace("‑", "-")
        if self.locale == "ru-RU":
            # Stress marks ("за́мок") are not part of the spelling.
            sentence = sentence.replace("́", "").replace("̀", "")
        return sentence

    def resolve(self, token, initial):
        """The dictionary entry a corpus word stands for, or None."""
        cache_key = (token, initial)
        if cache_key in self.cache:
            return self.cache[cache_key]
        result = None
        same_case = [e for e in self.by_lower.get(token.lower(), ()) if e[0] == token]
        any_case = self.by_lower.get(token.lower(), [])
        if initial and len(any_case) > 1:
            # "Will" at the start of a sentence: the more common spelling wins
            # (capitalised twins are ranked lower in the dictionary).
            result = max(any_case, key=lambda e: (e[2], e[0] == e[0].lower(), e[0]))
        elif same_case:
            result = same_case[0]
        elif any_case:
            result = max(any_case, key=lambda e: (e[2], e[0]))
        else:
            folded = self.by_fold.get(self.fold(token), [])
            if folded:
                # "maori" -> "Māori", "еще" -> "ещё".
                result = max(folded, key=lambda e: (e[2], e[0]))
        self.cache[cache_key] = result
        return result


# --------------------------------------------------------------------------
# Counting


def count_pairs(sentences, language):
    """Returns (pairs, totals): pairs[(context, display)] and totals[context].

    A context is the key form of the previous word, or START. The total for a
    context counts every dictionary word that followed it, including skipped and
    offensive ones, so scores stay honest probabilities."""
    pairs = Counter()
    totals = Counter()
    for sentence in sentences:
        state = START
        for chunk in language.clean(sentence).split():
            match = CHUNK.fullmatch(chunk)
            if not match:
                state = START if SENTENCE_END & set(chunk) else NONE
                continue
            lead, token, trail = match.groups()
            if lead and state != START:
                state = NONE
            initial = state == START
            entry = language.resolve(token, initial)
            if entry is None:
                state = NONE
            else:
                display, key, _frequency, flags = entry
                if state is not None:
                    totals[state] += 1
                    if not (flags & FLAG_OFFENSIVE) and not language.skip(token):
                        pairs[(state, display)] += 1
                state = key
            if trail:
                if (language.locale == "en-NZ" and trail == "." and entry is not None
                        and entry[1] in EN_ABBREVIATIONS):
                    continue
                state = START if SENTENCE_END & set(trail) else NONE
    return pairs, totals


def read_sentences(path):
    with bz2.open(path, "rt", encoding="utf-8") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 3:
                yield parts[2]


def quantise(probability):
    score = round(255 + SCORE_STEPS_PER_DECADE * math.log10(probability))
    return max(1, min(255, score))


def select(pairs, totals, min_count):
    """Returns {context: [(display, score)]}, best first, at most TOP_NEXT_WORDS each."""
    grouped = defaultdict(list)
    for (context, display), count in pairs.items():
        if count >= min_count:
            grouped[context].append((count, display))
    model = {}
    for context, items in grouped.items():
        items.sort(key=lambda item: (-item[0], item[1].encode("utf-8")))
        kept = [(display, quantise(count / totals[context])) for count, display in items[:TOP_NEXT_WORDS]]
        # The file orders by score, then display bytes (the Swift writer has only scores).
        kept.sort(key=lambda item: (-item[1], item[0].encode("utf-8")))
        model[context] = kept
    return model


# --------------------------------------------------------------------------
# .fkb writer


def write_fkb(path, model, keys_of, locale):
    """model: {context key: [(display, score)]}; keys_of: {display: key form}."""
    contexts = sorted(model, key=lambda k: k.encode("utf-8"))
    words = sorted({display for items in model.values() for display, _ in items}, key=lambda d: d.encode("utf-8"))
    word_index = {display: i for i, display in enumerate(words)}

    pool = bytearray()
    offsets = {}

    def intern(text):
        if text not in offsets:
            offsets[text] = len(pool)
            pool.extend(text.encode("utf-8"))
        return offsets[text]

    context_bytes = bytearray()
    pair_bytes = bytearray()
    pair_count = 0
    for context in contexts:
        items = model[context]
        key = context.encode("utf-8")
        assert len(key) <= 255 and 1 <= len(items) <= 255
        context_bytes += struct.pack("<IBBHI", intern(context), len(key), len(items), 0, pair_count)
        for display, score in items:
            assert 1 <= score <= 255
            pair_bytes += struct.pack("<I", word_index[display] | (score << 24))
            pair_count += 1
    word_bytes = bytearray()
    for display in words:
        key = keys_of[display]
        d_len = len(display.encode("utf-8"))
        k_len = len(key.encode("utf-8"))
        assert d_len <= 255 and 1 <= k_len <= 255
        word_bytes += struct.pack("<IIBBH", intern(display), intern(key), d_len, k_len, 0)
    assert len(words) < 1 << 24

    header_size = 64
    contexts_offset = header_size
    words_offset = contexts_offset + len(context_bytes)
    pairs_offset = words_offset + len(word_bytes)
    pool_offset = pairs_offset + len(pair_bytes)

    header = bytearray()
    header += b"FKB1"
    header += struct.pack("<I", 1)
    header += struct.pack("<I", len(contexts))
    header += struct.pack("<I", len(words))
    header += struct.pack("<I", pair_count)
    header += struct.pack("<I", contexts_offset)
    header += struct.pack("<I", words_offset)
    header += struct.pack("<I", pairs_offset)
    header += struct.pack("<I", pool_offset)
    header += struct.pack("<I", len(pool))
    header += locale.encode("utf-8").ljust(16, b"\0")
    header += b"\0" * 8
    assert len(header) == header_size

    with open(path, "wb") as handle:
        handle.write(header)
        handle.write(context_bytes)
        handle.write(word_bytes)
        handle.write(pair_bytes)
        handle.write(pool)
    return len(contexts), len(words), pair_count, path.stat().st_size


# --------------------------------------------------------------------------


JOBS = {
    "en-NZ": ("eng_sentences.tsv.bz2", "bigram-skip-en.txt"),
    "ru-RU": ("rus_sentences.tsv.bz2", "bigram-skip-ru.txt"),
}


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cache", type=Path, default=here / ".cache")
    parser.add_argument("--data", type=Path, default=here / "data")
    parser.add_argument("--dictionaries", type=Path, default=here.parent / "Assets" / "Dictionaries")
    parser.add_argument("--out", type=Path, default=here.parent / "Assets" / "Bigrams")
    parser.add_argument("--lang", choices=["en-NZ", "ru-RU", "all"], default="all")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    for locale, (corpus, skip_file) in JOBS.items():
        if args.lang not in (locale, "all"):
            continue
        print(f"Building {locale}")
        entries = read_fkd(args.dictionaries / f"{locale}.fkd")
        language = Language(locale, entries, make_skip_matcher(args.data / skip_file))
        pairs, totals = count_pairs(read_sentences(args.cache / "tatoeba" / corpus), language)
        model = select(pairs, totals, MIN_PAIR_COUNT[locale])
        keys_of = {display: key for display, key, _f, _fl in entries}
        target = args.out / f"{locale}.fkb"
        contexts, words, pair_count, size = write_fkb(target, model, keys_of, locale)
        print(f"  {sum(totals.values())} word pairs read, {len(pairs)} different")
        print(f"  wrote {target}: {contexts} previous words, {words} next words, {pair_count} pairs, "
              f"{size / 1024 / 1024:.2f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
