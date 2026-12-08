#!/bin/sh
# Offline checks for the gap-fill merge.
#
# Two gap lists exist, each closing a different hole in the generated lists:
#   reject-adguard-gap.txt  AdGuard rules the strict "||domain^" parser drops
#   direct-cn-gap.txt        domains dnsmasq-china-list has since removed
#
# The merge must never re-add a domain the removal list excludes, and the
# removal list must win over the gap fill.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OVERRIDE_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/nf-gap-tests.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

printf '== gap lists are well-formed ==\n'
for name in reject-adguard-gap direct-cn-gap; do
    FILE="$OVERRIDE_DIR/$name.txt"
    [ -s "$FILE" ] || { printf 'FAIL: %s is empty\n' "$FILE" >&2; exit 1; }
    python3 "$SCRIPT_DIR/validate_list.py" --mode domain --min 50 --max 5000 --unique "$FILE" >/dev/null
    printf '  %s OK (%s entries)\n' "$name" "$(wc -l < "$FILE" | tr -d '[:space:]')"
done

printf '== gap lists do not contain anything the removal lists remove ==\n'
python3 - "$OVERRIDE_DIR" <<'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
pairs = (
    ("reject-adguard-gap.txt", "reject-need-to-remove.txt"),
    ("direct-cn-gap.txt", "direct-need-to-remove.txt"),
)
failed = False
for gap_name, remove_name in pairs:
    removal = {
        line.strip().lower()
        for line in (root / remove_name).read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    }
    for raw in (root / gap_name).read_text(encoding="utf-8").splitlines():
        domain = raw.strip().lower()
        if not domain or domain.startswith("#"):
            continue
        labels = domain.split(".")
        blocked = any(".".join(labels[i:]) in removal for i in range(1, len(labels) - 1))
        if domain in removal or blocked:
            print(f"FAIL: {gap_name} entry is removed by {remove_name}: {domain}", file=sys.stderr)
            failed = True
if failed:
    raise SystemExit(1)
print("no removal-list conflict")
PY

printf '== merge adds every gap entry ==\n'
printf 'alpha.example\n' > "$TMP/target.txt"
python3 "$SCRIPT_DIR/apply-gap-fill.py" \
    --gap "$OVERRIDE_DIR/reject-adguard-gap.txt" \
    --remove "$OVERRIDE_DIR/reject-need-to-remove.txt" \
    --target "$TMP/target.txt" >/dev/null
python3 - "$TMP/target.txt" "$OVERRIDE_DIR/reject-adguard-gap.txt" <<'PY'
import pathlib
import sys

merged = {
    line.strip().lower()
    for line in pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
    if line.strip()
}
gap = {
    line.strip().lower()
    for line in pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").splitlines()
    if line.strip() and not line.startswith("#")
}
missing = gap - merged
if missing:
    for domain in sorted(missing)[:10]:
        print(f"FAIL: gap entry not merged: {domain}", file=sys.stderr)
    raise SystemExit(1)
print("all gap entries merged")
PY

printf '== removal list wins over the gap fill ==\n'
printf 'blocked.example\nkeep.example\n' > "$TMP/remove.txt"
printf 'blocked.example\n' > "$TMP/gap.txt"
printf 'other.example\n' > "$TMP/target.txt"
python3 "$SCRIPT_DIR/apply-gap-fill.py" \
    --gap "$TMP/gap.txt" --remove "$TMP/remove.txt" --target "$TMP/target.txt" >/dev/null
if grep -qx 'blocked.example' "$TMP/target.txt"; then
    printf 'FAIL: removal list was not applied to the gap fill\n' >&2
    exit 1
fi
grep -qx 'other.example' "$TMP/target.txt"
printf 'removal wins\n'

printf '== a parent-domain removal also drops the child ==\n'
printf 'parent.example\n' > "$TMP/remove.txt"
printf 'child.parent.example\n' > "$TMP/gap.txt"
printf 'other.example\n' > "$TMP/target.txt"
python3 "$SCRIPT_DIR/apply-gap-fill.py" \
    --gap "$TMP/gap.txt" --remove "$TMP/remove.txt" --target "$TMP/target.txt" >/dev/null
if grep -qx 'child.parent.example' "$TMP/target.txt"; then
    printf 'FAIL: a parent-domain removal did not drop the child\n' >&2
    exit 1
fi
printf 'parent removal drops child\n'

printf 'ALL GAP-FILL CHECKS PASSED\n'
