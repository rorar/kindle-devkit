#!/usr/bin/env python3
"""classify.py - say what kind of result a matrix row has, from its logs.

Run with python3 -I. The same file is in kindle-tailscale and kindle-devkit
(tests/emulator/classify.py); change both.

  classify.py LOGDIR KEY [--repo ID]   print the verdict of one row as JSON
  classify.py --check                  check known-quirks.tsv (syntax, regex)

LOGDIR is the folder matrix.py makes for a row: setup.log, setup/, run/ and
perhaps run-retry/. A folder of run.sh itself (summary.txt, run.log) works too.

Verdicts (field "class"):
  PASS         every check passed
  KNOWN        checks failed, and every one of them is a line of
               known-quirks.tsv (an emulator quirk or a known package bug)
  PACKAGE      at least one failed check is not known: a regression or a new
               finding. This is the only verdict that needs a person.
  UNSUPPORTED  the emulator cannot import, create or jailbreak this firmware.
               Final for this emulator version; not retried.
  INFRA        the VM died, did not boot in time, a download failed: retried.
  SOURCE       a pinned download no longer has its SHA-256. Needs a person.

known-quirks.tsv, tab-separated: id, class, where, when, pattern, note.
  class    UNSUPPORTED, INFRA, SOURCE (where = setup or infra), or
           EMULATOR, FIRMWARE, PACKAGE-KNOWN (where = a scenario name, * and
           ? allowed). FIRMWARE: Amazon's firmware behaves so, also on a
           device; the check cannot pass there, the package is not at fault.
  where    setup: pattern is searched in the setup logs and the serial log
           infra: pattern is searched in the INFRA lines of summary.txt
           else:  pattern is searched in the text of a failed check
  when     "-" or conditions "fact~regex" joined by " & ". Facts: row, repo,
           and the names of facts.txt (kpm, busybox, kernel, build, ...).
  pattern  Python regular expression (re.search).
The first matching line wins. A quirk whose check passes on a row where it
applies is reported as "fixed": the line is stale and can go.
"""

import fnmatch
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
QUIRKS_TSV = HERE / "known-quirks.tsv"
QUIRK_COLS = ["id", "class", "where", "when", "pattern", "note"]
SETUP_CLASSES = {"UNSUPPORTED", "INFRA", "SOURCE", "EMULATOR"}
CHECK_CLASSES = {"EMULATOR", "FIRMWARE", "PACKAGE-KNOWN", "UNSUPPORTED"}
TAIL_LINES = 60
ANSI = re.compile(r"\x1b\[[0-9;]*m")


class QuirkError(ValueError):
    pass


def load_quirks(path=QUIRKS_TSV):
    quirks = []
    seen = set()
    for n, line in enumerate(Path(path).read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != len(QUIRK_COLS):
            raise QuirkError(f"{path}:{n}: {len(parts)} fields, expected {len(QUIRK_COLS)}")
        q = dict(zip(QUIRK_COLS, parts))
        if q["id"] in seen:
            raise QuirkError(f"{path}:{n}: id {q['id']} twice")
        seen.add(q["id"])
        allowed = SETUP_CLASSES if q["where"] in ("setup", "infra") else CHECK_CLASSES
        if q["class"] not in allowed:
            raise QuirkError(f"{path}:{n}: class {q['class']} not allowed for where={q['where']}")
        try:
            q["re"] = re.compile(q["pattern"])
            q["conds"] = []
            if q["when"] != "-":
                for cond in q["when"].split(" & "):
                    name, rx = cond.split("~", 1)
                    q["conds"].append((name.strip(), re.compile(rx.strip())))
        except (re.error, ValueError) as e:
            raise QuirkError(f"{path}:{n}: {e}") from None
        quirks.append(q)
    return quirks


def applies(q, facts):
    return all(rx.search(facts.get(name, "")) for name, rx in q["conds"])


def read(path, tail=None):
    try:
        text = ANSI.sub("", Path(path).read_text(errors="replace"))
    except OSError:
        return ""
    if tail:
        text = "\n".join(text.splitlines()[-tail:])
    return text


def parse_facts(path):
    facts = {}
    for line in read(path).splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            facts.setdefault(k, v)
    return facts


def parse_summary(path, key):
    """summary.txt of run.sh -> [(scenario, status, rest)] of the row key
    (a default run of run.sh has two rows in one folder)."""
    out = []
    for line in read(path).splitlines():
        p = line.split(None, 3)
        if len(p) >= 3 and p[0] == key and p[2] in ("PASS", "FAIL", "INFRA"):
            # A line without a scenario ("-") is about the whole row: the VM
            # did not boot or was busy.
            out.append((p[1], "INFRA" if p[1] == "-" else p[2], p[3] if len(p) > 3 else ""))
    return out


def parse_checks(path, key):
    """run.log of run.sh -> {scenario: [(ok, text)]} of the row key."""
    checks, cur = {}, None
    for line in read(path).splitlines():
        m = re.match(r"== (\S+) (\S+)", line)
        if m:
            cur = m.group(2) if m.group(1) == key else None
            if cur is not None:
                checks.setdefault(cur, [])
            continue
        m = re.match(r"\s+(ok|FAIL)\s+(.*)$", line)
        if m and cur is not None:
            checks[cur].append((m.group(1) == "ok", m.group(2).strip()))
    return checks


def setup_text(logdir):
    """What the setup phase left: its output, the emulator's import and
    create logs, and the end of the guest's serial console."""
    parts = [read(logdir / "setup.log", TAIL_LINES)]
    setup = logdir / "setup"
    if setup.is_dir():
        for f in sorted(setup.iterdir()):
            if f.suffix in (".log", ".out", ".txt") and f.is_file():
                parts.append(read(f, TAIL_LINES))
            if f.name.startswith("serial-") and f.is_file():
                # A guest that starts its kernel again and again never gets
                # to SSH: say how often, for the quirk "boot-loop".
                boots = read(f).count("Starting kernel ...")
                parts.append(f"serial console: {boots} kernel starts in the first boot")
    return "\n".join(parts)


def run_dir_of(logdir):
    """The run folder with the last word: the retry if there is one."""
    for name in ("run-retry", "run"):
        if (logdir / name / "summary.txt").exists():
            return logdir / name
    if (logdir / "summary.txt").exists():
        return logdir
    return None


def classify(logdir, key, repo="", quirks=None):
    logdir = Path(logdir)
    quirks = load_quirks() if quirks is None else quirks
    res = {"key": key, "class": "", "reason": "", "quirks": [], "failed": [], "fixed": [], "evidence": []}
    run = run_dir_of(logdir)
    facts = parse_facts(run / key / "facts.txt") if run else {}
    facts.update(row=key, repo=repo)

    def first(where, text):
        for q in quirks:
            if q["where"] == where and applies(q, facts) and q["re"].search(text):
                return q
        return None

    summary = parse_summary(run / "summary.txt", key) if run else []
    if not summary:
        text = setup_text(logdir)
        q = first("setup", text)
        if q:
            m = q["re"].search(text)
            line = next((ln for ln in text.splitlines() if m.group(0) in ln), m.group(0))
            res.update({"class": q["class"] if q["class"] != "EMULATOR" else "UNSUPPORTED",
                        "reason": f"{q['id']}: {q['note']}", "quirks": [q["id"]], "evidence": [line.strip()[:300]]})
        else:
            last = [ln for ln in read(logdir / "setup.log").splitlines() if ln.strip()][-3:]
            res.update({"class": "INFRA", "reason": "setup failed with no known signature", "evidence": last})
        return res

    infra = [f"{s} {rest}".strip() for s, st, rest in summary if st == "INFRA"]
    if infra:
        q = first("infra", "\n".join(infra))
        res.update({"class": "INFRA", "reason": (f"{q['id']}: {q['note']}" if q else "the VM was lost"),
                    "quirks": [q["id"]] if q else [], "evidence": infra[:5]})
        return res

    if facts.get("jailbreak", "").startswith("incomplete"):
        res.update({"class": "UNSUPPORTED", "reason": "no working jailbreak in the emulator (" + facts["jailbreak"] + ")",
                    "evidence": [f"{s}:{st}" for s, st, _ in summary]})
        return res

    checks = parse_checks(run / "run.log", key)
    if any(text == "VM not running" for cs in checks.values() for ok, text in cs if not ok):
        res.update({"class": "INFRA", "reason": "the VM was lost", "evidence": ["a scenario found the VM not running"]})
        return res
    unknown = 0
    for scen, status, _rest in summary:
        scen_checks = checks.get(scen, [])
        for ok, text in scen_checks:
            q = next((q for q in quirks if q["where"] not in ("setup", "infra") and fnmatch.fnmatchcase(scen, q["where"])
                      and applies(q, facts) and q["re"].search(text)), None)
            if ok:
                # A listed failure that passes where its line applies: the
                # line is stale. (UNSUPPORTED lines describe the guest, not
                # a failure that can be fixed here.)
                if q and q["class"] in ("EMULATOR", "FIRMWARE", "PACKAGE-KNOWN"):
                    res["fixed"].append({"scenario": scen, "check": text, "quirk": q["id"]})
                continue
            entry = {"scenario": scen, "check": text, "quirk": q["id"] if q else "", "class": q["class"] if q else "PACKAGE"}
            if q:
                res["quirks"].append(q["id"])
            else:
                unknown += 1
                entry["log"] = read(run / key / f"{scen}.log", 25).splitlines()
            res["failed"].append(entry)
        if status == "FAIL" and not any(not ok for ok, _ in scen_checks):
            # A failed scenario without a failed check line: never hide it.
            unknown += 1
            res["failed"].append({"scenario": scen, "check": "(scenario failed without a FAIL line)", "quirk": "", "class": "PACKAGE"})
    res["quirks"] = sorted(set(res["quirks"]))
    unsupported = [f for f in res["failed"] if f["class"] == "UNSUPPORTED"]
    if unsupported:
        res.update({"class": "UNSUPPORTED", "reason": unsupported[0]["quirk"] + ": " + unsupported[0]["check"]})
    elif not res["failed"]:
        res.update({"class": "PASS", "reason": "all checks passed"})
    elif unknown:
        res.update({"class": "PACKAGE", "reason": f"{unknown} failed check(s) not in known-quirks.tsv"})
    else:
        res.update({"class": "KNOWN", "reason": "only known failures: " + ", ".join(res["quirks"])})
    return res


def main(argv):
    if argv[1:] == ["--check"]:
        try:
            print(f"{len(load_quirks())} quirks, syntax ok")
        except QuirkError as e:
            print(e, file=sys.stderr)
            return 1
        return 0
    repo = ""
    args = argv[1:]
    if "--repo" in args:
        i = args.index("--repo")
        repo = args[i + 1]
        del args[i:i + 2]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    json.dump(classify(args[0], args[1], repo), sys.stdout, indent=1)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
