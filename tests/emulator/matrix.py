#!/usr/bin/env python3
"""matrix.py - run the emulator scenarios over many Kindle firmware versions.

Run with python3 -I. The same file is in kindle-tailscale and kindle-devkit
(tests/emulator/matrix.py); change both.

  matrix.py candidates            FTVDB -> firmware-candidates.tsv (all versions
                                  of every Kindle model the emulator knows)
  matrix.py pin KEY... | --next N download candidates, check the MD5 of FTVDB,
                                  add rows with their SHA-256 to firmware.tsv
  matrix.py run [--jobs 2] [--keep all|instance|none] [--only KEY...] [--limit N]
                                  setup.sh + run.sh for each row, in priority
                                  order, skipping rows that already have a result
                                  for the same package state (resumable)
  matrix.py report                summary as Markdown and TSV
  matrix.py status                rows done, rows queued, candidates not pinned
  matrix.py retest KEY...         queue rows again (after a fix of the tests)
  matrix.py nightly [--jobs 1] [--max-pin 3] [--keep instance] [--no-discover] [--no-run]
                                  the unattended run: refresh the candidates,
                                  pin firmware newer than the pinned rows, run
                                  what has no result, classify, write a summary.
                                  Exit 0: nothing to do for a person. 1: a row
                                  is PACKAGE or SOURCE (regression or changed
                                  download). 3: no regression, but something
                                  needs a look (rows stuck, discovery failed).

Every result gets a class from classify.py and known-quirks.tsv: PASS, KNOWN
(only failures listed there), PACKAGE (a failed check nobody listed),
UNSUPPORTED (the emulator cannot run this firmware), INFRA (retried; after
3 times in a row the row is "stuck" and waits for a person), SOURCE.

Data:
  firmware.tsv             pinned rows (in the repository): key, model, version,
                           url, sha256, md5, jailbreak, expected TUN, kernel,
                           scenario set, priority, note
  firmware-candidates.tsv  every version FTVDB lists (in the repository): key,
                           model, version, url, md5, priority, reason
  $KINDLE_EMU_CACHE/matrix/<repo>/results.tsv   one line per finished row
  $KINDLE_EMU_CACHE/matrix/<repo>/summary.{md,tsv}
  $KINDLE_EMU_CACHE/matrix/<repo>/nightly/latest.{md,json}  and one file per night
  $KINDLE_EMU_CACHE/firmware-auto.tsv           rows pinned by "nightly" (same
                           columns as firmware.tsv; never written to the
                           repository; "pin --promote" prints them for a commit)
  $KINDLE_EMU_CACHE/firmware-candidates-auto.tsv  candidates fetched by "nightly"

Keep policy after a row (--keep): all (default) keeps the download and the
instance; instance deletes the .bin after the import; none also deletes the
instance and the imported firmware (smallest cache, slowest rerun).
"""

import argparse
import concurrent.futures
import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))  # python3 -I leaves the script folder out
sys.dont_write_bytecode = True  # no __pycache__ in the repository
import classify  # noqa: E402
REPO = HERE.parent.parent
REPO_NAME = json.loads((REPO / "package" / "manifest.json").read_text())["id"]
CACHE = Path(os.environ.get("KINDLE_EMU_CACHE", Path.home() / ".cache" / "kindle-emu"))
EINK = CACHE / "eink-emulator"
FIRMWARE_TSV = HERE / "firmware.tsv"
FIRMWARE_AUTO = Path(os.environ.get("FIRMWARE_AUTO", CACHE / "firmware-auto.tsv"))
CANDIDATES_TSV = HERE / "firmware-candidates.tsv"
CANDIDATES_AUTO = CACHE / "firmware-candidates-auto.tsv"
STATE = CACHE / "matrix" / REPO_NAME
RESULTS = STATE / "results.tsv"
FTVDB = "https://raw.githubusercontent.com/FTVDB/FTVDB/main/database/firmware/{}.json"

FW_COLS = ["key", "model", "version", "url", "sha256", "md5", "jailbreak", "tun", "kernel", "set", "priority", "note"]
CAND_COLS = ["key", "model", "version", "url", "md5", "priority", "reason"]
RES_COLS = ["key", "package", "status", "scenarios", "kernel", "tun_reason", "kpm", "seconds", "log", "date",
            "class", "reason", "commit", "version"]
# A row with this many ERROR results in a row (same package state) is stuck:
# it is not started again until "matrix.py retest KEY".
MAX_ERRORS = 3
# Where Amazon serves update packages. "pin" refuses every other URL: the
# candidate list comes from FTVDB, a third party.
ALLOWED_URLS = (
    "https://s3.amazonaws.com/firmwaredownloads/",
    "https://s3.amazonaws.com/G7G_FirmwareUpdates_WebDownloads/",
    "https://d1s31zyz7dcc2d.cloudfront.net/",
)
MAX_FIRMWARE_BYTES = 2 << 30
MIN_FREE_BYTES = 10 << 30

# Short names for keys, and what the firmware analysis (research matrix)
# says about each model's kernel. The expectation of a new row comes from
# here; the run checks it.
#   tun: builtin (CONFIG_TUN=y), no_match (no TUN, no bundled module), - (n/a)
#   kernel: ok (>= 3.2, Go's minimum) or old
#   set: scenario set of run.sh; mem: guest RAM; jb: jailbreak in the emulator
MODELS = {
    "kindle-paperwhite-2": ("pw2", "-", "old", "oldkernel", "jbsh221"),
    "kindle-basic-2014": ("kt2", "-", "old", "oldkernel", "jbsh221"),
    "kindle-voyage": ("kv", "-", "old", "oldkernel", "jbsh221"),
    "kindle-paperwhite-3": ("pw3", "-", "old", "oldkernel", "jbsh221"),
    "kindle-oasis-1": ("koa1", "-", "old", "oldkernel", "jbsh221"),
    "kindle-basic-2016": ("kt3", "no_match", "ok", "device", "jbsh221"),
    "kindle-oasis-2": ("koa2", "no_match", "ok", "device", "jbsh221"),
    "kindle-paperwhite-4": ("pw4", "no_match", "ok", "device", "jbsh221"),
    "kindle-kt4": ("kt4", "no_match", "ok", "device", "jbsh221"),
    "kindle-oasis-3": ("koa3", "no_match", "ok", "device", "jbsh221"),
    "kindle-paperwhite-5": ("pw5", "builtin", "ok", "device", "jbsh221"),
    "kindle-basic-2022": ("kt5", "builtin", "ok", "device", "jbsh221"),
    "kindle-scribe-1": ("ks1", "builtin", "ok", "device", "jbsh221"),
    "kindle-basic-2024": ("kt6", "builtin", "ok", "device", "jbsh221"),
    "kindle-paperwhite-6": ("pw6", "builtin", "ok", "device", "jbsh221"),
    "kindle-scribe-2": ("ks2", "builtin", "ok", "device", "jbsh221"),
    "kindle-colorsoft": ("cs", "builtin", "ok", "device", "jbsh221"),
    "kindle-scribe-3": ("ks3", "no_match", "ok", "device", "jbsh221"),
    "kindle-scribe-colorsoft": ("ksc", "no_match", "ok", "device", "jbsh221"),
    "kindle-basic-2026": ("kt7", "builtin", "ok", "device", "jbsh221"),
    "kindle-paperwhite-7": ("pw7", "builtin", "ok", "device", "skip-nojbsh"),  # eink --jbsh refuses it
    "kindle-colorsoft-2": ("cs2", "builtin", "ok", "device", "jbsh221"),
}
# Versions around jailbreak and ABI boundaries (KindleModding jailbreak data):
# 5.16.2.1.1/5.16.3 kindlepw2 -> kindlehf; 5.18.1.1.1 end of SpringBreak on
# PW4/KT4; 5.18.5.0.1 end of AdBreak; 5.19.2 end of SpiderCat on PW5/KT5;
# 5.20.3 end of Vera.
BOUNDARIES = {"5.16.2.1.1", "5.16.3", "5.16.3.1", "5.17.1", "5.18.1", "5.18.1.1.1", "5.18.5.0.1", "5.19.2", "5.19.2.0.1", "5.20.3"}
MAX_GUEST_MEM_MB = int(os.environ.get("EMU_MAX_GUEST_MB", "2048"))


def vkey(version):
    return tuple(int(x) for x in version.split("."))


def read_tsv(path, cols):
    if not path.exists():
        return []
    rows = []
    with path.open() as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.rstrip("\n").split("\t")
            rows.append(dict(zip(cols, parts + [""] * (len(cols) - len(parts)))))
    return rows


def write_tsv(path, cols, rows, header):
    with path.open("w") as f:
        f.write(header)
        for r in rows:
            f.write("\t".join(str(r.get(c, "")) for c in cols) + "\n")


def fw_rows():
    """Pinned rows: the repository's firmware.tsv, then this machine's
    firmware-auto.tsv (rows of "nightly"). The first row of a key wins."""
    rows, seen = [], set()
    for r in read_tsv(FIRMWARE_TSV, FW_COLS) + read_tsv(FIRMWARE_AUTO, FW_COLS):
        if r["key"] not in seen:
            seen.add(r["key"])
            rows.append(r)
    return rows


def candidates():
    """Candidates: the repository's list, replaced by the list of the last
    "nightly" if that is there."""
    return read_tsv(CANDIDATES_AUTO if CANDIDATES_AUTO.exists() else CANDIDATES_TSV, CAND_COLS)


def guest_mem_mb(model):
    m = json.loads((EINK / "models.json").read_text())[model]["memory"]
    return int(m[:-1]) * (1024 if m.endswith("G") else 1)


# ---------------------------------------------------------------- candidates

def fetch_candidates(dest):
    """FTVDB -> dest. Returns (number of candidates, notes). Raises OSError
    or ValueError if FTVDB cannot be read or the new list looks wrong; dest
    is then unchanged."""
    models = json.loads((EINK / "models.json").read_text())
    out, notes = [], []
    for model in sorted(set(models) - set(MODELS)):
        if models[model].get("ftvdb_package"):
            notes.append(f"the emulator knows the model {model}, matrix.py has no expectation for it (MODELS)")
    for model, (short, *_rest) in MODELS.items():
        if model not in models:
            notes.append(f"the emulator no longer knows the model {model}")
            continue
        pkg = models[model]["ftvdb_package"]
        req = urllib.request.Request(FTVDB.format(pkg), headers={"User-Agent": "kindle-emu-matrix"})
        with urllib.request.urlopen(req, timeout=60) as r:
            records = json.load(r)
        seen = {}
        for rec in records:
            v, url, md5 = rec.get("versionName", ""), rec.get("url", ""), rec.get("md5", "").lower()
            if not v or not url_allowed(url) or len(md5) != 32 or not all(x.isdigit() for x in v.split(".")):
                if v and url and not url_allowed(url):
                    notes.append(f"{short}-{v}: URL not on the list of Amazon's servers, ignored: {url[:120]}")
                continue
            e = seen.setdefault(v, {"code": int(rec["versionCode"]), "md5": md5, "urls": []})
            if e["md5"] != md5:
                e["conflict"] = True
            e["urls"].append(url)
        versions = sorted((v for v, e in seen.items() if not e.get("conflict")), key=lambda v: seen[v]["code"])
        for i, v in enumerate(versions):
            urls = seen[v]["urls"]
            url = next((u for u in urls if "s3.amazonaws.com/firmwaredownloads/" in u), urls[0])
            reasons = []
            if i == len(versions) - 1:
                reasons.append("newest")
            if i == 0:
                reasons.append("oldest")
            if v in BOUNDARIES:
                reasons.append("boundary")
            prio = 2 if reasons else 4
            if i == len(versions) - 1:
                prio = 1
            out.append({"key": f"{short}-{v}", "model": model, "version": v, "url": url,
                        "md5": seen[v]["md5"], "priority": prio, "reason": ",".join(reasons) or "-"})
    old = read_tsv(dest, CAND_COLS) or read_tsv(CANDIDATES_TSV, CAND_COLS)
    if len(out) < 0.9 * len(old):
        raise ValueError(f"FTVDB gave {len(out)} candidates, the list had {len(old)}: kept the old list")
    tmp = dest.with_name(dest.name + ".new")
    write_tsv(tmp, CAND_COLS, out,
              "# Generated by matrix.py candidates from FTVDB (URLs and MD5 of Amazon's packages).\n"
              "# priority: 1 newest of the model, 2 oldest or jailbreak/ABI boundary, 4 other.\n"
              "# " + "\t".join(CAND_COLS) + "\n")
    tmp.replace(dest)
    return len(out), notes


def cmd_candidates(args):
    n, notes = fetch_candidates(CANDIDATES_TSV)
    for note in notes:
        print(f"note: {note}")
    print(f"{n} candidates in {CANDIDATES_TSV}")


# ---------------------------------------------------------------- pin

def url_allowed(url):
    """Only Amazon's download servers, https, a plain path ending in .bin."""
    p = urllib.parse.urlsplit(url)
    return (url.startswith(ALLOWED_URLS) and not p.query and not p.fragment and ".." not in p.path
            and p.path.endswith(".bin") and all(c.isalnum() or c in "/._+-" for c in p.path))


def head(url):
    """Content-Length and ETag of Amazon's server for url (no redirects)."""
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *a, **k):
            return None
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "kindle-emu-matrix"})
    with urllib.request.build_opener(NoRedirect).open(req, timeout=60) as r:
        return int(r.headers.get("Content-Length", "0")), r.headers.get("ETag", "").strip('"')


def etag_check(path, etag, md5):
    """Compare the file with the ETag of Amazon's S3 server.

    An S3 ETag without "-" is the MD5 of the object; "<hex>-<n>" is the MD5
    of the n part MD5s of a multipart upload. Returns "md5" or "multipart"
    if the file matches, "" if the ETag has another form or no usual part
    size gives n parts (not a mismatch: the part size is unknown), and
    raises RuntimeError if a plain MD5 ETag differs from the file."""
    etag = etag.lower()
    if len(etag) == 32 and all(c in "0123456789abcdef" for c in etag):
        if etag != md5:
            raise RuntimeError(f"ETag of the server {etag} is not the MD5 of the download {md5}")
        return "md5"
    hexpart, _, n = etag.partition("-")
    if len(hexpart) != 32 or not n.isdigit():
        return ""
    size = path.stat().st_size
    for mib in (8, 16, 5, 10, 15, 32, 64, 100, 128):
        part = mib << 20
        if -(-size // part) != int(n):
            continue
        outer = hashlib.md5(usedforsecurity=False)
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(part), b""):
                outer.update(hashlib.md5(chunk, usedforsecurity=False).digest())
        if outer.hexdigest() == hexpart:
            return "multipart"
    return ""


def download_verify(url, dest, md5):
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + ".part")
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--max-redirs", "0", "--max-filesize", str(MAX_FIRMWARE_BYTES),
                    "--retry", "3", "-C", "-", "-o", str(part), url], check=True)
    h_md5, h_sha = hashlib.md5(usedforsecurity=False), hashlib.sha256()
    with part.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h_md5.update(chunk)
            h_sha.update(chunk)
    if h_md5.hexdigest() != md5:
        part.unlink()
        raise RuntimeError(f"MD5 mismatch for {url}: {h_md5.hexdigest()} != {md5}")
    part.replace(dest)
    return h_sha.hexdigest()


def file_hash(path, algo):
    h = hashlib.new(algo, usedforsecurity=False)
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def pin_one(c, target, drop_bin=False, strict=False):
    """Download candidate c, check it and append its row to target.
    Returns the row. Raises RuntimeError with the reason if anything is off;
    nothing is written then. Checks, in this order: the URL is on Amazon's
    servers; the size the server announces is below the limit and fits on
    the disk; the download has the MD5 of the FTVDB record; the ETag of
    Amazon's server agrees where it can be compared. strict (unattended
    runs): an ETag that cannot be compared is a reason not to pin."""
    key, url = c["key"], c["url"]
    if not url_allowed(url):
        raise RuntimeError(f"URL not on the list of Amazon's servers: {url[:120]}")
    if c["model"] not in MODELS:
        raise RuntimeError(f"no expectation for the model {c['model']} (MODELS)")
    dest = CACHE / "firmware" / Path(url).stem / Path(url).name
    try:
        size, etag = head(url)
    except (OSError, ValueError) as e:
        raise RuntimeError(f"HEAD failed: {e}") from None
    if not 0 < size <= MAX_FIRMWARE_BYTES:
        raise RuntimeError(f"the server announces {size} bytes (limit {MAX_FIRMWARE_BYTES})")
    CACHE.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(CACHE).free < size + MIN_FREE_BYTES:
        raise RuntimeError("not enough free disk space for the download")
    try:
        if dest.exists() and file_hash(dest, "md5") == c["md5"]:
            sha = file_hash(dest, "sha256")
        else:
            print(f"{key}: download {url}", flush=True)
            sha = download_verify(url, dest, c["md5"])
    except subprocess.CalledProcessError as e:
        raise RuntimeError(f"download failed (curl exit {e.returncode})") from None
    try:
        anchor = etag_check(dest, etag, c["md5"])
    except RuntimeError:
        dest.unlink(missing_ok=True)
        raise
    if strict and not anchor:
        raise RuntimeError(f"the server's ETag ({etag or 'none'}) cannot be compared with the download; "
                           "pin by hand after a look: matrix.py pin " + key)
    _short, tun, kernel, sset, jb = MODELS[c["model"]]
    note = "expectation from the model's kernel (firmware analysis of another version)"
    if guest_mem_mb(c["model"]) > MAX_GUEST_MEM_MB:
        jb, note = "skip-ram", f"guest RAM {guest_mem_mb(c['model'])} MB > {MAX_GUEST_MEM_MB} MB"
    note += "; checked: MD5 of FTVDB" + (f", S3 ETag ({anchor})" if anchor else "")
    row = {"key": key, "model": c["model"], "version": c["version"], "url": url, "sha256": sha,
           "md5": c["md5"], "jailbreak": jb, "tun": tun, "kernel": kernel, "set": sset,
           "priority": c["priority"], "note": note}
    line = "\t".join(str(row[k]).replace("\t", " ").replace("\n", " ") for k in FW_COLS) + "\n"
    with target.open("a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        if target.stat().st_size == 0:
            f.write("# Rows pinned on this machine by matrix.py (columns as in firmware.tsv).\n")
        f.write(line)
    if drop_bin:
        dest.unlink(missing_ok=True)
    return row


def newer_candidates(rows, cands):
    """Candidates a person did not have to ask for: versions newer than every
    pinned version of their model, newest first per model."""
    newest = {}
    for r in rows:
        newest[r["model"]] = max(newest.get(r["model"], (0,)), vkey(r["version"]))
    pinned = {(r["model"], r["version"]) for r in rows}
    out = [c for c in cands if c["model"] in newest and vkey(c["version"]) > newest[c["model"]]
           and (c["model"], c["version"]) not in pinned]
    return sorted(out, key=lambda c: (c["model"], [-x for x in vkey(c["version"])]))


def cmd_pin(args):
    if args.promote:
        for r in read_tsv(FIRMWARE_AUTO, FW_COLS):
            if r["key"] not in {x["key"] for x in read_tsv(FIRMWARE_TSV, FW_COLS)}:
                print("\t".join(r[k] for k in FW_COLS))
        return 0
    cands = {c["key"]: c for c in candidates()}
    rows = fw_rows()
    pinned = {r["key"] for r in rows}
    keys = list(args.keys)
    if args.next:
        pinned_versions = {(r["model"], r["version"]) for r in rows}
        todo = sorted((c for c in cands.values() if (c["model"], c["version"]) not in pinned_versions),
                      key=lambda c: (int(c["priority"]), c["model"], vkey(c["version"])))
        keys += [c["key"] for c in todo[: args.next]]
    failed = 0
    for key in keys:
        if key in pinned:
            print(f"{key}: already pinned")
            continue
        c = cands.get(key)
        if not c:
            print(f"{key}: not a candidate", file=sys.stderr)
            failed += 1
            continue
        try:
            row = pin_one(c, FIRMWARE_AUTO if args.auto else FIRMWARE_TSV, args.drop_bin, strict=args.auto)
        except RuntimeError as e:
            print(f"{key}: not pinned: {e}", file=sys.stderr)
            failed += 1
            continue
        pinned.add(key)
        print(f"{key}: pinned sha256 {row['sha256']} ({row['note'].split('; ')[-1]})", flush=True)
    return 1 if failed else 0


# ---------------------------------------------------------------- run

def package_state():
    """What a result belongs to: the git trees of package/ and tools/ (so a
    commit that only changes tests or docs keeps the results), plus a hash
    of uncommitted changes there."""
    trees = []
    for d in ("package", "tools"):
        trees.append(subprocess.run(["git", "-C", str(REPO), "rev-parse", f"HEAD:{d}"],
                                    capture_output=True, text=True).stdout.strip())
    state = hashlib.sha256(" ".join(trees).encode()).hexdigest()[:12]
    diff = subprocess.run(["git", "-C", str(REPO), "diff", "HEAD", "--", "package", "tools"],
                          capture_output=True, text=True).stdout
    new = subprocess.run(["git", "-C", str(REPO), "ls-files", "--others", "--exclude-standard", "package", "tools"],
                         capture_output=True, text=True).stdout
    if diff or new:
        return state + "+" + hashlib.sha256((diff + new).encode()).hexdigest()[:8]
    return state


def row_states(state):
    """For each key with results for this package state: (last result,
    number of ERROR results at the end of its history)."""
    out = {}
    for r in read_tsv(RESULTS, RES_COLS):
        if r["package"] != state:
            continue
        _last, errors = out.get(r["key"], (None, 0))
        out[r["key"]] = (r, errors + 1 if r["status"] == "ERROR" else 0)
    return out


def done_keys(state):
    """Rows that need no run: the last result is final (PASS, FAIL, SKIP),
    or the row is stuck (MAX_ERRORS errors in a row). RETEST queues again."""
    return {k for k, (last, errors) in row_states(state).items()
            if last["status"] in ("PASS", "FAIL", "SKIP") or errors >= MAX_ERRORS}


def stuck_keys(state):
    return {k for k, (_last, errors) in row_states(state).items() if errors >= MAX_ERRORS}


def record(res):
    STATE.mkdir(parents=True, exist_ok=True)
    new = not RESULTS.exists()
    with RESULTS.open("a") as f:
        if new:
            f.write("# " + "\t".join(RES_COLS) + "\n")
        fcntl.flock(f, fcntl.LOCK_EX)
        f.write("\t".join(str(res.get(c, "")).replace("\t", " ").replace("\n", " ") for c in RES_COLS) + "\n")


def head_commit():
    """For each result: the last commit that changed package/ or tools/
    (what package_state hashes; a commit of tests or docs keeps it) and the
    package version."""
    rev = subprocess.run(["git", "-C", str(REPO), "log", "-1", "--format=%h", "HEAD", "--", "package", "tools"],
                         capture_output=True, text=True).stdout.strip()
    version = json.loads((REPO / "package" / "manifest.json").read_text()).get("version", "")
    if isinstance(version, list):
        version = ".".join(str(x) for x in version)
    return rev, version


def wait_for_instance(key):
    """Another process (the other repository's matrix, a run by hand) may
    have the instance: wait up to EMU_INSTANCE_WAIT seconds (default 1800)
    instead of recording an infrastructure error. False if it stayed busy."""
    lock = EINK / "machines" / key.replace(".", "_") / ".test-lock"
    deadline = time.time() + int(os.environ.get("EMU_INSTANCE_WAIT", "1800"))
    while lock.exists():
        with lock.open("a") as f:
            try:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                fcntl.flock(f, fcntl.LOCK_UN)
                return True
            except OSError:
                pass
        if time.time() > deadline:
            return False
        time.sleep(30)
    return True


def mem_available_mb():
    for line in Path("/proc/meminfo").read_text().splitlines():
        if line.startswith("MemAvailable:"):
            return int(line.split()[1]) // 1024
    return 1 << 20


def wait_for_memory(model):
    """Do not start a VM on a host that is short of memory: wait up to
    EMU_MEM_WAIT seconds (default 900) for the guest RAM + 1 GiB cap plus
    EMU_HOST_RESERVE_MB (default 2048). False if it never got free."""
    need = guest_mem_mb(model) + 1024 + int(os.environ.get("EMU_HOST_RESERVE_MB", "2048"))
    deadline = time.time() + int(os.environ.get("EMU_MEM_WAIT", "900"))
    while mem_available_mb() < need:
        if time.time() > deadline:
            return False
        time.sleep(20)
    return True


STATUS_OF = {"PASS": "PASS", "KNOWN": "FAIL", "PACKAGE": "FAIL", "UNSUPPORTED": "SKIP", "INFRA": "ERROR", "SOURCE": "ERROR"}


def verdict_text(v):
    """One line for the column "reason" of results.tsv."""
    bad = [f"{f['scenario']}: {f['check']}" for f in v["failed"] if not f["quirk"]]
    text = v["reason"]
    if bad:
        text += " [" + "; ".join(bad[:6]) + ("; ..." if len(bad) > 6 else "") + "]"
    elif v["evidence"] and v["class"] in ("INFRA", "UNSUPPORTED", "SOURCE"):
        text += " [" + v["evidence"][-1][:200] + "]"
    if v["fixed"]:
        text += " (stale quirks: " + ", ".join(sorted({f["quirk"] for f in v["fixed"]})) + ")"
    return text.replace(str(Path.home()), "~")


def run_row(row, state, keep, lock_note):
    key = row["key"]
    # Several matrix processes may run at once: one row, one process.
    (STATE / "locks").mkdir(parents=True, exist_ok=True)
    lockf = (STATE / "locks" / f"{key}.lock").open("w")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return {"key": key, "status": "BUSY", "scenarios": "another matrix process runs this row"}
    if key in done_keys(state):
        return {"key": key, "status": "DONE", "scenarios": "already has a result"}
    if row["jailbreak"] in ("jbsh221", "jbsh260") and not wait_for_memory(row["model"]):
        # Not recorded: the host was busy, the row stays queued.
        return {"key": key, "status": "BUSY", "scenarios": "not enough free memory on the host"}
    if row["jailbreak"] in ("jbsh221", "jbsh260") and not wait_for_instance(key):
        return {"key": key, "status": "BUSY", "scenarios": "another run uses the instance"}
    if shutil.disk_usage(CACHE).free < MIN_FREE_BYTES:
        return {"key": key, "status": "BUSY", "scenarios": f"less than {MIN_FREE_BYTES >> 30} GiB free in the cache"}
    t0 = time.time()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    log = CACHE / "logs" / REPO_NAME / f"matrix-{stamp}-{key}"
    log.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, KINDLE_EMU_CACHE=str(CACHE))
    commit, version = head_commit()
    res = {"key": key, "package": state, "log": str(log), "date": time.strftime("%Y-%m-%d %H:%M"),
           "commit": commit, "version": version}
    if row["jailbreak"] not in ("jbsh221", "jbsh260"):
        res.update(status="SKIP", scenarios=f"no jailbreak in the emulator ({row['jailbreak']}; {row['note']})",
                   seconds=0, reason=f"firmware.tsv says {row['jailbreak']}")
        res["class"] = "UNSUPPORTED"
        record(res)
        return res
    with (log / "setup.log").open("w") as out:
        rc = subprocess.run([str(HERE / "setup.sh"), key], env=dict(env, EMU_LOG_DIR=str(log / "setup")),
                            stdout=out, stderr=subprocess.STDOUT).returncode
    if rc != 0:
        tail = (log / "setup.log").read_text(errors="replace").strip().splitlines()[-1:]
        # A firmware the emulator cannot import, create or jailbreak is a
        # result (SKIP), not an error; classify.py knows the signatures.
        v = classify.classify(log, key, REPO_NAME)
        res.update(status=STATUS_OF[v["class"]], scenarios="setup: " + (tail[0] if tail else "failed"),
                   seconds=int(time.time() - t0), reason=verdict_text(v))
        res["class"] = v["class"]
        record(res)
        return res
    for attempt in (1, 2):
        run_dir = log / ("run" if attempt == 1 else "run-retry")
        with (log / f"{run_dir.name}.log").open("w") as out:
            rc = subprocess.run([str(HERE / "run.sh"), "-m", key], env=dict(env, EMU_LOG_DIR=str(run_dir)),
                                stdout=out, stderr=subprocess.STDOUT).returncode
        summary = run_dir / "summary.txt"
        lines = [ln.split() for ln in (summary.read_text().splitlines() if summary.exists() else []) if ln.strip()]
        infra = [" ".join(ln[1:]) for ln in lines if len(ln) >= 3 and ln[2] == "INFRA"]
        if not infra and lines:
            break
        # The VM died, did not boot, or was busy: not a result of the package.
        if attempt == 1:
            print(f"{key}: infrastructure problem ({'; '.join(infra) or 'no summary'}), one retry", flush=True)
    scen = [ln[1] + ":" + ln[2] for ln in lines if len(ln) >= 3 and ln[1] != "-"]
    facts = classify.parse_facts(run_dir / key / "facts.txt")
    if not lines:
        # run.sh ended before its first scenario (the package did not build,
        # a download for the package failed).
        tail = (log / f"{run_dir.name}.log").read_text(errors="replace").strip().splitlines()[-1:]
        v = {"class": "INFRA", "reason": "run.sh gave no summary", "failed": [], "fixed": [], "evidence": tail}
    else:
        v = classify.classify(log, key, REPO_NAME)
    if v["class"] == "PASS" and rc != 0:
        v.update({"class": "PACKAGE", "reason": f"run.sh exit {rc} although no check failed"})
    status = STATUS_OF[v["class"]]
    if v["class"] == "INFRA":
        detail = "infra: " + ("; ".join(infra) or v["reason"])
    elif v["class"] == "UNSUPPORTED":
        detail = v["reason"] + "; " + " ".join(scen)
    else:
        detail = " ".join(scen)
    res.update(status=status, scenarios=detail, reason=verdict_text(v),
               kernel=facts.get("kernel", ""), tun_reason=facts.get("tun_reason", ""),
               kpm=facts.get("kpm", ""), seconds=int(time.time() - t0), log=str(run_dir))
    res["class"] = v["class"]
    (log / "verdict.json").write_text(json.dumps(v, indent=1) + "\n")
    record(res)
    prune(row, keep)
    return res


def prune(row, keep):
    if keep == "all":
        return
    url = row["url"]
    (CACHE / "firmware" / Path(url).stem / Path(url).name).unlink(missing_ok=True)
    if keep == "none":
        subprocess.run([sys.executable, "./eink", "delete", row["key"].replace(".", "_")], cwd=EINK,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if not any(r["model"] == row["model"] and r["version"] == row["version"] and r["key"] != row["key"]
                   and (EINK / "machines" / r["key"].replace(".", "_")).exists() for r in fw_rows()):
            shutil.rmtree(EINK / "firmware" / "versions" / row["model"] / row["version"], ignore_errors=True)


def queue(args, state):
    rows = fw_rows()
    if args.only:
        rows = [r for r in rows if r["key"] in args.only]
    done = done_keys(state)
    rows = [r for r in rows if r["key"] not in done]
    # Each model's first row early (distinct kernels first), then by priority.
    seen, first, rest = set(), [], []
    for r in sorted(rows, key=lambda r: (int(r["priority"] or 9), r["model"], vkey(r["version"]))):
        (rest if r["model"] in seen else first).append(r)
        seen.add(r["model"])
    rows = first + rest
    return rows[: args.limit] if args.limit else rows


def run_rows(args, state):
    """Run the queue once. Returns the results of this call."""
    rows = queue(args, state)
    print(f"package state {state}; {len(rows)} rows to run with {args.jobs} job(s)", flush=True)
    if not rows:
        return []
    subprocess.run([str(HERE / "setup.sh"), "--tools"], check=True, env=dict(os.environ, KINDLE_EMU_CACHE=str(CACHE)))
    out = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(run_row, r, state, args.keep, None): r["key"] for r in rows}
        for fut in concurrent.futures.as_completed(futs):
            r = fut.result()
            out.append(r)
            print(f"{r['key']:24} {r['status']:5} {r.get('class', ''):11} {r.get('seconds', 0):>5}s "
                  f"{r.get('scenarios', '')}", flush=True)
    return out


def cmd_run(args):
    run_rows(args, package_state())
    cmd_report(args)


def cmd_retest(args):
    state = package_state()
    known = {r["key"] for r in fw_rows()}
    for key in args.keys:
        if key not in known:
            print(f"{key}: not a pinned row", file=sys.stderr)
            continue
        record({"key": key, "package": state, "status": "RETEST", "scenarios": args.reason or "queued again by hand",
                "date": time.strftime("%Y-%m-%d %H:%M")})
        print(f"{key}: queued again")


# ---------------------------------------------------------------- nightly

def last_results(state):
    """The row verdicts for this package state, results without a class
    (written by an older matrix.py) classified now from their logs."""
    out = {}
    for key, (r, errors) in row_states(state).items():
        if r["status"] == "RETEST":
            continue
        cls, reason = r["class"], r["reason"]
        if not cls:
            if r["status"] == "PASS":
                cls, reason = "PASS", ""
            elif r["status"] == "FAIL" and r["log"] and Path(r["log"]).is_dir():
                log = Path(r["log"])
                v = classify.classify(log.parent if log.name in ("run", "run-retry") else log, key, REPO_NAME)
                cls, reason = (v["class"], verdict_text(v)) if v["class"] in ("KNOWN", "PACKAGE") else ("PACKAGE", r["scenarios"])
            else:
                cls = {"FAIL": "PACKAGE", "SKIP": "UNSUPPORTED", "ERROR": "INFRA"}.get(r["status"], "INFRA")
                reason = r["scenarios"]
        out[key] = dict(r, **{"class": cls, "reason": reason, "errors": errors})
    return out


def upstream_notes():
    """Say when a pinned tool has a newer upstream commit. Only a note: a
    new emulator may support more firmware, but taking it is a decision."""
    out = []
    text = (HERE / "setup.sh").read_text()
    for name in ("EINK", "KT"):
        try:
            repo = next(ln.split("=", 1)[1] for ln in text.splitlines() if ln.startswith(f"{name}_REPO="))
            pin = next(ln.split("=", 1)[1] for ln in text.splitlines() if ln.startswith(f"{name}_COMMIT="))
            head_ref = subprocess.run(["git", "ls-remote", repo, "HEAD"], capture_output=True, text=True, timeout=60,
                                      env=dict(os.environ, GIT_TERMINAL_PROMPT="0")).stdout.split()
        except (StopIteration, subprocess.TimeoutExpired, OSError):
            continue
        if head_ref and head_ref[0] != pin:
            out.append(f"{repo} is at {head_ref[0][:10]}, setup.sh pins {pin[:10]}")
    return out


def cmd_nightly(args):
    STATE.mkdir(parents=True, exist_ok=True)
    lock = (STATE / "nightly.lock").open("w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("another nightly run of this repository is active", file=sys.stderr)
        return 3
    t0 = time.time()
    notes, infos, pinned_now = [], [], []
    try:
        classify.load_quirks()
        if not args.no_run:
            subprocess.run([str(HERE / "setup.sh"), "--tools"], check=True, env=dict(os.environ, KINDLE_EMU_CACHE=str(CACHE)))
    except classify.QuirkError as e:
        print(f"known-quirks.tsv: {e}", file=sys.stderr)
        return 3
    except subprocess.CalledProcessError:
        print("setup.sh --tools failed: the emulator is not ready, nothing was tested", file=sys.stderr)
        return 3
    # 1. What is new at Amazon (as far as FTVDB knows).
    if not args.no_discover and not args.no_run:
        try:
            _n, more = fetch_candidates(CANDIDATES_AUTO)
            notes += more
        except (OSError, ValueError, KeyError) as e:
            notes.append(f"candidate list not refreshed: {e}")
        new = newer_candidates(fw_rows(), candidates())
        for c in [c for c in new if MODELS[c["model"]][4].startswith("skip")]:
            infos.append(f"{c['key']}: newer firmware for a model the emulator cannot jailbreak; not pinned")
        new = [c for c in new if not MODELS[c["model"]][4].startswith("skip")]
        for c in new[: args.max_pin]:
            try:
                row = pin_one(c, FIRMWARE_AUTO, drop_bin=False, strict=True)
                pinned_now.append(row)
                print(f"{c['key']}: pinned sha256 {row['sha256']}", flush=True)
            except RuntimeError as e:
                notes.append(f"{c['key']}: new firmware not pinned: {e}")
        if len(new) > args.max_pin:
            infos.append(f"{len(new) - args.max_pin} newer firmware version(s) wait for the next run (--max-pin)")
        infos += upstream_notes()
        listed = {(c["model"], c["version"]): c for c in candidates()}
        for r in fw_rows():
            c = listed.get((r["model"], r["version"]))
            if c and r["md5"] and c["md5"] != r["md5"]:
                notes.append(f"{r['key']}: FTVDB now lists another MD5 than the pinned row")
    # 2. Run what has no result for this state of the package.
    state = package_state()
    before = last_results(state)
    ran = [] if args.no_run else run_rows(args, state)
    cmd_report(args)
    # 3. Verdict.
    after = last_results(state)
    rows = {r["key"]: r for r in fw_rows()}
    stuck = stuck_keys(state)
    groups = {}
    for key in rows:
        r = after.get(key)
        cls = "QUEUED" if r is None else ("STUCK" if key in stuck else r["class"])
        groups.setdefault(cls, []).append(key)
    ran_keys = {r["key"] for r in ran if r["status"] not in ("DONE", "BUSY")}
    busy = [r["key"] for r in ran if r["status"] == "BUSY"]
    if busy:
        notes.append(f"{len(busy)} row(s) not started, the host was short of memory: {' '.join(busy)}")
    regress = sorted(groups.get("PACKAGE", []) + groups.get("SOURCE", []))
    attention = sorted(groups.get("STUCK", []))
    stale = sorted({q for r in after.values() for q in
                    (r["reason"].split("(stale quirks: ")[1].rstrip(")").split(", ") if "(stale quirks: " in r["reason"] else [])})
    for q in stale:
        infos.append(f"known-quirks.tsv: {q} no longer fails where it applies; the line can go")
    code = 1 if regress else (3 if attention or notes else 0)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    head_rev = subprocess.run(["git", "-C", str(REPO), "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    md = [f"# Emulator nightly: {REPO_NAME}", "",
          f"{time.strftime('%Y-%m-%d %H:%M')}, commit {head_rev}, package state {state}, "
          f"{len(ran_keys)} row(s) run in {int(time.time() - t0)} s.", "",
          "**Verdict: " + {0: "OK", 1: "REGRESSION", 3: "NEEDS A LOOK"}[code] + "**", "",
          "| Class | Rows |", "| --- | --- |"]
    order = ["PASS", "KNOWN", "PACKAGE", "SOURCE", "STUCK", "INFRA", "UNSUPPORTED", "QUEUED"]
    md += [f"| {c} | {len(groups.get(c, []))} |" for c in order if groups.get(c)]
    if regress:
        md += ["", "## Regressions or new findings", ""]
        for key in regress:
            new_mark = "" if before.get(key, {}).get("class") == after[key]["class"] else " (new in this run)"
            md += [f"- **{key}** {after[key]['class']}{new_mark}: {after[key]['reason']}",
                   f"  log: {after[key]['log'].replace(str(Path.home()), '~')}"]
    if attention:
        md += ["", "## Stuck rows", "", f"{MAX_ERRORS} infrastructure errors in a row; not started again until "
               "`matrix.py retest KEY`:", ""]
        md += [f"- **{key}**: {after[key]['reason'] or after[key]['scenarios']}" for key in attention]
    if pinned_now:
        md += ["", "## New firmware pinned", ""]
        md += [f"- {r['key']}: {r['url']} sha256 {r['sha256']}" for r in pinned_now]
    if notes:
        md += ["", "## Needs a look", ""] + [f"- {n}" for n in notes]
    if infos:
        md += ["", "## Notes", ""] + [f"- {n}" for n in infos]
    if groups.get("KNOWN"):
        md += ["", "## Known failures", ""] + [f"- {key}: {after[key]['reason']}" for key in sorted(groups["KNOWN"])]
    text = "\n".join(md) + "\n"
    out = STATE / "nightly"
    out.mkdir(exist_ok=True)
    (out / f"{stamp}.md").write_text(text)
    (out / "latest.md").write_text(text)
    (out / "latest.json").write_text(json.dumps(
        {"date": stamp, "repo": REPO_NAME, "commit": head_rev, "package": state, "exit": code,
         "classes": {c: sorted(v) for c, v in groups.items()}, "regressions": regress, "stuck": attention,
         "pinned": [r["key"] for r in pinned_now], "notes": notes, "infos": infos, "ran": sorted(ran_keys)},
        indent=1) + "\n")
    print(text)
    print(f"nightly: {out / 'latest.md'} (exit {code})")
    return code


# ---------------------------------------------------------------- report

def cmd_report(args):
    rows = {r["key"]: r for r in fw_rows()}
    results = {}
    for r in read_tsv(RESULTS, RES_COLS):
        if r["status"] != "RETEST":
            results[r["key"]] = r  # the last result of each row
    STATE.mkdir(parents=True, exist_ok=True)
    cols = ["key", "model", "version", "jailbreak", "expect_tun", "status", "class", "kernel", "tun_reason", "kpm",
            "seconds", "package", "scenarios", "reason", "log"]
    out = []
    for key, fw in sorted(rows.items(), key=lambda kv: (kv[1]["model"], vkey(kv[1]["version"]), kv[0])):
        res = results.get(key, {})
        out.append({"key": key, "model": fw["model"], "version": fw["version"], "jailbreak": fw["jailbreak"],
                    "expect_tun": fw["tun"], "status": res.get("status", "queued"), "class": res.get("class", ""),
                    "reason": res.get("reason", ""), "kernel": res.get("kernel", ""),
                    "tun_reason": res.get("tun_reason", ""), "kpm": res.get("kpm", ""),
                    "seconds": res.get("seconds", ""), "package": res.get("package", ""),
                    "scenarios": res.get("scenarios", ""), "log": res.get("log", "")})
    write_tsv(STATE / "summary.tsv", cols, out, "# " + "\t".join(cols) + "\n")
    with (STATE / "summary.md").open("w") as f:
        f.write(f"# Emulator matrix: {REPO_NAME}\n\n")
        f.write("| Row | Status | Class | Kernel | TUN (expected / got) | KPM | Time | Scenarios | Log |\n")
        f.write("| --- | --- | --- | --- | --- | --- | --- | --- | --- |\n")
        for r in out:
            kern = r["kernel"].split(" (")[0].replace("Linux version ", "") if r["kernel"] else ""
            f.write(f"| {r['key']} | {r['status']} | {r['class'] or '-'} | {kern} | {r['expect_tun']} / {r['tun_reason'] or '-'} | "
                    f"{r['kpm'] or '-'} | {r['seconds'] or '-'}s | {r['scenarios']} | {r['log']} |\n")
        cands = candidates()
        pinned = {(r["model"], r["version"]) for r in rows.values()}
        f.write(f"\nPinned rows: {len(rows)}; with a result: {sum(1 for r in out if r['status'] != 'queued')}; "
                f"candidates not pinned yet: {sum(1 for c in cands if (c['model'], c['version']) not in pinned)}.\n")
    print(f"report: {STATE / 'summary.md'}")


def cmd_status(args):
    state = package_state()
    rows = fw_rows()
    done = done_keys(state)
    cands = candidates()
    pinned = {(r["model"], r["version"]) for r in rows}
    secs = [int(r["seconds"]) for r in read_tsv(RESULTS, RES_COLS) if r["seconds"].isdigit() and int(r["seconds"]) > 0]
    avg = sum(secs) / len(secs) if secs else 600
    left = [r for r in rows if r["key"] not in done]
    unpinned = [c for c in cands if (c["model"], c["version"]) not in pinned]
    print(f"package state {state}")
    print(f"pinned rows: {len(rows)}, done for this state: {len(done)}, queued: {len(left)}")
    stuck = sorted(stuck_keys(state) & {r["key"] for r in rows})
    if stuck:
        print(f"stuck after {MAX_ERRORS} errors in a row (matrix.py retest KEY): {' '.join(stuck)}")
    print(f"candidates not pinned: {len(unpinned)}; of these newer than the pinned rows: {len(newer_candidates(rows, cands))}")
    print(f"average row time: {avg / 60:.1f} min; queued rows about {len(left) * avg / 3600:.1f} h with one job; "
          f"all candidates about {(len(left) + len(unpinned)) * avg / 3600:.1f} h with one job")


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("candidates")
    pp = sub.add_parser("pin")
    pp.add_argument("keys", nargs="*")
    pp.add_argument("--next", type=int, default=0, help="pin the next N candidates by priority")
    pp.add_argument("--drop-bin", action="store_true", help="delete the .bin after pinning")
    pp.add_argument("--auto", action="store_true", help="write to firmware-auto.tsv in the cache, not to the repository")
    pp.add_argument("--promote", action="store_true", help="print the rows of firmware-auto.tsv that firmware.tsv lacks")
    pr = sub.add_parser("run")
    pr.add_argument("--jobs", type=int, default=1)
    pr.add_argument("--keep", choices=["all", "instance", "none"], default="all")
    pr.add_argument("--only", nargs="*")
    pr.add_argument("--limit", type=int, default=0)
    sub.add_parser("report")
    sub.add_parser("status")
    pt = sub.add_parser("retest")
    pt.add_argument("keys", nargs="+")
    pt.add_argument("--reason", default="")
    pn = sub.add_parser("nightly")
    pn.add_argument("--jobs", type=int, default=1)
    pn.add_argument("--keep", choices=["all", "instance", "none"], default="instance")
    pn.add_argument("--max-pin", type=int, default=3, help="pin at most this many new firmware versions per run")
    pn.add_argument("--no-discover", action="store_true", help="do not ask FTVDB, do not pin")
    pn.add_argument("--no-run", action="store_true", help="only the verdict and the summary from the results so far")
    pn.add_argument("--only", nargs="*")
    pn.add_argument("--limit", type=int, default=0)
    args = p.parse_args()
    return {"candidates": cmd_candidates, "pin": cmd_pin, "run": cmd_run, "report": cmd_report,
            "status": cmd_status, "retest": cmd_retest, "nightly": cmd_nightly}[args.cmd](args) or 0


if __name__ == "__main__":
    sys.exit(main())
