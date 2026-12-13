#!/usr/bin/env python3
"""selftest.py - tests of classify.py and of the parts of matrix.py that
decide without a VM (python3 -I tests/emulator/selftest.py).

The same file is in kindle-tailscale and kindle-devkit; change both.
No network, no emulator: every log is written by the test itself.
"""

import hashlib
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
TMP = tempfile.TemporaryDirectory()
os.environ["KINDLE_EMU_CACHE"] = TMP.name  # matrix.py must not touch a real cache
os.environ.pop("FIRMWARE_AUTO", None)
import classify  # noqa: E402
import fwfacts  # noqa: E402
import matrix  # noqa: E402

KEY = "pw4-5.18.1"

# Two package bugs as known-quirks.tsv listed them while they were open. Both
# are fixed (tools/build.sh packs without "./", msg of the app kit 2.1), so
# the repository file no longer has them; the classification tests use them
# as examples, added to the lines of the repository file.
EXAMPLE_QUIRKS = (
    "kpm022-dot-slash\tPACKAGE-KNOWN\tkpkg\tkpm~^0\\.2\\.2$\t^kpkg from tools/build\\.sh installs with KPM\t"
    "example: KPM 0.2.2 cannot read archive members named ./manifest.json\n"
    "msg-param-busybox-128\tPACKAGE-KNOWN\tts_oldkernel\tbusybox~v1\\.28\\.\t^the message names the kernel \\(no \\{1\\} left\\)\t"
    "example: msg does not replace {1} with busybox 1.28\n")


def load_example_quirks():
    path = Path(TMP.name) / "quirks.tsv"
    path.write_text(classify.QUIRKS_TSV.read_text().rstrip("\n") + "\n" + EXAMPLE_QUIRKS)
    return classify.load_quirks(path)


QUIRKS = load_example_quirks()


def make_row(base, summary=None, checks=None, facts="kpm=0.2.2\nbusybox=BusyBox v1.34.1 (2023) multi-call binary.\n",
             setup_log="setup: done\n", setup_files=None, run="run", scen_logs=None):
    """A row folder as matrix.py leaves it. checks: {scenario: [(ok, text)]}."""
    d = Path(tempfile.mkdtemp(dir=base))
    (d / "setup").mkdir()
    (d / "setup.log").write_text(setup_log)
    for name, text in (setup_files or {}).items():
        (d / "setup" / name).write_text(text)
    if summary is not None:
        r = d / run
        (r / KEY).mkdir(parents=True)
        (r / "summary.txt").write_text("".join(line + "\n" for line in summary))
        log = []
        for scen, cs in (checks or {}).items():
            log.append(f"== {KEY} {scen}")
            log += [f"    {'ok  ' if ok else 'FAIL'}  {text}" for ok, text in cs]
        (r / "run.log").write_text("\n".join(log) + "\n")
        (r / KEY / "facts.txt").write_text(facts)
        for scen, text in (scen_logs or {}).items():
            (r / KEY / f"{scen}.log").write_text(text)
    return d


class Quirks(unittest.TestCase):
    def test_repository_file_is_valid(self):
        quirks = classify.load_quirks()
        self.assertGreater(len(quirks), 10)

    def bad(self, line):
        with tempfile.NamedTemporaryFile("w", suffix=".tsv", dir=TMP.name, delete=False) as f:
            f.write(line + "\n")
        with self.assertRaises(classify.QuirkError):
            classify.load_quirks(f.name)

    def test_rejects_wrong_field_count(self):
        self.bad("a\tINFRA\tsetup\t-\tx")

    def test_rejects_bad_regex(self):
        self.bad("a\tINFRA\tsetup\t-\t(\tnote")

    def test_rejects_bad_condition(self):
        self.bad("a\tEMULATOR\tenv\tkpm\tx\tnote")

    def test_rejects_class_for_place(self):
        self.bad("a\tPACKAGE-KNOWN\tsetup\t-\tx\tnote")
        self.bad("a\tSOURCE\tenv\t-\tx\tnote")

    def test_rejects_duplicate_id(self):
        self.bad("a\tINFRA\tsetup\t-\tx\tnote\na\tINFRA\tsetup\t-\ty\tnote")


class Classify(unittest.TestCase):
    def c(self, d, repo="kindle-tailscale"):
        return classify.classify(d, KEY, repo, quirks=QUIRKS)

    def test_pass(self):
        d = make_row(TMP.name, [f"{KEY} env PASS 7s"], {"env": [(True, "KPM present (jailbreak)")]})
        self.assertEqual(self.c(d)["class"], "PASS")

    def test_known_failure_on_kpm_022(self):
        d = make_row(TMP.name, [f"{KEY} kpkg FAIL 56s (1 failed checks)", f"{KEY} env PASS 7s"],
                     {"kpkg": [(False, "kpkg from tools/build.sh installs with KPM 0.2.2")], "env": [(True, "x")]})
        v = self.c(d)
        self.assertEqual((v["class"], v["quirks"]), ("KNOWN", ["kpm022-dot-slash"]))

    def test_same_failure_on_kpm_024_is_a_regression(self):
        d = make_row(TMP.name, [f"{KEY} kpkg FAIL 56s (1 failed checks)"],
                     {"kpkg": [(False, "kpkg from tools/build.sh installs with KPM 0.2.4")]}, facts="kpm=0.2.4\n")
        self.assertEqual(self.c(d)["class"], "PACKAGE")

    def test_unknown_failed_check_is_package_with_log(self):
        d = make_row(TMP.name, [f"{KEY} ts_install FAIL 9s (1 failed checks)"],
                     {"ts_install": [(True, "package unpacked by KPM"), (False, "settings.txt written")]},
                     scen_logs={"ts_install": "line one\nline two\n"})
        v = self.c(d)
        self.assertEqual(v["class"], "PACKAGE")
        self.assertEqual(v["failed"][0]["log"], ["line one", "line two"])

    def test_one_unknown_among_known_is_package(self):
        d = make_row(TMP.name, [f"{KEY} kpkg FAIL 5s (1 failed checks)", f"{KEY} ts_app FAIL 5s (1 failed checks)"],
                     {"kpkg": [(False, "kpkg from tools/build.sh installs with KPM 0.2.2")],
                      "ts_app": [(False, "wrong token: 403")]})
        v = self.c(d)
        self.assertEqual(v["class"], "PACKAGE")
        self.assertEqual([f["quirk"] for f in v["failed"]], ["kpm022-dot-slash", ""])

    def test_failed_scenario_without_fail_line_is_not_hidden(self):
        d = make_row(TMP.name, [f"{KEY} ts_tun FAIL 5s (1 failed checks)"], {"ts_tun": [(True, "x")]})
        self.assertEqual(self.c(d)["class"], "PACKAGE")

    def test_condition_on_busybox(self):
        check = {"ts_oldkernel": [(False, "the message names the kernel (no {1} left)")]}
        summary = [f"{KEY} ts_oldkernel FAIL 65s (1 failed checks)"]
        old = make_row(TMP.name, summary, check, facts="busybox=BusyBox v1.28.3 (2021-10-29) multi-call binary.\n")
        new = make_row(TMP.name, summary, check)
        self.assertEqual(self.c(old)["class"], "KNOWN")
        self.assertEqual(self.c(new)["class"], "PACKAGE")

    def test_root_rw_after_boot_is_firmware(self):
        # PW5 5.14.1.1: mntroot greps "ro" in "rw,...,errors=remount-ro",
        # takes / for read-only and "mntroot ro" does nothing.
        summary = [f"{KEY} ts_install FAIL 9s (1 failed checks)", f"{KEY} ts_uninstall PASS 9s"]
        checks = {"ts_install": [(False, "root file system still read-only")],
                  "ts_uninstall": [(True, "root file system read-only")]}
        pw5 = "root_boot=rw\nroot_opts=rw,noatime,nodiratime,errors=remount-ro,data=ordered\nmntroot_test=grep-ro\n"
        v = self.c(make_row(TMP.name, summary, checks, facts=pw5))
        self.assertEqual((v["class"], v["quirks"]), ("KNOWN", ["mntroot-grep-ro"]))
        # ts_uninstall runs after ts_rootfs, which left / read-only: its
        # passing check does not make the quirk stale.
        self.assertEqual(v["fixed"], [])
        # KT2 5.12.2.2: / is rw after boot too, but no "ro" in the options:
        # mntroot ro works there, so the same failure is the package's.
        kt2 = "root_boot=rw\nroot_opts=rw,noatime,nodiratime,barrier=0,data=writeback\nmntroot_test=grep-ro\n"
        self.assertEqual(self.c(make_row(TMP.name, summary, checks, facts=kt2))["class"], "PACKAGE")
        # A firmware whose mntroot reads only the first option.
        fixed = pw5.replace("grep-ro", "first-field")
        self.assertEqual(self.c(make_row(TMP.name, summary, checks, facts=fixed))["class"], "PACKAGE")
        # A result from before the fact existed stays PACKAGE.
        self.assertEqual(self.c(make_row(TMP.name, summary, checks))["class"], "PACKAGE")
        # The app kit sets a read-only / back itself (scenarios *_rootfs):
        # there the quirk does not apply, a writable / is the package's.
        rootfs = {"ts_rootfs": [(False, "root file system read-only after the job was written")]}
        v = self.c(make_row(TMP.name, [f"{KEY} ts_rootfs FAIL 9s (1 failed checks)"], rootfs, facts=pw5))
        self.assertEqual(v["class"], "PACKAGE")

    def test_stale_quirk_is_reported(self):
        d = make_row(TMP.name, [f"{KEY} kpkg PASS 5s"], {"kpkg": [(True, "kpkg from tools/build.sh installs with KPM 0.2.2")]})
        v = self.c(d)
        self.assertEqual(v["class"], "PASS")
        self.assertEqual(v["fixed"][0]["quirk"], "kpm022-dot-slash")

    def test_passing_jailbreak_check_is_not_a_stale_quirk(self):
        d = make_row(TMP.name, [f"{KEY} env PASS 5s"], {"env": [(True, "KPM present (jailbreak)")]})
        self.assertEqual(self.c(d)["fixed"], [])

    def test_vm_killed_is_infra(self):
        d = make_row(TMP.name, [f"{KEY} env PASS 7s", f"{KEY} ts_app INFRA 4s (QEMU got SIGKILL (memory cap 1400M, or OOM))",
                                f"{KEY} ts_uninstall INFRA 0s (not run: VM is gone)"],
                     {"env": [(True, "x")], "ts_app": [(False, "right token: 200")]})
        v = self.c(d)
        self.assertEqual((v["class"], v["quirks"]), ("INFRA", ["qemu-killed"]))

    def test_no_boot_is_infra(self):
        d = make_row(TMP.name, [f"{KEY} - INFRA (boot did not reach the framework)"])
        self.assertEqual(self.c(d)["quirks"], ["boot-timeout"])

    def test_old_summary_line_without_scenario_is_infra(self):
        d = make_row(TMP.name, [f"{KEY} - FAIL (boot or busy)"])
        self.assertEqual(self.c(d)["class"], "INFRA")

    def test_vm_not_running_check_is_infra(self):
        d = make_row(TMP.name, [f"{KEY} ts_app FAIL 0s (1 failed checks)"], {"ts_app": [(False, "VM not running")]})
        self.assertEqual(self.c(d)["class"], "INFRA")

    def test_retry_has_the_last_word(self):
        d = make_row(TMP.name, [f"{KEY} - INFRA (boot did not reach the framework)"])
        r = d / "run-retry"
        (r / KEY).mkdir(parents=True)
        (r / "summary.txt").write_text(f"{KEY} env PASS 7s\n")
        (r / "run.log").write_text(f"== {KEY} env\n    ok    x\n")
        self.assertEqual(self.c(d)["class"], "PASS")

    def test_jailbreak_incomplete_is_unsupported(self):
        d = make_row(TMP.name, [f"{KEY} env FAIL 7s (1 failed checks)", f"{KEY} ts_install FAIL 7s (3 failed checks)"],
                     {"env": [(False, "/mnt/us executable (jailbreak)")], "ts_install": [(False, "tailscaled present")]},
                     facts="kpm=0.2.2\njailbreak=incomplete: /mnt/us is noexec\n")
        self.assertEqual(self.c(d)["class"], "UNSUPPORTED")

    def test_jailbreak_check_without_fact_is_unsupported(self):
        d = make_row(TMP.name, [f"{KEY} env FAIL 7s (1 failed checks)"], {"env": [(False, "KPM present (jailbreak)")]})
        self.assertEqual(self.c(d)["class"], "UNSUPPORTED")

    def test_setup_signatures(self):
        cases = {
            "x update-payload.dat.sig\nrecovery package is missing bootloader: imx60_wario/u-boot.bin\n": ("UNSUPPORTED", "import-no-bootloader"),
            "stock userstore USB storage module setup was not found\n": ("UNSUPPORTED", "create-no-usb-storage"),
            "--jbsh supports Kindle Paperwhite 2 and later; see docs/kindle-addons.md\n": ("UNSUPPORTED", "jbsh-refuses-model"),
        }
        for text, (cls, quirk) in cases.items():
            d = make_row(TMP.name, setup_log="setup: error: import failed, see /somewhere/import.log\n",
                         setup_files={"import-model-1.0.log": text})
            v = self.c(d)
            self.assertEqual((v["class"], v["quirks"]), (cls, [quirk]))

    def test_setup_sha_mismatch_is_source(self):
        d = make_row(TMP.name, setup_log="setup: download https://example.invalid/x.bin\nsetup: error: SHA-256 mismatch: https://example.invalid/x.bin\n")
        self.assertEqual(self.c(d)["class"], "SOURCE")

    def test_setup_boot_failure_is_infra(self):
        d = make_row(TMP.name, setup_log=f"setup: first boot of {KEY}\nsetup: error: boot of {KEY} failed (no SSH or no framework in time), see /x\n")
        self.assertEqual(self.c(d)["quirks"], ["first-boot-timeout"])

    def test_setup_boot_loop_is_unsupported(self):
        log = f"setup: first boot of {KEY}\nsetup: error: boot of {KEY} failed (no SSH or no framework in time), see /x\n"
        loop = make_row(TMP.name, setup_log=log, setup_files={"serial-x.log": "U-Boot\nStarting kernel ...\n" * 9})
        once = make_row(TMP.name, setup_log=log, setup_files={"serial-x.log": "U-Boot\nStarting kernel ...\n" * 2})
        self.assertEqual(self.c(loop)["quirks"], ["boot-loop"])
        self.assertEqual(self.c(loop)["class"], "UNSUPPORTED")
        self.assertEqual(self.c(once)["quirks"], ["first-boot-timeout"])

    def test_setup_unknown_is_infra_with_evidence(self):
        d = make_row(TMP.name, setup_log="setup: something new went wrong\n")
        v = self.c(d)
        self.assertEqual((v["class"], v["quirks"]), ("INFRA", []))
        self.assertIn("something new", v["evidence"][-1])

    def test_two_rows_in_one_folder_are_kept_apart(self):
        d = make_row(TMP.name, [f"{KEY} kpkg FAIL 5s (1 failed checks)", "other-1.0 kpkg PASS 5s"],
                     {"kpkg": [(False, "kpkg from tools/build.sh installs with KPM 0.2.2")]})
        with (d / "run" / "run.log").open("a") as f:
            f.write("== boot other-1.0 (port 4200)\n== other-1.0 kpkg\n    ok    kpkg from tools/build.sh installs with KPM 0.2.4\n")
        (d / "run" / "other-1.0").mkdir()
        (d / "run" / "other-1.0" / "facts.txt").write_text("kpm=0.2.4\n")
        self.assertEqual(self.c(d)["class"], "KNOWN")
        other = classify.classify(d, "other-1.0", "kindle-tailscale", quirks=QUIRKS)
        self.assertEqual((other["class"], other["failed"], other["fixed"]), ("PASS", [], []))

    def test_colour_codes_are_ignored(self):
        d = make_row(TMP.name, [f"{KEY} env PASS 7s"])
        (d / "run" / "run.log").write_text(f"== {KEY} env\n\x1b[0m    FAIL  some check\n")
        (d / "run" / "summary.txt").write_text(f"{KEY} env FAIL 7s (1 failed checks)\n")
        self.assertEqual(self.c(d)["failed"][0]["check"], "some check")


class Pin(unittest.TestCase):
    def test_urls(self):
        ok = ["https://s3.amazonaws.com/firmwaredownloads/update_kindle_5.12.2.2.bin",
              "https://s3.amazonaws.com/G7G_FirmwareUpdates_WebDownloads/update_kindle_5.4.2.bin",
              "https://d1s31zyz7dcc2d.cloudfront.net/2026/10/27/0000aaaa-1111/update-J2002-x_y-048-fwo_1.bin"]
        bad = ["http://s3.amazonaws.com/firmwaredownloads/a.bin",
               "https://s3.amazonaws.com/otherbucket/a.bin",
               "https://s3.amazonaws.com.example.org/firmwaredownloads/a.bin",
               "https://s3.amazonaws.com/firmwaredownloads/../otherbucket/a.bin",
               "https://s3.amazonaws.com/firmwaredownloads/a.bin?x=1",
               "https://s3.amazonaws.com/firmwaredownloads/a.sh",
               "https://s3.amazonaws.com/firmwaredownloads/a b.bin",
               "file:///etc/passwd", ""]
        for u in ok:
            self.assertTrue(matrix.url_allowed(u), u)
        for u in bad:
            self.assertFalse(matrix.url_allowed(u), u)

    def test_etag(self):
        p = Path(TMP.name) / "blob.bin"
        data = os.urandom((8 << 20) * 2 + 12345)
        p.write_bytes(data)
        md5 = hashlib.md5(data).hexdigest()
        self.assertEqual(matrix.etag_check(p, md5, md5), "md5")
        with self.assertRaises(RuntimeError):
            matrix.etag_check(p, "0" * 32, md5)
        parts = [data[i:i + (8 << 20)] for i in range(0, len(data), 8 << 20)]
        multi = hashlib.md5(b"".join(hashlib.md5(x).digest() for x in parts)).hexdigest() + "-3"
        self.assertEqual(matrix.etag_check(p, multi, md5), "multipart")
        self.assertEqual(matrix.etag_check(p, "0" * 32 + "-3", md5), "")
        self.assertEqual(matrix.etag_check(p, "", md5), "")

    def test_newer_candidates(self):
        rows = [{"model": "m1", "version": "5.18.1"}, {"model": "m1", "version": "5.16.3"}, {"model": "m2", "version": "5.20.3"}]
        cands = [{"key": "a", "model": "m1", "version": "5.18.2"}, {"key": "b", "model": "m1", "version": "5.17.1"},
                 {"key": "c", "model": "m1", "version": "5.18.10"}, {"key": "d", "model": "m2", "version": "5.20.3"},
                 {"key": "e", "model": "m3", "version": "9.9"}]
        self.assertEqual([c["key"] for c in matrix.newer_candidates(rows, cands)], ["c", "a"])


class Results(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(dir=TMP.name)
        self.old = (matrix.STATE, matrix.RESULTS)
        matrix.STATE = Path(self.dir.name)
        matrix.RESULTS = matrix.STATE / "results.tsv"

    def tearDown(self):
        matrix.STATE, matrix.RESULTS = self.old
        self.dir.cleanup()

    def rec(self, key, status, state="s1"):
        matrix.record({"key": key, "package": state, "status": status})

    def test_last_result_decides(self):
        for key, status in (("a", "PASS"), ("b", "FAIL"), ("c", "SKIP"), ("d", "ERROR"), ("e", "PASS"), ("e", "RETEST"),
                            ("f", "ERROR"), ("f", "PASS"), ("g", "PASS")):
            self.rec(key, status, "s2" if key == "g" else "s1")
        self.assertEqual(matrix.done_keys("s1"), {"a", "b", "c", "f"})
        self.assertEqual(matrix.stuck_keys("s1"), set())

    def test_three_errors_in_a_row_are_stuck_until_retest(self):
        for _ in range(matrix.MAX_ERRORS - 1):
            self.rec("a", "ERROR")
        self.assertNotIn("a", matrix.done_keys("s1"))
        self.rec("a", "ERROR")
        self.assertEqual(matrix.stuck_keys("s1"), {"a"})
        self.assertIn("a", matrix.done_keys("s1"))
        self.rec("a", "RETEST")
        self.assertEqual(matrix.stuck_keys("s1"), set())
        self.assertNotIn("a", matrix.done_keys("s1"))

    def test_old_results_without_class_are_read(self):
        matrix.RESULTS.write_text("# old\nk\ts1\tPASS\tenv:PASS\tLinux\t\t0.2.2\t10\t/nowhere/run\t2026-01-01 00:00\n")
        r = matrix.last_results("s1")["k"]
        self.assertEqual((r["class"], r["status"]), ("PASS", "PASS"))


def fake_ko(magic, crcs):
    """A minimal ELF32 relocatable file with .modinfo and __versions."""
    modinfo = f"license=GPL\0vermagic={magic}\0".encode()
    vers = b"".join(struct.pack("<I", c) + n.encode().ljust(60, b"\0") for n, c in crcs.items())
    names = b"\0.modinfo\0__versions\0.shstrtab\0"
    body = modinfo + vers + names
    shoff = 52 + len(body)
    sh = [bytes(40)]
    off = 52
    for name_off, data in ((1, modinfo), (10, vers), (21, names)):
        sh.append(struct.pack("<10I", name_off, 1, 0, 0, off, len(data), 0, 0, 1, 0))
        off += len(data)
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    header = ident + struct.pack("<HHIIIIIHHHHHH", 1, 40, 1, 0, 0, shoff, 0, 52, 0, 0, 40, 4, 3)
    return header + body + b"".join(sh)


class FirmwareFacts(unittest.TestCase):
    def test_kernel_level(self):
        self.assertEqual([fwfacts.kernel_level(r) for r in ("3.0.35-lab126", "3.1.0", "3.2.0", "4.9.77-lab126", "x")],
                         ["old", "old", "ok", "ok", ""])

    def test_module_matching_follows_lib_sh(self):
        magic = "4.1.15-lab126 SMP preempt mod_unload modversions ARMv7 p2v8"
        ko = fake_ko(magic, {"module_layout": 0x1234, "printk": 0x55})
        self.assertEqual(fwfacts.vermagic(ko), magic)
        self.assertEqual(fwfacts.versions(ko), {"module_layout": 0x1234, "printk": 0x55})
        rel = "4.1.15-lab126"
        self.assertEqual(fwfacts.ko_fits(ko, magic, {"module_layout": 0x1234, "printk": 0x55, "other": 1}, rel), "ok")
        self.assertEqual(fwfacts.ko_fits(ko, magic, {"module_layout": 0x1234, "printk": 0x56}, rel), "crc")
        self.assertEqual(fwfacts.ko_fits(ko, magic, {"printk": 0x55}, rel), "crc")  # module_layout must be common
        self.assertEqual(fwfacts.ko_fits(ko, magic + " x", {}, rel), "vermagic")
        self.assertEqual(fwfacts.ko_fits(ko, "", {}, rel), "ok")  # no system modules: the release decides
        self.assertEqual(fwfacts.ko_fits(b"not an elf", magic, {}, rel), "vermagic")

    def test_difference_is_reported(self):
        row = {"key": "x-1", "tun": "no_match", "kernel": "ok"}
        same = {"tun": "no_match", "kernel": "ok", "release": "4.1.15-lab126", "how": "-"}
        self.assertEqual(matrix.derived_differs(row, same), "")
        # builtin and the kernel level are known in both repositories;
        # bundled/compatible/no_match only where package/kmod exists.
        self.assertIn("tun builtin", matrix.derived_differs(row, dict(same, tun="builtin")))
        self.assertIn("kernel old", matrix.derived_differs(row, dict(same, tun="-", kernel="old")))
        self.assertEqual(matrix.derived_differs(row, {"error": "not imported"}), "")


class Claim(unittest.TestCase):
    def test_claim_does_not_create_the_instance_folder(self):
        # eink create refuses an instance folder that exists already.
        old = (matrix.EINK, os.environ.get("EMU_INSTANCE_WAIT"))
        matrix.EINK = Path(tempfile.mkdtemp(dir=TMP.name))
        os.environ["EMU_INSTANCE_WAIT"] = "0"
        try:
            first = matrix.claim_instance("x-1.2")
            self.assertIsNotNone(first)
            self.assertFalse((matrix.EINK / "machines" / "x-1_2").exists())
            self.assertIsNone(matrix.claim_instance("x-1.2"))  # held by the first
            first.close()
            self.assertIsNotNone(matrix.claim_instance("x-1.2"))
        finally:
            matrix.EINK = old[0]
            os.environ.pop("EMU_INSTANCE_WAIT") if old[1] is None else os.environ.update(EMU_INSTANCE_WAIT=old[1])


class Report(unittest.TestCase):
    def test_verified_section_is_replaced_between_markers(self):
        p = Path(TMP.name) / "verified.md"
        b, e = f"<!-- matrix.py report {matrix.REPO_NAME}: begin -->", f"<!-- matrix.py report {matrix.REPO_NAME}: end -->"
        p.write_text(f"# Hand\n\nintro\n\n{b}\nold table\n{e}\n\n## Findings\nkept\n")
        matrix.update_verified(p, "new table\n")
        self.assertEqual(p.read_text(), f"# Hand\n\nintro\n\n{b}\nnew table\n{e}\n\n## Findings\nkept\n")
        p.write_text("no markers\n")
        with self.assertRaises(ValueError):
            matrix.update_verified(p, "x\n")
        self.assertEqual(p.read_text(), "no markers\n")


class Shared(unittest.TestCase):
    def test_shared_files_match_shared_sha256(self):
        # The same files are in kindle-tailscale and kindle-devkit: a change
        # in one repository only fails here (sync-shared.sh --stamp / --from).
        import subprocess
        p = subprocess.run(["sh", str(HERE / "sync-shared.sh"), "--check"], capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stderr)


if __name__ == "__main__":
    unittest.main()
