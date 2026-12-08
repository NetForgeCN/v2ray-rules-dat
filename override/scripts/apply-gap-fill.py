#!/usr/bin/env python3
"""Merge a gap-fill domain list into a generated list.

The gap-fill lists carry domains that the upstream sources do contain but the
build drops: AdGuard rules written as "||domain^." / "||domain^$modifier" /
".domain^", and domains that dnsmasq-china-list has since removed from
accelerated-domains.china.conf.

The merge runs after the "need to remove" lists are applied, so an explicit
removal always wins. A gap entry is also dropped when one of its parent
domains is on the removal list: removing "tagtic.cn" also removes
"g1.tagtic.cn".

Usage: apply-gap-fill.py --gap GAPFILE --remove REMOVEFILE --target LISTFILE
"""
from __future__ import annotations

import argparse
import pathlib
import sys


def read_list(path: pathlib.Path) -> list[str]:
    entries: list[str] = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        entries.append(line)
    return entries


def removed_by(domain: str, removal: set[str]) -> bool:
    if domain in removal:
        return True
    labels = domain.split(".")
    # Parent domains, longest match wins: the most specific removal counts.
    return any(".".join(labels[i:]) in removal for i in range(1, len(labels) - 1))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gap", required=True, type=pathlib.Path)
    parser.add_argument("--remove", required=True, type=pathlib.Path)
    parser.add_argument("--target", required=True, type=pathlib.Path)
    args = parser.parse_args()

    removal = {entry.lower() for entry in read_list(args.remove)}
    gap_entries = read_list(args.gap)
    if not gap_entries:
        print(f"gap-fill: {args.gap} is empty", file=sys.stderr)
        return 1

    kept: list[str] = []
    skipped = 0
    for entry in gap_entries:
        domain = entry.lower()
        if removed_by(domain, removal):
            skipped += 1
            continue
        kept.append(domain)

    existing = read_list(args.target) if args.target.exists() else []
    merged = sorted({entry.lower() for entry in existing} | set(kept))
    args.target.write_text("".join(f"{item}\n" for item in merged), encoding="utf-8")

    added = len(merged) - len({entry.lower() for entry in existing})
    print(
        f"gap-fill: {args.target.name}: {len(gap_entries)} gap entries, "
        f"{skipped} skipped by need-to-remove, {added} added, {len(merged)} total"
    )
    if not merged:
        print(f"gap-fill: {args.target} became empty", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
