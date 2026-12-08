#!/usr/bin/env python3
"""Extract the domain names from an AdGuard DNS filter.

The upstream filter mixes several rule forms. Only the ones that block a
hostname matter here:

    ||domain^            the common form
    ||domain^$modifier   with a modifier ($important, $dnsrewrite, ...)
    ||domain^.           with a trailing dot
    .domain^             "block this domain and its subdomains"
    |domain^             a single leading pipe

What is deliberately NOT extracted:

    @@...                an exception, i.e. a rule that ALLOWS the domain
    $badfilter           cancels an earlier rule, so it blocks nothing
    |http://...          a URL rule; the host part is not a blocked domain
    comments and blank lines

The previous build used a single strict pattern, `^\\|\\|domain\\^$`, which
matched only the first form. Everything else was silently dropped, so the
published category-ads-all list was missing real ad and tracker domains. The
list changed every day, which made a hand-maintained "gap" list obsolete
within hours.

Usage: parse-adguard-rules.py <filter-file> [<filter-file> ...]
Prints one domain per line, sorted and unique.
"""
from __future__ import annotations

import ipaddress
import pathlib
import re
import sys

# A hostname label: alphanumeric, dashes allowed inside, not at the edges.
LABEL = re.compile(r"^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$")


def is_domain(candidate: str) -> bool:
    """True when the string is a syntactically valid domain name."""
    if not candidate or len(candidate) > 253:
        return False
    labels = candidate.split(".")
    if len(labels) < 2:
        return False
    return all(LABEL.match(label) for label in labels)


def is_ip(candidate: str) -> bool:
    try:
        ipaddress.ip_address(candidate)
    except ValueError:
        return False
    return True


def extract(lines: list[str]) -> set[str]:
    domains: set[str] = set()
    for raw in lines:
        rule = raw.strip()
        if not rule or rule.startswith("!") or rule.startswith("#"):
            continue
        # An exception allows the domain, and $badfilter cancels a rule.
        # Neither contributes a blocked domain.
        if rule.startswith("@@") or "$badfilter" in rule:
            continue
        if rule.startswith("||"):
            body = rule[2:]
        elif rule.startswith("|"):
            body = rule[1:]
        elif rule.startswith("."):
            body = rule[1:]
        else:
            # A plain word or a regex rule: not a domain.
            continue
        # Cut the modifier and the path.
        body = body.split("^")[0].split("$")[0].split("/")[0]
        body = body.strip(".").lower()
        if not body or " " in body:
            continue
        if is_ip(body):
            # A bare IP is not a hostname; DNS-level blocking of an address
            # is a different mechanism.
            continue
        if is_domain(body):
            domains.add(body)
    return domains


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    collected: set[str] = set()
    for name in sys.argv[1:]:
        path = pathlib.Path(name)
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError as error:
            print(f"cannot read {name}: {error}", file=sys.stderr)
            return 1
        collected |= extract(text.splitlines())
    for domain in sorted(collected):
        print(domain)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
