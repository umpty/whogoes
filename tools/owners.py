#!/usr/bin/env python3
"""Packs the table of iptoasn.com, which is in the public domain, into data/owners.xz.

usage: tools/owners.py ip2asn-combined.tsv.gz <date of the table>
"""

import gzip
import ipaddress
import lzma
import sys
from collections import Counter
from pathlib import Path

TARGET = Path(__file__).parent.parent / "data/owners.xz"
LONGEST_NAME = 80


def number(value: int) -> bytes:
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def owner(description: str) -> str:
    """The words after the short name of the network, without anything that cannot be seen."""
    name = description.split(" - ", 1)[-1].strip()
    return "".join(character for character in name if character.isprintable())[:LONGEST_NAME].strip()


def read(path: str) -> list[tuple[int, int, tuple[str, str]]]:
    rows: list[tuple[int, int, tuple[str, str]]] = []
    with gzip.open(path, "rt", encoding="utf-8") as lines:
        for line in lines:
            first, _, network, country, description = line.rstrip("\n").split("\t")
            address = ipaddress.ip_address(first)
            start = int(address) if address.version == 4 else int(address) >> 64
            is_known = network != "0"
            who = (owner(description), country if len(country) == 2 and country.isalpha() else "")
            entry = (address.version, start, who if is_known else ("", ""))
            if rows and rows[-1][0] == entry[0] and rows[-1][2] == entry[2]:
                continue
            if rows and rows[-1][:2] == entry[:2]:
                rows.pop()
            rows.append(entry)
    return rows


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    rows = read(sys.argv[1])
    if len(rows) < 100_000:
        sys.exit("the table is too short to be whole")
    order = [who for who, _ in Counter(who for _, _, who in rows).most_common()]
    places = {who: place for place, who in enumerate(order)}
    names = "\n".join(f"{country}\t{name}" for name, country in order).encode()
    parts = [f"whogoes owners 1 {sys.argv[2]}\n".encode(), number(len(names)), names]
    for version, unit in ((4, 256), (6, 65536)):
        family = [row for row in rows if row[0] == version]
        starts, owners, before = bytearray(), bytearray(), 0
        for _, start, who in family:
            # Nearly all begin at a round number. The lowest bit tells whether this one does.
            step = start - before
            if step >> 63:
                sys.exit(f"{ipaddress.ip_address(start)} is too far from the one before")
            starts += number(step // unit << 1) if step % unit == 0 else number(step << 1 | 1)
            owners += number(places[who])
            before = start
        for part in (starts, owners):
            parts += [number(len(family)), number(len(part)), bytes(part)]
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    TARGET.write_bytes(lzma.compress(b"".join(parts), check=lzma.CHECK_CRC32, preset=9))
    print(f"{len(rows)} networks, {len(order)} owners, {TARGET.stat().st_size} bytes")


if __name__ == "__main__":
    main()
