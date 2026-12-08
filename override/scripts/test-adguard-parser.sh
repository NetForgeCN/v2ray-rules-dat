#!/bin/sh
# Offline checks for scripts/parse-adguard-rules.py.
#
# The AdGuard DNS filter mixes several rule forms. The build used to match
# only "||domain^" with a strict pattern, which dropped every other form and
# with it real ad/tracker domains. The parser must handle every blocking
# form and must skip the ones that do not block a hostname.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/nf-adguard-tests.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

printf '== python syntax ==\n'
python3 -m py_compile "$SCRIPT_DIR/parse-adguard-rules.py"
printf 'parse-adguard-rules.py syntax OK\n'

printf '== every blocking form is extracted ==\n'
cat > "$TMP/filter.txt" <<'EOF'
! a comment
# another comment
||plain.example^
||with-modifier.example^$important
||with-dot.example^.
.subdomain-form.example^
|single-pipe.example^
||sub.domain.example^
EOF
python3 "$SCRIPT_DIR/parse-adguard-rules.py" "$TMP/filter.txt" > "$TMP/out.txt"
for domain in plain.example with-modifier.example with-dot.example \
              subdomain-form.example single-pipe.example sub.domain.example; do
    grep -qx "$domain" "$TMP/out.txt" || {
        printf 'FAIL: %s was not extracted\n' "$domain" >&2
        exit 1
    }
done
printf 'all blocking forms extracted\n'

printf '== exceptions and badfilter are skipped ==\n'
cat > "$TMP/skip.txt" <<'EOF'
@@||allowed.example^
||blocked.example^$badfilter
EOF
python3 "$SCRIPT_DIR/parse-adguard-rules.py" "$TMP/skip.txt" > "$TMP/skip-out.txt"
if grep -q 'allowed.example' "$TMP/skip-out.txt"; then
    printf 'FAIL: an @@ exception was extracted\n' >&2
    exit 1
fi
if grep -q 'blocked.example' "$TMP/skip-out.txt"; then
    printf 'FAIL: a $badfilter rule was extracted\n' >&2
    exit 1
fi
printf 'exceptions and badfilter skipped\n'

printf '== bare IPs are skipped ==\n'
printf '||192.0.2.1^\n||198.51.100.7^\n' > "$TMP/ip.txt"
python3 "$SCRIPT_DIR/parse-adguard-rules.py" "$TMP/ip.txt" > "$TMP/ip-out.txt"
[ -s "$TMP/ip-out.txt" ] && {
    printf 'FAIL: a bare IP was extracted\n' >&2
    exit 1
}
printf 'bare IPs skipped\n'

printf '== URL rules and single words are skipped ==\n'
printf '|http://tracker.example/path\nnotadomain\n' > "$TMP/url.txt"
python3 "$SCRIPT_DIR/parse-adguard-rules.py" "$TMP/url.txt" > "$TMP/url-out.txt"
[ -s "$TMP/url-out.txt" ] && {
    printf 'FAIL: a URL rule was extracted\n' >&2
    exit 1
}
printf 'URL rules skipped\n'

printf '== the output is sorted and unique ==\n'
printf '||b.example^\n||a.example^\n||b.example^\n' > "$TMP/dup.txt"
python3 "$SCRIPT_DIR/parse-adguard-rules.py" "$TMP/dup.txt" > "$TMP/dup-out.txt"
[ "$(wc -l < "$TMP/dup-out.txt")" -eq 2 ] || {
    printf 'FAIL: the output is not deduplicated\n' >&2
    exit 1
}
[ "$(head -n 1 "$TMP/dup-out.txt")" = "a.example" ] || {
    printf 'FAIL: the output is not sorted\n' >&2
    exit 1
}
printf 'output sorted and unique\n'

printf 'ALL ADGUARD PARSER CHECKS PASSED\n'
