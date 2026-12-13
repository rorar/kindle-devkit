#!/bin/sh
# tools/dev/build-busybox.sh - build a static busybox of a version that
# Kindles ship, for the busybox runs of tests/run.sh.
#
#   sh tools/dev/build-busybox.sh VERSION DEST_DIR
#
# VERSION is 1.28.3 (firmware 5.11 to 5.15) or 1.34.1 (firmware 5.16 to
# 5.19); the emulator read these from the stock root file systems. The
# source comes from busybox.net and must match the SHA-256 below; the
# binary is DEST_DIR/busybox. tools/dev/Containerfile builds both into
# /opt/busybox-VERSION. Needs a C compiler with static libc, make, bzip2.
#
# The build is the default configuration, static, without the applets
# that do not compile with current kernel headers and glibc (tc; for
# 1.28.3 the applets that call stime()). The tests use busybox only as
# "busybox sh" (ash), which keeps its code as in the Kindle's build.
# Password hashing uses busybox's own crypt (USE_BB_CRYPT, the default),
# so the build does not link libcrypt: Arch ships no static libcrypt.a.

set -eu

VERSION=${1:?usage: build-busybox.sh VERSION DEST_DIR}
DEST=${2:?usage: build-busybox.sh VERSION DEST_DIR}
case $VERSION in
    1.28.3) SHA256=ad0d22033f23e696f9a71a4c2f9210194dda39b024a79151f4ac278995332a6e ;;
    1.34.1) SHA256=415fbd89e5344c96acf449d94a6f956dbed62e18e835fc83e064db33a34bd549 ;;
    *) echo "build-busybox: no checksum for version $VERSION" >&2; exit 2 ;;
esac

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TARBALL=busybox-$VERSION.tar.bz2
curl -fsSL --retry 3 -o "$WORK/$TARBALL" "https://busybox.net/downloads/$TARBALL"
echo "$SHA256  $WORK/$TARBALL" | sha256sum -c - >/dev/null || {
    echo "build-busybox: $TARBALL does not match its SHA-256" >&2; exit 1; }
tar -xjf "$WORK/$TARBALL" -C "$WORK"
cd "$WORK/busybox-$VERSION"

make -s defconfig >/dev/null 2>&1
# off: applets that do not build here; on: a static binary
off="TC FEATURE_TC_INGRESS"
case $VERSION in 1.28.*) off="$off DATE RDATE STIME HWCLOCK FEATURE_HWCLOCK_ADJTIME_FHS" ;; esac
for o in $off; do
    sed -i "s/^CONFIG_$o=y\$/# CONFIG_$o is not set/" .config
done
sed -i 's/^# CONFIG_STATIC is not set$/CONFIG_STATIC=y/' .config
grep -q '^CONFIG_USE_BB_CRYPT=y$' .config || { echo "build-busybox: CONFIG_USE_BB_CRYPT is off" >&2; exit 1; }
yes "" | make -s oldconfig >/dev/null 2>&1 || true
make -s -j"$(nproc 2>/dev/null || echo 2)" CRYPT_AVAILABLE=n busybox >"$WORK/build.log" 2>&1 || {
    tail -n 40 "$WORK/build.log" >&2; echo "build-busybox: build of $VERSION failed" >&2; exit 1; }

mkdir -p "$DEST"
cp busybox "$DEST/busybox"
"$DEST/busybox" 2>&1 | head -n 1
