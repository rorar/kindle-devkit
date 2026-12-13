#!/bin/sh
# tests/check-i18n.sh - check the language files in package/i18n.
#
#   1. Every language file has _name and _flag, and the flag image exists.
#   2. Every key of en.txt exists in every other language file, with the
#      same placeholders {1}, {2} ... and the same links [words](name)
#      (AK.linkText); no file has keys that en.txt lacks.
#   3. Every key used in the scripts (msg KEY) and in app.js (t("KEY"))
#      exists in en.txt.
#   4. The kit texts in package/appkit/i18n: keys kit.* only, every key of
#      the kit's en.txt in every kit language file with the same
#      placeholders and links, a kit file for every language of the app, and every
#      key used in appkit.js (kt("KEY")) in the kit's en.txt.
# A missing translation is an error, so a new language is complete or
# visibly incomplete.

REPO=$(cd "$(dirname "$0")/.." && pwd)
DIR=${I18N_CHECK_DIR:-$REPO/package/i18n}
KIT=${I18N_KIT_DIR:-$REPO/package/appkit/i18n}
FAIL=0
fail() { echo "FAIL $1"; FAIL=$((FAIL + 1)); }

keys() { sed -n 's/^\([A-Za-z0-9_.-]*\)=.*/\1/p' "$1" | sort; }
text() { sed -n "s/^$2=//p" "$1" | head -n 1; }
holders() { printf '%s' "$1" | grep -o '{[0-9]}' | sort | tr -d '\n'; }
# linknames TEXT: the names of the links "[words](name)", sorted.
linknames() { printf '%s' "$1" | grep -o '\]([a-z0-9_-]*)' | sort | tr -d '\n'; }

[ -f "$DIR/en.txt" ] || fail "en.txt missing"
for f in "$DIR"/*.txt; do
    c=${f##*/}
    c=${c%.txt}
    [ -n "$(text "$f" _name)" ] || fail "$c: _name missing"
    flag=$(text "$f" _flag)
    [ -f "$REPO/package/appkit/web/flags/$flag.svg" ] || [ -f "$REPO/package/app/waf/flags/$flag.svg" ] ||
        fail "$c: flag image flags/$flag.svg missing"
    dup=$(keys "$f" | uniq -d | head -n 1)
    [ -z "$dup" ] || fail "$c: key $dup appears twice"
    [ "$c" = en ] && continue
    for k in $(keys "$DIR/en.txt"); do
        case "$k" in _*) continue ;; esac
        t=$(text "$f" "$k")
        if [ -z "$t" ]; then
            fail "$c: key $k missing"
        elif [ "$(holders "$t")" != "$(holders "$(text "$DIR/en.txt" "$k")")" ]; then
            fail "$c: key $k has other placeholders than en"
        elif [ "$(linknames "$t")" != "$(linknames "$(text "$DIR/en.txt" "$k")")" ]; then
            fail "$c: key $k has other links than en"
        fi
    done
    for k in $(keys "$f"); do
        [ -n "$(text "$DIR/en.txt" "$k")" ] || fail "$c: key $k is not in en.txt"
    done
done

# shellcheck disable=SC2013 # keys are single words
for k in $(cat "$REPO"/package/*.sh "$REPO"/package/app/*.sh "$REPO"/package/appkit/*.sh |
           grep -o '\bmsg [a-z0-9_]*' | sed 's/^msg //' | sort -u); do
    [ -n "$(text "$DIR/en.txt" "$k")" ] || fail "script key $k is not in en.txt"
done
# shellcheck disable=SC2013 # keys are single words
for k in $(grep -o '\bt("[A-Za-z0-9_.]*"' "$REPO/package/app/waf/app.js" | sed 's/^t("//; s/"$//' | sort -u); do
    [ -n "$(text "$DIR/en.txt" "app.$k")" ] || fail "app key app.$k is not in en.txt"
done

[ -f "$KIT/en.txt" ] || fail "kit: en.txt missing"
for f in "$DIR"/*.txt; do
    c=${f##*/}
    [ -f "$KIT/$c" ] || fail "kit: ${c%.txt} has no kit language file appkit/i18n/$c"
done
for f in "$KIT"/*.txt; do
    c=${f##*/}
    c=kit/${c%.txt}
    dup=$(keys "$f" | uniq -d | head -n 1)
    [ -z "$dup" ] || fail "$c: key $dup appears twice"
    for k in $(keys "$f"); do
        case "$k" in kit.*) ;; *) fail "$c: key $k does not start with kit." ;; esac
        [ -n "$(text "$KIT/en.txt" "$k")" ] || fail "$c: key $k is not in the kit's en.txt"
    done
    [ "$c" = kit/en ] && continue
    for k in $(keys "$KIT/en.txt"); do
        t=$(text "$f" "$k")
        if [ -z "$t" ]; then
            fail "$c: key $k missing"
        elif [ "$(holders "$t")" != "$(holders "$(text "$KIT/en.txt" "$k")")" ]; then
            fail "$c: key $k has other placeholders than en"
        elif [ "$(linknames "$t")" != "$(linknames "$(text "$KIT/en.txt" "$k")")" ]; then
            fail "$c: key $k has other links than en"
        fi
    done
done
# shellcheck disable=SC2013 # keys are single words
for k in $(grep -o '\bkt("[A-Za-z0-9_.]*"' "$REPO/package/appkit/web/appkit.js" | sed 's/^kt("//; s/"$//' | sort -u); do
    [ -n "$(text "$KIT/en.txt" "kit.$k")" ] || fail "kit key kit.$k is not in appkit/i18n/en.txt"
done

echo "check-i18n: $FAIL problem(s)"
[ "$FAIL" -eq 0 ]
