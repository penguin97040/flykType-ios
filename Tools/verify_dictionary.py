#!/usr/bin/env python3
"""Validates flykType .fkd dictionaries and prints statistics and sample lookups.

Usage:

    python3 -I Tools/verify_dictionary.py Assets/Dictionaries/en-NZ.fkd [more.fkd ...]

Checks the 64-byte header, every offset, the length index, the entry ordering
(by key length, then frequency descending), the sorted index (key bytes, then
frequency descending), string-pool bounds, key forms against an independent
folding of the display form, and a set of lookups that must (or must not) hit.
Exits with status 1 if any check fails.
"""

import math
import struct
import sys
import unicodedata
from collections import Counter
from pathlib import Path

EN_LETTERS = set("abcdefghijklmnopqrstuvwxyz")
RU_LAYOUT = set("йцукенгшщзхфывапролджэячсмитьбю")


def fold_en(text):
    text = text.lower().replace("’", "'")
    text = "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c))
    return text.replace("'", "").replace("-", "")


def fold_ru(text):
    return text.lower().replace("ё", "е").replace("ъ", "ь").replace("'", "").replace("-", "")


class Dictionary:
    def __init__(self, path):
        self.path = Path(path)
        self.data = self.path.read_bytes()
        self.errors = []
        self._parse()

    def error(self, message):
        if len(self.errors) < 40:
            self.errors.append(message)

    def _parse(self):
        data = self.data
        if len(data) < 64:
            self.error("file shorter than the header")
            return
        if data[0:4] != b"FKD1":
            self.error(f"bad magic {data[0:4]!r}")
        (self.version, self.word_count, self.max_key_length, self.length_index_offset,
         self.entries_offset, self.sorted_index_offset, self.string_pool_offset,
         self.string_pool_size) = struct.unpack_from("<8I", data, 4)
        self.locale = data[36:52].rstrip(b"\0").decode("utf-8")
        if self.version != 1:
            self.error(f"version {self.version}")
        if any(data[52:64]):
            self.error("reserved bytes not zero")
        if data[36 + len(self.locale.encode()):52].strip(b"\0"):
            self.error("locale not zero-padded")

        expected_length_index = 64
        expected_entries = expected_length_index + (self.max_key_length + 1) * 8
        expected_sorted = expected_entries + self.word_count * 12
        expected_pool = expected_sorted + self.word_count * 4
        for name, actual, expected in (
            ("lengthIndexOffset", self.length_index_offset, expected_length_index),
            ("entriesOffset", self.entries_offset, expected_entries),
            ("sortedIndexOffset", self.sorted_index_offset, expected_sorted),
            ("stringPoolOffset", self.string_pool_offset, expected_pool),
        ):
            if actual != expected:
                self.error(f"{name} is {actual}, expected {expected}")
        if self.string_pool_offset + self.string_pool_size != len(data):
            self.error("file size does not equal pool offset + pool size")
        if self.errors:
            return

        pool = data[self.string_pool_offset:]
        self.pool = pool
        self.entries = []
        for n in range(self.word_count):
            d_off, k_off, d_len, k_len, freq, flags = struct.unpack_from(
                "<IIBBBB", data, self.entries_offset + n * 12)
            if d_off + d_len > len(pool) or k_off + k_len > len(pool):
                self.error(f"entry {n}: string out of the pool")
                return
            try:
                display = pool[d_off:d_off + d_len].decode("utf-8")
                key_bytes = pool[k_off:k_off + k_len]
                key = key_bytes.decode("utf-8")
            except UnicodeDecodeError:
                self.error(f"entry {n}: invalid UTF-8")
                return
            self.entries.append((display, key, key_bytes, freq, flags))

        self.length_index = [struct.unpack_from("<II", data, self.length_index_offset + 8 * i)
                             for i in range(self.max_key_length + 1)]
        self.sorted_index = list(struct.unpack_from(f"<{self.word_count}I", data, self.sorted_index_offset))

    # ---- validation ----------------------------------------------------

    def validate(self):
        if self.errors:
            return
        language = self.locale.split("-")[0]
        fold = fold_ru if language == "ru" else fold_en
        layout = RU_LAYOUT if language == "ru" else EN_LETTERS

        # Length index: contiguous groups covering every entry, in length order.
        cursor = 0
        for length, (first, count) in enumerate(self.length_index):
            if count and first != cursor:
                self.error(f"length {length}: first entry {first}, expected {cursor}")
            for n in range(first, first + count):
                if n >= self.word_count:
                    self.error(f"length {length}: entry {n} out of range")
                    break
                if len(self.entries[n][1]) != length:
                    self.error(f"entry {n} has key length {len(self.entries[n][1])} in group {length}")
                    break
            if count:
                group = self.entries[first:first + count]
                for a, b in zip(group, group[1:]):
                    if a[3] < b[3]:
                        self.error(f"length {length}: frequency not descending at {a[0]!r}/{b[0]!r}")
                        break
            cursor = max(cursor, first + count)
        if cursor != self.word_count:
            self.error(f"length index covers {cursor} of {self.word_count} entries")

        seen = set()
        for n, (display, key, _, freq, flags) in enumerate(self.entries):
            if key != fold(display):
                self.error(f"entry {n}: key {key!r} is not the fold of {display!r}")
            if not key or not set(key) <= layout:
                self.error(f"entry {n}: key {key!r} has letters outside the layout")
            if flags & ~0b111:
                self.error(f"entry {n}: unknown flag bits {flags}")
            has_capital = display != display.lower()
            if bool(flags & 1) != has_capital:
                self.error(f"entry {n}: capital flag wrong for {display!r}")
            if not 1 <= freq <= 255:
                self.error(f"entry {n}: frequency {freq} out of range for {display!r}")
            if display in seen:
                self.error(f"duplicate display form {display!r}")
            seen.add(display)

        # Sorted index: a permutation, ordered by key bytes then frequency descending.
        if sorted(self.sorted_index) != list(range(self.word_count)):
            self.error("sorted index is not a permutation of the entries")
            return
        previous = None
        for n in self.sorted_index:
            entry = self.entries[n]
            current = (entry[2], -entry[3])
            if previous is not None and current < previous:
                self.error(f"sorted index out of order at {entry[0]!r}")
                break
            previous = current

    # ---- lookup --------------------------------------------------------

    def lookup(self, key):
        """Binary search over the sorted index, like the keyboard does."""
        target = key.encode("utf-8")
        low, high = 0, self.word_count
        while low < high:
            mid = (low + high) // 2
            if self.entries[self.sorted_index[mid]][2] < target:
                low = mid + 1
            else:
                high = mid
        found = []
        while low < self.word_count and self.entries[self.sorted_index[low]][2] == target:
            entry = self.entries[self.sorted_index[low]]
            found.append((entry[0], entry[3], entry[4]))
            low += 1
        return found

    def stats(self):
        flags = Counter()
        for _, _, _, _, f in self.entries:
            for bit, name in ((1, "capital"), (2, "offensive"), (4, "NZ")):
                if f & bit:
                    flags[name] += 1
        bands = Counter()
        for entry in self.entries:
            bands[min(entry[3] // 32, 7)] += 1
        lengths = Counter(len(e[1]) for e in self.entries)
        print(f"  locale {self.locale}, version {self.version}, {self.word_count} words, "
              f"max key length {self.max_key_length}, {len(self.data) / 1048576:.2f} MB "
              f"(pool {self.string_pool_size / 1048576:.2f} MB)")
        print("  flags: " + ", ".join(f"{k} {v}" for k, v in sorted(flags.items())))
        print("  frequency bands: " + ", ".join(f"{b * 32}-{b * 32 + 31}: {bands[b]}" for b in sorted(bands)))
        print("  key lengths: " + ", ".join(f"{k}: {lengths[k]}" for k in sorted(lengths)))


def expect(dictionary, problems, key, present=(), absent=(), first=None):
    found = dictionary.lookup(key)
    names = [f[0] for f in found]
    shown = ", ".join(f"{d} (f{f}{'*' if fl & 2 else ''})" for d, f, fl in found) or "no entries"
    print(f"    {key!r} -> {shown}")
    for word in present:
        if word not in names:
            problems.append(f"{key!r}: expected {word!r}")
    for word in absent:
        if word in names:
            problems.append(f"{key!r}: {word!r} must be absent")
    if first is not None and (not names or names[0] != first):
        problems.append(f"{key!r}: expected {first!r} to rank first")


def sample_checks(dictionary):
    problems = []
    language = dictionary.locale.split("-")[0]
    print("  sample lookups (display form, f = frequency, * = offensive):")
    if language == "en":
        expect(dictionary, problems, "dont", present=["don't"], first="don't")
        expect(dictionary, problems, "whanau", present=["whānau"], first="whānau")
        expect(dictionary, problems, "maori", present=["Māori"], first="Māori")
        expect(dictionary, problems, "pakeha", present=["Pākehā"])
        expect(dictionary, problems, "kiaora", present=[])
        expect(dictionary, problems, "kia", present=["kia"])
        expect(dictionary, problems, "aotearoa", present=["Aotearoa"])
        expect(dictionary, problems, "otautahi", present=["Ōtautahi"])
        expect(dictionary, problems, "taupo", present=["Taupō"])
        expect(dictionary, problems, "jandals", present=["jandals"])
        expect(dictionary, problems, "colour", present=["colour"])
        expect(dictionary, problems, "color", absent=["color", "Color"])
        expect(dictionary, problems, "organise", present=["organise"])
        expect(dictionary, problems, "organize", absent=["organize"])
        expect(dictionary, problems, "centre", present=["centre"])
        expect(dictionary, problems, "center", absent=["center"])
        expect(dictionary, problems, "travelling", present=["travelling"])
        expect(dictionary, problems, "traveling", absent=["traveling"])
        expect(dictionary, problems, "programme", present=["programme"])
        expect(dictionary, problems, "licence", present=["licence"])
        expect(dictionary, problems, "itsa", present=[])
        expect(dictionary, problems, "its", present=["it's"])
        expect(dictionary, problems, "im", present=["I'm"])
        expect(dictionary, problems, "in", present=["in"], absent=["In", "IN"], first="in")
        expect(dictionary, problems, "now", present=["now"], absent=["NOW"], first="now")
        expect(dictionary, problems, "will", present=["will", "Will"], first="will")
        expect(dictionary, problems, "english", present=["English"])
        expect(dictionary, problems, "lol", present=["lol"], absent=["LOL"], first="lol")
        expect(dictionary, problems, "hm", present=["hm"], absent=["h'm", "HM"])
        expect(dictionary, problems, "kia", absent=["KIA"])
        expect(dictionary, problems, "dd", absent=["dd", "DD"])
        expect(dictionary, problems, "th", absent=["th", "Th"])
        expect(dictionary, problems, "lt", absent=["Lt"])
        expect(dictionary, problems, "ltd", absent=["ltd"])
        expect(dictionary, problems, "hmm", present=["hmm"])
        expect(dictionary, problems, "cafe", present=["café"])
        expect(dictionary, problems, "the", present=["the"], first="the")
        expect(dictionary, problems, "fuck", present=["fuck"])
        expect(dictionary, problems, "whore", present=["whore"])
        expect(dictionary, problems, "honor", absent=["honor"])
        expect(dictionary, problems, "fulfill", absent=["fulfill"])
        expect(dictionary, problems, "sulfur", absent=["sulfur"])
    else:
        expect(dictionary, problems, "еще", present=["ещё"], first="ещё")
        expect(dictionary, problems, "все", present=["все", "всё"])
        expect(dictionary, problems, "привет", present=["привет"], first="привет")
        expect(dictionary, problems, "чем", present=["чем", "чём"])
        expect(dictionary, problems, "ее", present=["её"], absent=["ее"])
        expect(dictionary, problems, "идет", present=["идёт"], first="идёт")
        expect(dictionary, problems, "обьем", present=["объём"])
        expect(dictionary, problems, "я", present=["я"])
        expect(dictionary, problems, "москва", present=["Москва"])
        expect(dictionary, problems, "хорошо", present=["хорошо"])
    return problems


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    failed = False
    for path in paths:
        print(f"{path}")
        dictionary = Dictionary(path)
        dictionary.validate()
        if dictionary.errors:
            failed = True
            print("  STRUCTURE ERRORS:")
            for message in dictionary.errors:
                print(f"    {message}")
            continue
        print("  structure OK: header, offsets, length index, entry order, sorted index, key folds")
        dictionary.stats()
        problems = sample_checks(dictionary)
        if problems:
            failed = True
            print("  LOOKUP PROBLEMS:")
            for message in problems:
                print(f"    {message}")
        else:
            print("  lookups OK")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
