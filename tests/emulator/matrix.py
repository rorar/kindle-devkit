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

Data:
  firmware.tsv             pinned rows (in the repository): key, model, version,
                           url, sha256, md5, jailbreak, expected TUN, kernel,
                           scenario set, priority, note
  firmware-candidates.tsv  every version FTVDB lists (in the repository): key,
                           model, version, url, md5, priority, reason
  $KINDLE_EMU_CACHE/matrix/<repo>/results.tsv   one line per finished row
  $KINDLE_EMU_CACHE/matrix/<repo>/summary.{md,tsv}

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
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
REPO_NAME = json.loads((REPO / "package" / "manifest.json").read_text())["id"]
CACHE = Path(os.environ.get("KINDLE_EMU_CACHE", Path.home() / ".cache" / "kindle-emu"))
EINK = CACHE / "eink-emulator"
FIRMWARE_TSV = HERE / "firmware.tsv"
CANDIDATES_TSV = HERE / "firmware-candidates.tsv"
STATE = CACHE / "matrix" / REPO_NAME
RESULTS = STATE / "results.tsv"
FTVDB = "https://raw.githubusercontent.com/FTVDB/FTVDB/main/database/firmware/{}.json"

FW_COLS = ["key", "model", "version", "url", "sha256", "md5", "jailbreak", "tun", "kernel", "set", "priority", "note"]
CAND_COLS = ["key", "model", "version", "url", "md5", "priority", "reason"]
RES_COLS = ["key", "package", "status", "scenarios", "kernel", "tun_reason", "kpm", "seconds", "log", "date"]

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


def guest_mem_mb(model):
    m = json.loads((EINK / "models.json").read_text())[model]["memory"]
    return int(m[:-1]) * (1024 if m.endswith("G") else 1)


# ---------------------------------------------------------------- candidates

def cmd_candidates(args):
    models = json.loads((EINK / "models.json").read_text())
    out = []
    for model, (short, *_rest) in MODELS.items():
        pkg = models[model]["ftvdb_package"]
        req = urllib.request.Request(FTVDB.format(pkg), headers={"User-Agent": "kindle-emu-matrix"})
        with urllib.request.urlopen(req, timeout=60) as r:
            records = json.load(r)
        seen = {}
        for rec in records:
            v, url, md5 = rec.get("versionName", ""), rec.get("url", ""), rec.get("md5", "").lower()
            if not v or not url.startswith("https://") or len(md5) != 32:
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
    write_tsv(CANDIDATES_TSV, CAND_COLS, out,
              "# Generated by matrix.py candidates from FTVDB (URLs and MD5 of Amazon's packages).\n"
              "# priority: 1 newest of the model, 2 oldest or jailbreak/ABI boundary, 4 other.\n"
              "# " + "\t".join(CAND_COLS) + "\n")
    print(f"{len(out)} candidates in {CANDIDATES_TSV}")


# ---------------------------------------------------------------- pin

def download_verify(url, dest, md5):
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + ".part")
    subprocess.run(["curl", "-fsSL", "--retry", "3", "-C", "-", "-o", str(part), url], check=True)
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


def cmd_pin(args):
    cands = {c["key"]: c for c in read_tsv(CANDIDATES_TSV, CAND_COLS)}
    rows = read_tsv(FIRMWARE_TSV, FW_COLS)
    pinned = {r["key"] for r in rows}
    keys = list(args.keys)
    if args.next:
        pinned_versions = {(r["model"], r["version"]) for r in rows}
        todo = sorted((c for c in cands.values() if (c["model"], c["version"]) not in pinned_versions),
                      key=lambda c: (int(c["priority"]), c["model"], vkey(c["version"])))
        keys += [c["key"] for c in todo[: args.next]]
    for key in keys:
        if key in pinned:
            print(f"{key}: already pinned")
            continue
        c = cands.get(key)
        if not c:
            print(f"{key}: not a candidate", file=sys.stderr)
            continue
        dest = CACHE / "firmware" / Path(c["url"]).stem / Path(c["url"]).name
        try:
            if dest.exists() and file_hash(dest, "md5") == c["md5"]:
                sha = file_hash(dest, "sha256")
            else:
                print(f"{key}: download {c['url']}", flush=True)
                sha = download_verify(c["url"], dest, c["md5"])
        except (subprocess.CalledProcessError, RuntimeError) as e:
            print(f"{key}: {e}", file=sys.stderr)
            continue
        _short, tun, kernel, sset, jb = MODELS[c["model"]]
        note = "expectation from the model's kernel (firmware analysis of another version)"
        if guest_mem_mb(c["model"]) > MAX_GUEST_MEM_MB:
            jb, note = "skip-ram", f"guest RAM {guest_mem_mb(c['model'])} MB > {MAX_GUEST_MEM_MB} MB"
        row = {"key": key, "model": c["model"], "version": c["version"], "url": c["url"], "sha256": sha,
               "md5": c["md5"], "jailbreak": jb, "tun": tun, "kernel": kernel, "set": sset,
               "priority": c["priority"], "note": note}
        with FIRMWARE_TSV.open("a") as f:
            f.write("\t".join(str(row[k]) for k in FW_COLS) + "\n")
        pinned.add(key)
        print(f"{key}: pinned sha256 {sha}", flush=True)
        if args.drop_bin:
            dest.unlink(missing_ok=True)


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


def done_keys(state):
    return {r["key"] for r in read_tsv(RESULTS, RES_COLS) if r["package"] == state and r["status"] != "ERROR"}


def record(res):
    STATE.mkdir(parents=True, exist_ok=True)
    new = not RESULTS.exists()
    with RESULTS.open("a") as f:
        if new:
            f.write("# " + "\t".join(RES_COLS) + "\n")
        f.write("\t".join(str(res.get(c, "")).replace("\t", " ").replace("\n", " ") for c in RES_COLS) + "\n")


def parse_facts(path):
    facts = {}
    if path.exists():
        for line in path.read_text(errors="replace").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                facts.setdefault(k, v)
    return facts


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
    t0 = time.time()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    log = CACHE / "logs" / REPO_NAME / f"matrix-{stamp}-{key}"
    log.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, KINDLE_EMU_CACHE=str(CACHE))
    res = {"key": key, "package": state, "log": str(log), "date": time.strftime("%Y-%m-%d %H:%M")}
    if row["jailbreak"] not in ("jbsh221", "jbsh260"):
        res.update(status="SKIP", scenarios=f"no jailbreak in the emulator ({row['jailbreak']}; {row['note']})",
                   seconds=0)
        record(res)
        return res
    with (log / "setup.log").open("w") as out:
        rc = subprocess.run([str(HERE / "setup.sh"), key], env=dict(env, EMU_LOG_DIR=str(log / "setup")),
                            stdout=out, stderr=subprocess.STDOUT).returncode
    if rc != 0:
        tail = (log / "setup.log").read_text(errors="replace").strip().splitlines()[-1:]
        # A jailbreak that does not complete is a result, not an error.
        status = "SKIP" if any("no jailbreak" in t for t in tail) else "ERROR"
        res.update(status=status, scenarios="setup: " + (tail[0] if tail else "failed"), seconds=int(time.time() - t0))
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
    facts = parse_facts(run_dir / key / "facts.txt")
    if infra or not lines:
        status, detail = "ERROR", "infra: " + ("; ".join(infra) or "run.sh gave no summary")
    elif facts.get("jailbreak", "").startswith("incomplete"):
        # The jailbreak does not work on this firmware in the emulator.
        status, detail = "SKIP", "no working jailbreak in the emulator (" + facts["jailbreak"] + "); " + " ".join(scen)
    else:
        status, detail = ("PASS" if rc == 0 else "FAIL"), " ".join(scen)
    res.update(status=status, scenarios=detail if status in ("ERROR", "SKIP") else " ".join(scen),
               kernel=facts.get("kernel", ""), tun_reason=facts.get("tun_reason", ""),
               kpm=facts.get("kpm", ""), seconds=int(time.time() - t0), log=str(run_dir))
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
                   and (EINK / "machines" / r["key"].replace(".", "_")).exists() for r in read_tsv(FIRMWARE_TSV, FW_COLS)):
            shutil.rmtree(EINK / "firmware" / "versions" / row["model"] / row["version"], ignore_errors=True)


def queue(args, state):
    rows = read_tsv(FIRMWARE_TSV, FW_COLS)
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


def cmd_run(args):
    state = package_state()
    rows = queue(args, state)
    print(f"package state {state}; {len(rows)} rows to run with {args.jobs} job(s)", flush=True)
    subprocess.run([str(HERE / "setup.sh"), "--tools"], check=True, env=dict(os.environ, KINDLE_EMU_CACHE=str(CACHE)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(run_row, r, state, args.keep, None): r["key"] for r in rows}
        for fut in concurrent.futures.as_completed(futs):
            r = fut.result()
            print(f"{r['key']:24} {r['status']:5} {r.get('seconds', 0):>5}s {r.get('scenarios', '')}", flush=True)
    cmd_report(args)


# ---------------------------------------------------------------- report

def cmd_report(args):
    rows = {r["key"]: r for r in read_tsv(FIRMWARE_TSV, FW_COLS)}
    results = {}
    for r in read_tsv(RESULTS, RES_COLS):
        results[r["key"]] = r  # the last result of each row
    STATE.mkdir(parents=True, exist_ok=True)
    cols = ["key", "model", "version", "jailbreak", "expect_tun", "status", "kernel", "tun_reason", "kpm",
            "seconds", "package", "scenarios", "log"]
    out = []
    for key, fw in sorted(rows.items(), key=lambda kv: (kv[1]["model"], vkey(kv[1]["version"]), kv[0])):
        res = results.get(key, {})
        out.append({"key": key, "model": fw["model"], "version": fw["version"], "jailbreak": fw["jailbreak"],
                    "expect_tun": fw["tun"], "status": res.get("status", "queued"), "kernel": res.get("kernel", ""),
                    "tun_reason": res.get("tun_reason", ""), "kpm": res.get("kpm", ""),
                    "seconds": res.get("seconds", ""), "package": res.get("package", ""),
                    "scenarios": res.get("scenarios", ""), "log": res.get("log", "")})
    write_tsv(STATE / "summary.tsv", cols, out, "# " + "\t".join(cols) + "\n")
    with (STATE / "summary.md").open("w") as f:
        f.write(f"# Emulator matrix: {REPO_NAME}\n\n")
        f.write("| Row | Status | Kernel | TUN (expected / got) | KPM | Time | Scenarios | Log |\n")
        f.write("| --- | --- | --- | --- | --- | --- | --- | --- |\n")
        for r in out:
            kern = r["kernel"].split(" (")[0].replace("Linux version ", "") if r["kernel"] else ""
            f.write(f"| {r['key']} | {r['status']} | {kern} | {r['expect_tun']} / {r['tun_reason'] or '-'} | "
                    f"{r['kpm'] or '-'} | {r['seconds'] or '-'}s | {r['scenarios']} | {r['log']} |\n")
        cands = read_tsv(CANDIDATES_TSV, CAND_COLS)
        pinned = {(r["model"], r["version"]) for r in rows.values()}
        f.write(f"\nPinned rows: {len(rows)}; with a result: {sum(1 for r in out if r['status'] != 'queued')}; "
                f"candidates not pinned yet: {sum(1 for c in cands if (c['model'], c['version']) not in pinned)}.\n")
    print(f"report: {STATE / 'summary.md'}")


def cmd_status(args):
    state = package_state()
    rows = read_tsv(FIRMWARE_TSV, FW_COLS)
    done = done_keys(state)
    cands = read_tsv(CANDIDATES_TSV, CAND_COLS)
    pinned = {(r["model"], r["version"]) for r in rows}
    secs = [int(r["seconds"]) for r in read_tsv(RESULTS, RES_COLS) if r["seconds"].isdigit() and int(r["seconds"]) > 0]
    avg = sum(secs) / len(secs) if secs else 600
    left = [r for r in rows if r["key"] not in done]
    unpinned = [c for c in cands if (c["model"], c["version"]) not in pinned]
    print(f"package state {state}")
    print(f"pinned rows: {len(rows)}, done for this state: {len(done)}, queued: {len(left)}")
    print(f"candidates not pinned: {len(unpinned)}")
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
    pr = sub.add_parser("run")
    pr.add_argument("--jobs", type=int, default=1)
    pr.add_argument("--keep", choices=["all", "instance", "none"], default="all")
    pr.add_argument("--only", nargs="*")
    pr.add_argument("--limit", type=int, default=0)
    sub.add_parser("report")
    sub.add_parser("status")
    args = p.parse_args()
    {"candidates": cmd_candidates, "pin": cmd_pin, "run": cmd_run, "report": cmd_report,
     "status": cmd_status}[args.cmd](args)


if __name__ == "__main__":
    main()
