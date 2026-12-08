#!/bin/sh
# Offline check for the AdGuard gap-fill merge.
# Verifies that override/reject-adguard-gap.txt is well-formed and that the
# merge logic keeps the removal list authoritative.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OVERRIDE_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/nf-gap-tests.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

GAP="$OVERRIDE_DIR/reject-adguard-gap.txt"
REMOVE="$OVERRIDE_DIR/reject-need-to-remove.txt"

printf '== gap list is well-formed ==\n'
[ -s "$GAP" ] || { printf 'FAIL: %s is empty\n' "$GAP" >&2; exit 1; }
python3 "$SCRIPT_DIR/validate_list.py" --mode domain --min 50 --max 1000 --unique "$GAP" >/dev/null
printf 'gap list OK (%s entries)\n' "$(wc -l < "$GAP" | tr -d '[:space:]')"

printf '== gap list does not contain anything the removal list removes ==\n'
python3 - "$GAP" "$REMOVE" <<'PY'
import pathlib
import sys

gap = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
removal = {
    line.strip().lower()
    for line in pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").splitlines()
    if line.strip() and not line.startswith("#")
}
bad = []
for raw in gap:
    domain = raw.strip().lower()
    if not domain or domain.startswith("#"):
        continue
    labels = domain.split(".")
    if domain in removal or any(".".join(labels[i:]) in removal for i in range(1, len(labels) - 1)):
        bad.append(domain)
if bad:
    for domain in bad:
        print(f"FAIL: gap list entry is removed by need-to-remove: {domain}", file=sys.stderr)
    raise SystemExit(1)
print("no removal-list conflict")
PY

printf '== merge adds every gap entry and keeps removals out ==\n'
printf 'alpha.example\nbeta.example\n' > "$TMP/base.txt"
printf 'alpha.example\nnew-one.example\nnew-two.example\n' > "$TMP/gap.txt"
printf 'beta.example\n' > "$TMP/remove.txt"
cat "$TMP/base.txt" "$TMP/gap.txt" | sort -u > "$TMP/merged.txt"
grep -Fvxif "$TMP/remove.txt" "$TMP/merged.txt" > "$TMP/final.txt"
grep -qx 'new-one.example' "$TMP/final.txt"
grep -qx 'new-two.example' "$TMP/final.txt"
grep -qx 'alpha.example' "$TMP/final.txt"
if grep -qx 'beta.example' "$TMP/final.txt"; then
    printf 'FAIL: removal list was not applied\n' >&2
    exit 1
fi
printf 'merge behaviour OK\n'

printf 'ALL GAP-FILL CHECKS PASSED\n'
