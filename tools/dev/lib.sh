# shellcheck shell=sh
# tools/dev/lib.sh - helpers of tools/dev-check.sh and tools/check-all.sh.
# Sourced, not run. The caller sets REPO to the top folder of the checkout.
# The same file is in kindle-tailscale and kindle-devkit.

REQ=$REPO/tools/dev-requirements.tsv

# repo_id: kindle-tailscale or kindle-devkit, from package/manifest.json.
repo_id() {
    sed -n 's/^ *"id": *"\([^"]*\)".*/\1/p' "$REPO/package/manifest.json" | head -n 1
}

# sibling_repo: the checkout of the other repository, or nothing. Default
# is the folder next to this one; KTS_REPO or KDEV_REPO name another one.
sibling_repo() {
    case $(repo_id) in
        kindle-tailscale) _s=${KDEV_REPO:-$REPO/../kindle-devkit}; _id=kindle-devkit ;;
        kindle-devkit) _s=${KTS_REPO:-$REPO/../kindle-tailscale}; _id=kindle-tailscale ;;
        *) return 1 ;;
    esac
    [ -f "$_s/package/manifest.json" ] || return 1
    grep -q "\"id\": *\"$_id\"" "$_s/package/manifest.json" || return 1
    (cd "$_s" && pwd)
}

# req_rows: the rows of tools/dev-requirements.tsv without comments.
req_rows() { grep -v '^#' "$REQ" | grep -v '^[[:space:]]*$'; }

# req_field TOOL N: column N of the row of TOOL.
req_field() { req_rows | awk -F '\t' -v t="$1" -v n="$2" '$1 == t { print $n; exit }'; }

# version_of TEXT: the first version number in TEXT (1.2, 1.2.3 ...).
version_of() {
    printf '%s\n' "$1" | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1
}

# version_ge A B: true if version A >= version B.
version_ge() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        na = split(a, x, "."); nb = split(b, y, ".")
        n = na > nb ? na : nb
        for (i = 1; i <= n; i++) {
            if ((x[i] + 0) > (y[i] + 0)) exit 0
            if ((x[i] + 0) < (y[i] + 0)) exit 1
        }
        exit 0
    }'
}

# kindle_busybox VERSION: the path of a busybox of that version, built by
# tools/dev/build-busybox.sh. Looks in $KINDLE_BUSYBOX_DIR, /opt and
# ~/.local/opt for busybox-VERSION/busybox and checks its banner.
kindle_busybox() {
    for _d in ${KINDLE_BUSYBOX_DIR:+"$KINDLE_BUSYBOX_DIR"} /opt "${HOME:-/nonexistent}/.local/opt"; do
        _b=$_d/busybox-$1/busybox
        [ -x "$_b" ] || continue
        "$_b" 2>&1 | head -n 1 | grep -q "^BusyBox v$1 " || continue
        echo "$_b"
        return 0
    done
    return 1
}

# dev_ruff ARGS / dev_actionlint ARGS: the tool on PATH if it is new
# enough, else the pinned version through uvx (downloads once).
dev_ruff() {
    if command -v ruff >/dev/null 2>&1 &&
        version_ge "$(version_of "$(ruff --version 2>/dev/null)")" "$(req_field ruff 2)"; then
        ruff "$@"
    elif command -v uvx >/dev/null 2>&1; then
        uvx -q "ruff@$(req_field ruff 3)" "$@"
    else
        return 127
    fi
}
dev_actionlint() {
    if command -v actionlint >/dev/null 2>&1 &&
        version_ge "$(version_of "$(actionlint --version 2>/dev/null | head -n 1)")" "$(req_field actionlint 2)"; then
        actionlint "$@"
    elif command -v uvx >/dev/null 2>&1; then
        _v=$(req_field actionlint 3)
        uvx -q --from "actionlint-py>=$_v,<$_v.999" actionlint "$@"
    else
        return 127
    fi
}

# probe TOOL: runs the probe of TOOL; prints its output, exit 0 if found.
probe() {
    _p=$(req_field "$1" 7)
    if [ "$_p" = - ]; then
        command -v "$1"
    else
        ( eval "$_p" ) 2>/dev/null
    fi
}
