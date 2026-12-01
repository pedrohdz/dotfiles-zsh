"""Tests for home/.local/bin/tm-exclusions.

Run from the repo root:
    python3 -m unittest discover -s tests/python -v

Needs PyYAML.  Every test works in a temp directory; tmutil, the user database
and the platform are faked, so this runs on Linux and never touches Time
Machine.
"""

import importlib.machinery
import importlib.util
import io
import os
import plistlib
import sys
import tempfile
import unittest
from types import SimpleNamespace

SCRIPT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)),
    "..", "..", "home", ".local", "bin", "tm-exclusions")


def load_script():
    # Don't leave a __pycache__ next to the script in home/.local/bin.
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("tm_exclusions", SCRIPT)
    spec = importlib.util.spec_from_loader("tm_exclusions", loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


tme = load_script()


class FakeTmutil:
    def __init__(self, excluded=(), fail=(),
                 fail_message="Error (100002): permission denied"):
        self.excluded = set(excluded)
        self.fail = set(fail)
        self.fail_message = fail_message
        self.added = []

    def is_excluded(self, path):
        return "excluded" if path in self.excluded else "included"

    def add_exclusion(self, path):
        if path in self.fail:
            return self.fail_message
        self.added.append(path)
        self.excluded.add(path)
        return None


class TempCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        # realpath: macOS temp dirs live behind a /var -> /private/var link.
        self.root = os.path.realpath(self._tmp.name)

    def path(self, *parts):
        return os.path.join(self.root, *parts)

    def mkdir(self, *parts):
        target = self.path(*parts)
        os.makedirs(target, exist_ok=True)
        return target

    def write(self, *parts, content=""):
        target = self.path(*parts)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8") as handle:
            handle.write(content)
        return target


# ---------------------------------------------------------------------------
# Identity
# ---------------------------------------------------------------------------

def fake_getpwuid(uid):
    users = {501: SimpleNamespace(pw_name="alice", pw_dir="/Users/alice")}
    return users[uid]


class FindInvokerTests(unittest.TestCase):
    def refused(self, euid, environ):
        with self.assertRaises(tme.Refused) as ctx:
            tme.find_invoker(euid, environ, fake_getpwuid)
        return str(ctx.exception)

    def test_ok(self):
        invoker = tme.find_invoker(0, {"SUDO_UID": "501",
                                       "SUDO_USER": "alice"}, fake_getpwuid)
        self.assertEqual(invoker, tme.Invoker("alice", 501, "/Users/alice"))

    def test_sudo_user_optional(self):
        invoker = tme.find_invoker(0, {"SUDO_UID": "501"}, fake_getpwuid)
        self.assertEqual(invoker.name, "alice")

    def test_not_root(self):
        self.assertIn("must run as root",
                      self.refused(501, {"SUDO_UID": "501"}))

    def test_no_sudo_uid(self):
        self.assertIn("SUDO_UID is not set", self.refused(0, {}))

    def test_sudo_uid_not_number(self):
        self.assertIn("not a number", self.refused(0, {"SUDO_UID": "x"}))

    def test_sudo_uid_root(self):
        self.assertIn("is root", self.refused(0, {"SUDO_UID": "0"}))

    def test_unknown_uid(self):
        self.assertIn("no account", self.refused(0, {"SUDO_UID": "777"}))

    def test_sudo_user_mismatch(self):
        self.assertIn("does not match",
                      self.refused(0, {"SUDO_UID": "501",
                                       "SUDO_USER": "bob"}))


class CheckHomeTests(TempCase):
    def test_ok(self):
        tme.check_home(tme.Invoker("me", os.getuid(), self.root))

    def test_missing(self):
        with self.assertRaisesRegex(tme.Refused, "cannot read home"):
            tme.check_home(tme.Invoker("me", os.getuid(), self.path("no")))

    def test_not_a_directory(self):
        home = self.write("file")
        with self.assertRaisesRegex(tme.Refused, "not a directory"):
            tme.check_home(tme.Invoker("me", os.getuid(), home))

    def test_wrong_owner(self):
        with self.assertRaisesRegex(tme.Refused, "not owned by"):
            tme.check_home(tme.Invoker("me", os.getuid() + 1, self.root))

    def test_relative(self):
        with self.assertRaisesRegex(tme.Refused, "not an absolute path"):
            tme.check_home(tme.Invoker("me", os.getuid(), "home"))


# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

class PathTests(unittest.TestCase):
    def test_normalise(self):
        self.assertEqual(tme.normalise("/a/b/"), "/a/b")
        self.assertEqual(tme.normalise("//a//./b"), "/a/b")
        self.assertEqual(tme.normalise("/"), "/")

    def test_is_under_uses_components(self):
        self.assertTrue(tme.is_under("/a/b/c", "/a/b"))
        self.assertFalse(tme.is_under("/a/b", "/a/b"))
        self.assertFalse(tme.is_under("/a/b.json", "/a/b"))
        self.assertFalse(tme.is_under("/a/bc", "/a/b"))
        self.assertTrue(tme.is_under("/a", "/"))

    def test_forbidden(self):
        for path in ("/", "/Users", "/Users/alice", "/users/alice",
                     "/USERS", "/Users/Shared"):
            self.assertIsNotNone(tme.forbidden_reason(path), path)

    def test_allowed(self):
        for path in ("/Users/alice/.cache", "/private/tmp", "/nix",
                     "/opt/homebrew", "/Usersx", "/data/Users/alice"):
            self.assertIsNone(tme.forbidden_reason(path), path)


# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

class ParseConfigFileTests(unittest.TestCase):
    def parse(self, text):
        return tme.parse_config_file("00-test.yaml", text).exclude

    def refused(self, text):
        with self.assertRaises(tme.Refused) as ctx:
            self.parse(text)
        return str(ctx.exception)

    def test_paths_are_normalised(self):
        self.assertEqual(self.parse("exclude:\n  - /a/b/\n  - //c\n"),
                         ["/a/b", "/c"])

    def test_empty_file(self):
        self.assertEqual(self.parse(""), [])
        self.assertEqual(self.parse("# only a comment\n"), [])

    def test_empty_exclude(self):
        self.assertEqual(self.parse("exclude:\n"), [])
        self.assertEqual(self.parse("exclude: []\n"), [])

    def test_unknown_key(self):
        message = self.refused("exclude: []\nexlcude: []\n")
        self.assertIn("00-test.yaml", message)
        self.assertIn("exlcude", message)

    def test_old_schema_keys_rejected(self):
        self.assertIn("unknown key", self.refused("home:\n  - .cache\n"))

    def test_top_level_not_mapping(self):
        self.assertIn("mapping", self.refused("- /a\n"))

    def test_exclude_not_list(self):
        self.assertIn("must be a list", self.refused("exclude: /a\n"))

    def test_non_strings_rejected(self):
        for value in ("~", "yes", "no", "on", "2024", "1.5"):
            message = self.refused("exclude:\n  - %s\n" % value)
            self.assertIn("exclude[0]: not a string", message, value)

    def test_quoted_value_is_a_string(self):
        message = self.refused("exclude:\n  - 'yes'\n")
        self.assertIn("not an absolute path", message)

    def test_relative(self):
        self.assertIn("not an absolute path",
                      self.refused("exclude:\n  - .cache\n"))

    def test_tilde(self):
        self.assertIn("not an absolute path",
                      self.refused("exclude:\n  - ~/.cache\n"))

    def test_dotdot(self):
        self.assertIn("'..'",
                      self.refused("exclude:\n  - /Users/a/x/../..\n"))

    def test_forbidden(self):
        for value in ("/", "/Users", "/Users/alice/", "/users/alice"):
            message = self.refused("exclude:\n  - %s\n" % value)
            self.assertIn("refusing", message, value)

    def test_error_names_index(self):
        message = self.refused("exclude:\n  - /ok\n  - rel\n")
        self.assertIn("exclude[1]", message)

    def test_invalid_yaml(self):
        self.assertIn("invalid YAML", self.refused("exclude: [\n"))

    def test_users_and_common(self):
        parsed = tme.parse_config_file(
            "f.yaml", "users: [alice, ' bob ']\n"
            "user_common_exclude: [.cache/, 'Library//Caches', ./dev]\n")
        self.assertEqual(parsed.users, ["alice", "bob"])
        self.assertEqual(parsed.user_common,
                         [".cache", "Library/Caches", "dev"])
        self.assertEqual(parsed.exclude, [])

    def test_users_must_be_names(self):
        for value in ("''", "a/b", "2024", "yes"):
            message = self.refused("users:\n  - %s\n" % value)
            self.assertIn("users[0]", message, value)

    def test_common_must_be_relative(self):
        for value in ("/abs", "~/x", "'~'", "a/../..", "'.'", "./", "''"):
            message = self.refused("user_common_exclude:\n  - %s\n" % value)
            self.assertIn("user_common_exclude[0]", message, value)

    def test_common_not_list(self):
        self.assertIn("user_common_exclude must be a list",
                      self.refused("user_common_exclude: .cache\n"))


class LoadConfigTests(TempCase):
    def setUp(self):
        super().setUp()
        self.dir = self.mkdir("config.d")

    def conf(self, name, content):
        return self.write("config.d", name, content=content)

    def test_missing_directory(self):
        with self.assertRaisesRegex(tme.Refused, "not found"):
            tme.load_config(self.path("nope"))

    def test_no_yaml_files(self):
        self.conf("README", "x")
        self.conf("10-a.yml", "exclude: [/a]\n")
        with self.assertRaisesRegex(tme.Refused, r"no \*\.yaml"):
            tme.load_config(self.dir)

    def test_merges_in_name_order_and_ignores_others(self):
        self.conf("20-b.yaml", "exclude: [/b]\n")
        self.conf("00-a.yaml", "exclude: [/a]\n")
        self.conf(".10-hidden.yaml", "exclude: [/hidden]\n")
        self.conf("15-x.yml", "exclude: [/yml]\n")
        self.conf("15-x.yaml.bak", "exclude: [/bak]\n")
        os.makedirs(self.path("config.d", "dir.yaml"))
        config = tme.load_config(self.dir)
        self.assertEqual(config.files, ["00-a.yaml", "20-b.yaml"])
        self.assertEqual(config.paths, ["/a", "/b"])
        self.assertEqual(config.warnings, [])

    def test_paths_and_warnings_sorted(self):
        self.conf("00-a.yaml", "exclude: [/z, /y, /m, /z]\n")
        self.conf("10-b.yaml", "exclude: [/b, /m]\n")
        config = tme.load_config(self.dir)
        self.assertEqual(config.paths, ["/b", "/m", "/y", "/z"])
        self.assertEqual([w.split()[0] for w in config.warnings],
                         ["/m", "/z"])

    def test_symlinked_file_is_read(self):
        target = self.write("elsewhere", "base.yaml",
                            content="exclude: [/s]\n")
        os.symlink(target, self.path("config.d", "00-base.yaml"))
        self.assertEqual(tme.load_config(self.dir).paths, ["/s"])

    def test_duplicates_dropped_with_warning(self):
        self.conf("00-a.yaml", "exclude: [/x, /y, /x/]\n")
        self.conf("10-b.yaml", "exclude: [/x]\n")
        config = tme.load_config(self.dir)
        self.assertEqual(config.paths, ["/x", "/y"])
        self.assertEqual(config.warnings,
                         ["/x is listed more than once: "
                          "00-a.yaml, 00-a.yaml, 10-b.yaml"])

    def test_error_in_any_file_stops(self):
        self.conf("00-a.yaml", "exclude: [/a]\n")
        self.conf("10-b.yaml", "exclude: [rel]\n")
        with self.assertRaisesRegex(tme.Refused, "10-b.yaml"):
            tme.load_config(self.dir)

    def test_user_common_expanded_per_user(self):
        homes = {"alice": "/Users/alice", "bob": "/home/bob"}

        def getpwnam(name):
            if name not in homes:
                raise KeyError(name)
            return SimpleNamespace(pw_dir=homes[name])

        self.conf("00-users.yaml", "users: [bob, alice, ghost]\n")
        self.conf("10-common.yaml",
                  "user_common_exclude: [.cache, Downloads]\n"
                  "exclude: [/Users/alice/.cache, /opt/x]\n")
        config = tme.load_config(self.dir, getpwnam)
        self.assertEqual(config.paths, [
            "/Users/alice/.cache", "/Users/alice/Downloads",
            "/home/bob/.cache", "/home/bob/Downloads", "/opt/x"])
        self.assertIn("user ghost (00-users.yaml) has no account on this "
                      "Mac; skipped", config.warnings)
        self.assertIn("/Users/alice/.cache is listed more than once: "
                      "10-common.yaml, 10-common.yaml (user_common_exclude)",
                      config.warnings)

    def test_repeated_users_and_common_warn(self):
        def getpwnam(_name):
            return SimpleNamespace(pw_dir="/Users/alice")

        self.conf("00-a.yaml", "users: [alice]\n"
                               "user_common_exclude: [.cache]\n")
        self.conf("10-b.yaml", "users: [alice]\n"
                               "user_common_exclude: [.cache]\n")
        config = tme.load_config(self.dir, getpwnam)
        self.assertEqual(config.paths, ["/Users/alice/.cache"])
        self.assertIn("user alice is listed more than once: "
                      "00-a.yaml, 10-b.yaml", config.warnings)
        self.assertIn("user_common_exclude entry .cache is listed more than "
                      "once: 00-a.yaml, 10-b.yaml", config.warnings)

    def test_common_without_users_is_error(self):
        self.conf("00-a.yaml", "user_common_exclude: [.cache]\n")
        with self.assertRaisesRegex(tme.Refused, "no file lists users"):
            tme.load_config(self.dir)

    def test_only_unknown_users_is_warning(self):
        def getpwnam(name):
            raise KeyError(name)

        self.conf("00-a.yaml", "users: [ghost]\n"
                               "user_common_exclude: [.cache]\n")
        config = tme.load_config(self.dir, getpwnam)
        self.assertEqual(config.paths, [])
        self.assertEqual(len(config.warnings), 1)

    def test_users_without_common(self):
        self.conf("00-a.yaml", "users: [alice]\nexclude: [/a]\n")
        config = tme.load_config(
            self.dir, lambda _n: SimpleNamespace(pw_dir="/Users/alice"))
        self.assertEqual(config.paths, ["/a"])

    def test_forbidden_after_expansion(self):
        # A home outside /Users that is itself forbidden, e.g. /Users.
        self.conf("00-a.yaml", "users: [odd]\n"
                               "user_common_exclude: [x]\n")
        config = tme.load_config(
            self.dir, lambda _n: SimpleNamespace(pw_dir="/"))
        self.assertEqual(config.paths, ["/x"])
        self.conf("00-a.yaml", "users: [odd]\n"
                               "user_common_exclude: [alice]\n")
        with self.assertRaisesRegex(tme.Refused, "refusing /Users/alice"):
            tme.load_config(
                self.dir, lambda _n: SimpleNamespace(pw_dir="/Users"))

    def test_repo_baseline_is_valid(self):
        base = os.path.join(os.path.dirname(SCRIPT), "..", "..", ".config",
                            "tm-exclusions", "config.d")
        config = tme.load_config(os.path.normpath(base))
        self.assertIn("/private/tmp", config.paths)


# ---------------------------------------------------------------------------
# Time Machine state
# ---------------------------------------------------------------------------

class ReadSkipPathsTests(TempCase):
    def plist(self, data):
        target = self.path("tm.plist")
        with open(target, "wb") as handle:
            plistlib.dump(data, handle)
        return target

    def test_missing_file(self):
        self.assertEqual(tme.read_skip_paths(self.path("nope"), "/h"), [])

    def test_missing_key(self):
        self.assertEqual(tme.read_skip_paths(self.plist({}), "/h"), [])

    def test_normalises(self):
        target = self.plist({"SkipPaths": [
            "~/Downloads", "/a/b/", "~", "/a/b", 42]})
        self.assertEqual(tme.read_skip_paths(target, "/h"),
                         ["/h/Downloads", "/a/b", "/h"])

    def test_binary_plist(self):
        target = self.path("tm.plist")
        with open(target, "wb") as handle:
            plistlib.dump({"SkipPaths": ["/x"]}, handle,
                          fmt=plistlib.FMT_BINARY)
        self.assertEqual(tme.read_skip_paths(target, "/h"), ["/x"])

    @unittest.skipIf(os.geteuid() == 0, "root can read anything")
    def test_permission_denied_mentions_full_disk_access(self):
        target = self.plist({})
        os.chmod(target, 0)
        with self.assertRaisesRegex(tme.Refused, "Full Disk Access"):
            tme.read_skip_paths(target, "/h")

    def test_corrupt(self):
        target = self.write("tm.plist", content="not a plist")
        with self.assertRaisesRegex(tme.Refused, "cannot read"):
            tme.read_skip_paths(target, "/h")


class TmutilTests(unittest.TestCase):
    def runner(self, returncode=0, stdout="", stderr=""):
        calls = []

        def run(args, **_kwargs):
            calls.append(args)
            return SimpleNamespace(returncode=returncode, stdout=stdout,
                                   stderr=stderr)
        return run, calls

    def test_is_excluded(self):
        run, calls = self.runner(stdout="[Excluded]    /a b\n")
        self.assertEqual(tme.Tmutil(run).is_excluded("/a b"), "excluded")
        self.assertEqual(calls, [["tmutil", "isexcluded", "/a b"]])
        run, _ = self.runner(stdout="[Included]    /a\n")
        self.assertEqual(tme.Tmutil(run).is_excluded("/a"), "included")
        run, _ = self.runner(stdout="garbage")
        self.assertEqual(tme.Tmutil(run).is_excluded("/a"), "unknown")

    def test_add_ok(self):
        run, calls = self.runner()
        self.assertIsNone(tme.Tmutil(run).add_exclusion("/a b"))
        self.assertEqual(calls, [["tmutil", "addexclusion", "-p", "/a b"]])

    def test_add_failure(self):
        run, _ = self.runner(returncode=1, stderr="denied\n")
        self.assertEqual(tme.Tmutil(run).add_exclusion("/a"), "denied")
        run, _ = self.runner(returncode=3)
        self.assertEqual(tme.Tmutil(run).add_exclusion("/a"),
                         "exit status 3")

    def test_add_oserror(self):
        def run(_args, **_kwargs):
            raise OSError("no tmutil")
        self.assertEqual(tme.Tmutil(run).add_exclusion("/a"), "no tmutil")


# ---------------------------------------------------------------------------
# Classification
# ---------------------------------------------------------------------------

class ClassifyTests(TempCase):
    def statuses(self, paths, skip):
        return {t.path: t for t in tme.classify(paths, skip)}

    def test_buckets(self):
        add = self.mkdir("add")
        present = self.mkdir("present")
        real = self.mkdir("real")
        link = self.path("link")
        os.symlink(real, link)
        missing = self.path("missing")
        result = self.statuses([add, present, link, missing], [present])
        self.assertEqual(result[add].status, tme.ADD)
        self.assertEqual(result[present].status, tme.PRESENT)
        self.assertEqual(result[link].status, tme.SYMLINK)
        self.assertEqual(result[link].resolved, real)
        self.assertEqual(result[missing].status, tme.MISSING)

    def test_under_symlinked_parent(self):
        self.mkdir("real", "child")
        os.symlink(self.path("real"), self.path("link"))
        child = self.path("link", "child")
        result = self.statuses([child], [])
        self.assertEqual(result[child].status, tme.SYMLINK)
        self.assertEqual(result[child].resolved, self.path("real", "child"))

    def test_mount_point_is_volume(self):
        vol = self.mkdir("vol")
        result = tme.classify([vol], [vol],
                              ismount=lambda p: p == vol)
        self.assertEqual(result[0].status, tme.VOLUME)

    def test_symlink_wins_over_volume(self):
        os.symlink(self.mkdir("real"), self.path("link"))
        link = self.path("link")
        result = tme.classify([link], [], ismount=lambda _p: True)
        self.assertEqual(result[0].status, tme.SYMLINK)

    def test_dangling_symlink(self):
        link = self.path("dangling")
        os.symlink(self.path("gone"), link)
        self.assertEqual(self.statuses([link], [])[link].status, tme.SYMLINK)

    def test_symlink_in_skip_paths_still_symlink(self):
        os.symlink(self.mkdir("real"), self.path("link"))
        link = self.path("link")
        self.assertEqual(self.statuses([link], [link])[link].status,
                         tme.SYMLINK)

    def test_covered_by_nearest_parent(self):
        deep = self.mkdir("a", "b", "c")
        result = self.statuses([deep], [self.path("a"), self.path("a", "b")])
        self.assertEqual(result[deep].status, tme.ADD)
        self.assertEqual(result[deep].covered_by, self.path("a", "b"))

    def test_covered_uses_components(self):
        target = self.write("x.json")
        result = self.statuses([target], [self.path("x")])
        self.assertEqual(result[target].covered_by, "")

    def test_unmanaged_sorted(self):
        self.assertEqual(tme.unmanaged(["/c", "/b", "/a"], ["/b"]),
                         ["/a", "/c"])


# ---------------------------------------------------------------------------
# main()
# ---------------------------------------------------------------------------

class MainTests(TempCase):
    def setUp(self):
        super().setUp()
        self.home = self.mkdir("home")
        self.conf_dir = self.mkdir("home", ".config", "tm-exclusions",
                                   "config.d")
        self.plist = self.path("tm.plist")
        self.uid = os.getuid() or 501

    def conf(self, *paths, name="00-base.yaml"):
        lines = "".join("  - %s\n" % p for p in paths)
        self.write("home", ".config", "tm-exclusions", "config.d", name,
                   content="exclude:\n" + lines)

    def skip(self, *paths):
        with open(self.plist, "wb") as handle:
            plistlib.dump({"SkipPaths": list(paths)}, handle)

    def getpwuid(self, uid):
        if uid != self.uid:
            raise KeyError(uid)
        return SimpleNamespace(pw_name="alice", pw_dir=self.home)

    @staticmethod
    def no_users(name):
        raise KeyError(name)

    def stat_fn(self, path):
        st = os.stat(path)
        return SimpleNamespace(st_mode=st.st_mode, st_uid=self.uid)

    def run_main(self, *argv, tty=True, answer="", tmutil=None, euid=0,
                 environ=None, system="Darwin", which=lambda _n: "/x",
                 getpwnam=None):
        out, err = io.StringIO(), io.StringIO()
        prompts = []
        tmutil = tmutil if tmutil is not None else FakeTmutil()

        def fake_input(prompt):
            prompts.append(prompt)
            return answer

        if environ is None:
            environ = {"SUDO_UID": str(self.uid), "SUDO_USER": "alice"}
        code = tme.main(list(argv), out=out, err=err, is_tty=tty,
                        input_fn=fake_input, euid=euid, environ=environ,
                        system=system, which=which, getpwuid=self.getpwuid,
                        getpwnam=getpwnam or self.no_users,
                        stat_fn=self.stat_fn, tmutil=tmutil,
                        plist_path=self.plist)
        return SimpleNamespace(code=code, out=out.getvalue(),
                               err=err.getvalue(), prompts=prompts,
                               tmutil=tmutil)

    def test_not_darwin(self):
        result = self.run_main(system="Linux")
        self.assertEqual(result.code, tme.EXIT_REFUSED)
        self.assertIn("only runs on macOS", result.err)

    def test_no_tmutil(self):
        result = self.run_main(which=lambda _n: None)
        self.assertEqual(result.code, tme.EXIT_REFUSED)
        self.assertIn("tmutil not found", result.err)

    def test_not_root(self):
        result = self.run_main(euid=501)
        self.assertEqual(result.code, tme.EXIT_REFUSED)
        self.assertIn("sudo", result.err)

    def test_no_config(self):
        result = self.run_main()
        self.assertEqual(result.code, tme.EXIT_REFUSED)
        self.assertIn("no *.yaml files in %s" % self.conf_dir, result.err)
        self.assertEqual(result.out, "")

    def test_config_error_shows_nothing(self):
        self.conf("/Users/alice")
        result = self.run_main()
        self.assertEqual(result.code, tme.EXIT_REFUSED)
        self.assertIn("whole user home", result.err)
        self.assertEqual(result.out, "")

    def test_nothing_to_add_still_lists_everything(self):
        a = self.mkdir("a")
        self.conf(a, self.path("missing"))
        self.skip(a, "/other/")
        result = self.run_main()
        self.assertEqual(result.code, tme.EXIT_OK)
        self.assertEqual(result.prompts, [])
        self.assertRegex(result.out, r"present\s+included\s+%s" % a)
        self.assertIn(self.path("missing"), result.out)
        self.assertIn("not in any config (1):\n  /other\n", result.out)
        self.assertIn("Nothing to add.", result.out)

    def test_present_isexcluded_state_shown(self):
        a = self.mkdir("a")
        self.conf(a)
        self.skip(a)
        result = self.run_main(tmutil=FakeTmutil(excluded=[a]))
        self.assertRegex(result.out, r"present\s+excluded\s+%s" % a)

    def test_prompt_no(self):
        a = self.mkdir("a")
        self.conf(a)
        result = self.run_main(answer="n")
        self.assertEqual(result.code, tme.EXIT_OK)
        self.assertEqual(result.prompts, ["\nAdd 1 exclusion? [y/N] "])
        self.assertEqual(result.tmutil.added, [])
        self.assertIn("Aborted", result.out)

    def test_prompt_default_is_no(self):
        self.conf(self.mkdir("a"))
        self.assertEqual(self.run_main(answer="").tmutil.added, [])

    def test_prompt_yes(self):
        a, b = self.mkdir("a"), self.mkdir("b c")
        self.conf(a, b)
        result = self.run_main(answer="y")
        self.assertEqual(result.code, tme.EXIT_OK)
        self.assertEqual(result.prompts, ["\nAdd 2 exclusions? [y/N] "])
        self.assertEqual(result.tmutil.added, [a, b])
        self.assertIn("[2/2] added   %s" % b, result.out)
        self.assertRegex(result.out, r"Now:\n\s+excluded\s+%s" % a)

    def test_yes_flag_skips_prompt(self):
        a = self.mkdir("a")
        self.conf(a)
        result = self.run_main("--yes", tty=False)
        self.assertEqual(result.prompts, [])
        self.assertEqual(result.tmutil.added, [a])

    def test_not_tty_without_yes(self):
        self.conf(self.mkdir("a"))
        result = self.run_main(tty=False)
        self.assertEqual(result.code, tme.EXIT_OK)
        self.assertEqual(result.tmutil.added, [])
        self.assertIn("nothing added", result.err)

    def test_failure_continues_and_exits_nonzero(self):
        a, b, c = self.mkdir("a"), self.mkdir("b"), self.mkdir("c")
        self.conf(a, b, c)
        result = self.run_main("--yes", tmutil=FakeTmutil(fail=[b]))
        self.assertEqual(result.code, tme.EXIT_ADD_FAILED)
        self.assertEqual(result.tmutil.added, [a, c])
        self.assertIn("[2/3] FAILED  %s" % b, result.err)
        self.assertEqual(result.err.count("hint: "), 1)

    def test_non_permission_failure_has_no_hint(self):
        a = self.mkdir("a")
        self.conf(a)
        tmutil = FakeTmutil(fail=[a], fail_message="Invalid argument")
        result = self.run_main("--yes", tmutil=tmutil)
        self.assertEqual(result.code, tme.EXIT_ADD_FAILED)
        self.assertNotIn("hint: ", result.err)

    def test_volume_reported_not_added(self):
        vol = self.mkdir("vol")
        self.conf(vol)
        real_ismount = os.path.ismount
        os.path.ismount = lambda p: p == vol or real_ismount(p)
        self.addCleanup(setattr, os.path, "ismount", real_ismount)
        result = self.run_main("--yes",
                               tmutil=FakeTmutil(excluded=[vol]))
        self.assertEqual(result.tmutil.added, [])
        self.assertRegex(result.out, r"volume\s+excluded\s+%s" % vol)
        self.assertIn("addexclusion -v", result.out)
        self.assertIn("1 volume", result.out)
        self.assertIn("Nothing to add.", result.out)

    def test_symlink_reported_not_added(self):
        real = self.mkdir("real")
        link = self.path("link")
        os.symlink(real, link)
        self.conf(link)
        result = self.run_main("--yes")
        self.assertEqual(result.tmutil.added, [])
        self.assertIn("%s -> %s" % (link, real), result.out)

    def test_warnings(self):
        parent = self.mkdir("p")
        child = self.mkdir("p", "c")
        self.conf(child, name="00-a.yaml")
        self.conf(child, name="10-b.yaml")
        self.skip(parent)
        result = self.run_main("--yes")
        self.assertIn("listed more than once: 00-a.yaml, 10-b.yaml",
                      result.out)
        self.assertIn("%s is already covered by excluded parent %s"
                      % (child, parent), result.out)
        self.assertEqual(result.tmutil.added, [child])

    def test_second_run_is_idempotent(self):
        a = self.mkdir("a")
        self.conf(a)
        first = self.run_main("--yes")
        self.assertEqual(first.tmutil.added, [a])
        self.skip(a)  # what tmutil would have written
        second = self.run_main("--yes")
        self.assertEqual(second.tmutil.added, [])
        self.assertIn("Nothing to add.", second.out)

    def test_user_common_in_report(self):
        self.mkdir("home", ".cache")
        self.write("home", ".config", "tm-exclusions", "config.d",
                   "10-users.yaml",
                   content="users: [alice]\nuser_common_exclude: [.cache]\n")
        result = self.run_main(
            answer="n", getpwnam=lambda _n: SimpleNamespace(pw_dir=self.home))
        self.assertRegex(result.out,
                         r"ADD\s+included\s+%s/\.cache" % self.home)

    def test_config_dir_override(self):
        other = self.mkdir("other")
        self.write("other", "x.yaml", content="exclude: [%s]\n" % other)
        result = self.run_main("--config-dir", other, answer="n")
        self.assertIn("Config: %s (x.yaml)" % other, result.out)


class PermissionErrorTests(unittest.TestCase):
    def test_detects(self):
        for message in ("Operation not permitted", "Permission denied",
                        "Error (100002): permission denied"):
            self.assertTrue(tme.looks_like_permission_error(message))

    def test_other(self):
        self.assertFalse(tme.looks_like_permission_error(
            "/nix: The operation couldn't be completed. Invalid argument"))


class YamlMissingMessageTests(unittest.TestCase):
    def test_plain(self):
        message = tme.yaml_missing_message({}, "/usr/bin/python3")
        self.assertIn("PyYAML not found for /usr/bin/python3", message)
        self.assertNotIn("sudo", message)

    def test_under_sudo(self):
        message = tme.yaml_missing_message({"SUDO_UID": "501"},
                                           "/usr/bin/python3")
        self.assertIn('sudo env "PATH=$PATH" tm-exclusions', message)


if __name__ == "__main__":
    unittest.main()
