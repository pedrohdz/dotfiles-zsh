"""Tests for home/.local/bin/clean-dev-deps.

Run from the repo root:
    python3 -m unittest discover -s tests/python -v

Every test builds a fake tree in a temp directory; nothing outside it is read
or deleted.
"""

import importlib.machinery
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)),
    "..", "..", "home", ".local", "bin", "clean-dev-deps")


def load_script():
    # Don't leave a __pycache__ next to the script in home/.local/bin.
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("clean_dev_deps", SCRIPT)
    spec = importlib.util.spec_from_loader("clean_dev_deps", loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


cdd = load_script()


def no_processes(_names):
    return []


class TreeCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        # realpath: macOS temp dirs live behind a /var -> /private/var link.
        self.root = os.path.realpath(self._tmp.name)

    def path(self, *parts):
        return os.path.join(self.root, *parts)

    def write(self, *parts, content="x"):
        target = self.path(*parts)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8") as handle:
            handle.write(content)
        return target

    def make_tf(self, project, backend="s3", with_provider=True):
        """A project with a .terraform dir; returns the .terraform path."""
        tf = self.path(project, ".terraform")
        os.makedirs(tf)
        if backend is not None:
            self.write(project, ".terraform", "terraform.tfstate",
                       content=json.dumps({"backend": {"type": backend}}))
        if with_provider:
            self.write(project, ".terraform", "providers", "p", "bin",
                       content="binary" * 100)
        self.write(project, "main.tf", content="# config")
        return tf

    def run_main(self, *argv, tty=False, answer="", running=no_processes):
        out, err = io.StringIO(), io.StringIO()
        prompts = []

        def fake_input(prompt):
            prompts.append(prompt)
            return answer

        code = cdd.main(list(argv), out=out, err=err, is_tty=tty,
                        input_fn=fake_input, find_running_fn=running)
        return code, out.getvalue(), err.getvalue(), prompts


class DiscoveryTests(TreeCase):
    def test_s3_backend_is_removable(self):
        tf = self.make_tf("proj")
        entries = cdd.discover([self.root])
        self.assertEqual([(e.path, e.remove) for e in entries], [(tf, True)])
        self.assertGreater(entries[0].size, 0)

    def test_no_backend_file_and_no_state_is_removable(self):
        self.make_tf("proj", backend=None)
        self.assertTrue(cdd.discover([self.root])[0].remove)

    def test_local_backend_is_kept(self):
        self.make_tf("proj", backend="local")
        entry = cdd.discover([self.root])[0]
        self.assertFalse(entry.remove)
        self.assertIn("local backend", entry.reason)

    def test_neighbouring_state_file_is_kept(self):
        self.make_tf("proj")
        self.write("proj", "terraform.tfstate", content='{"version": 4}')
        entry = cdd.discover([self.root])[0]
        self.assertFalse(entry.remove)
        self.assertIn("local state next to it", entry.reason)

    def test_reason_names_every_state_file(self):
        self.make_tf("proj")
        self.write("proj", "terraform.tfstate", content="{}")
        self.write("proj", "terraform.tfstate.backup", content="{}")
        entry = cdd.discover([self.root])[0]
        self.assertIn("terraform.tfstate, terraform.tfstate.backup",
                      entry.reason)

    def test_neighbouring_state_backup_is_kept(self):
        self.make_tf("proj")
        self.write("proj", "terraform.tfstate.backup", content="{}")
        self.assertFalse(cdd.discover([self.root])[0].remove)

    def test_empty_neighbouring_state_file_is_ignored(self):
        self.make_tf("proj")
        self.write("proj", "terraform.tfstate", content="")
        self.assertTrue(cdd.discover([self.root])[0].remove)

    def test_workspace_state_dir_is_kept(self):
        self.make_tf("proj")
        self.write("proj", "terraform.tfstate.d", "dev", "terraform.tfstate")
        self.assertFalse(cdd.discover([self.root])[0].remove)

    def test_unreadable_backend_file_is_kept(self):
        self.make_tf("proj", backend=None)
        self.write("proj", ".terraform", "terraform.tfstate", content="{not json")
        entry = cdd.discover([self.root])[0]
        self.assertFalse(entry.remove)
        self.assertIn("unreadable", entry.reason)

    def test_does_not_descend_into_a_match(self):
        self.make_tf("proj")
        os.makedirs(self.path("proj", ".terraform", "modules", ".terraform"))
        entries = cdd.discover([self.root])
        self.assertEqual(len(entries), 1)

    def test_exact_name_only(self):
        os.makedirs(self.path("proj", ".terraform-docs"))
        os.makedirs(self.path("proj", "x.terraform"))
        self.write("proj", ".terraform.lock.hcl")
        self.assertEqual(cdd.discover([self.root]), [])

    def test_symlink_named_terraform_is_kept_not_removed(self):
        target = self.path("elsewhere")
        os.makedirs(target)
        os.makedirs(self.path("proj"))
        os.symlink(target, self.path("proj", ".terraform"))
        entry = cdd.discover([self.root])[0]
        self.assertFalse(entry.remove)
        self.assertIn("symlink", entry.reason)

    def test_found_through_symlinked_directory_and_listed_once(self):
        tf = self.make_tf(os.path.join("real", "proj"))
        os.symlink(self.path("real"), self.path("alias"))
        entries = cdd.discover([self.root])
        self.assertEqual([e.path for e in entries], [tf])

    def test_match_outside_root_is_kept(self):
        with tempfile.TemporaryDirectory() as other:
            other = os.path.realpath(other)
            os.makedirs(os.path.join(other, "proj", ".terraform"))
            os.makedirs(self.path("scan"))
            os.symlink(other, self.path("scan", "link"))
            entries = cdd.discover([self.path("scan")])
            self.assertEqual(len(entries), 1)
            self.assertFalse(entries[0].remove)
            self.assertIn("outside", entries[0].reason)

    def test_symlink_loop_terminates(self):
        self.make_tf("proj")
        os.symlink(self.root, self.path("proj", "loop"))
        entries = cdd.discover([self.root])
        self.assertEqual(len(entries), 1)

    def test_overlapping_roots_listed_once(self):
        self.make_tf(os.path.join("a", "proj"))
        entries = cdd.discover([self.root, self.path("a")])
        self.assertEqual(len(entries), 1)

    def test_size_does_not_follow_symlinks(self):
        tf = self.make_tf("proj", with_provider=False)
        big = self.write("cache", "big", content="z" * 200000)
        os.symlink(big, os.path.join(tf, "link"))
        os.symlink(self.path("cache"), os.path.join(tf, "dirlink"))
        self.assertLess(cdd.dir_size(tf), 100000)


class MainTests(TreeCase):
    def test_list_never_deletes_and_never_prompts(self):
        tf = self.make_tf("proj")
        code, out, _err, prompts = self.run_main(
            "--list", self.root, tty=True)
        self.assertEqual(code, 0)
        self.assertTrue(os.path.isdir(tf))
        self.assertIn("REMOVE", out)
        self.assertEqual(prompts, [])

    def test_dry_run_alias(self):
        tf = self.make_tf("proj")
        self.run_main("--dry-run", self.root, "--yes")
        self.assertTrue(os.path.isdir(tf))

    def test_no_terminal_without_yes_deletes_nothing(self):
        tf = self.make_tf("proj")
        code, _out, err, prompts = self.run_main(self.root, tty=False)
        self.assertEqual(code, 0)
        self.assertTrue(os.path.isdir(tf))
        self.assertIn("--yes", err)
        self.assertEqual(prompts, [])

    def test_prompt_yes_deletes(self):
        tf = self.make_tf("proj")
        code, _out, _err, prompts = self.run_main(
            self.root, tty=True, answer="y")
        self.assertEqual(code, 0)
        self.assertFalse(os.path.exists(tf))
        self.assertEqual(len(prompts), 1)

    def test_prompt_no_keeps(self):
        tf = self.make_tf("proj")
        for answer in ("", "n", "no", "maybe"):
            self.run_main(self.root, tty=True, answer=answer)
            self.assertTrue(os.path.isdir(tf), answer)

    def test_yes_deletes_without_prompt(self):
        tf = self.make_tf("proj")
        code, _out, _err, prompts = self.run_main(self.root, "-y")
        self.assertEqual(code, 0)
        self.assertFalse(os.path.exists(tf))
        self.assertEqual(prompts, [])

    def test_state_and_neighbours_survive(self):
        tf = self.make_tf("proj")
        state = self.write("proj", "other.tfstate.backup", content="")
        lock = self.write("proj", ".terraform.lock.hcl")
        tfvars = self.write("proj", "prod.tfvars")
        main_tf = self.path("proj", "main.tf")
        self.run_main(self.root, "--yes")
        self.assertFalse(os.path.exists(tf))
        for survivor in (state, lock, tfvars, main_tf):
            self.assertTrue(os.path.exists(survivor), survivor)

    def test_kept_projects_are_not_deleted(self):
        local = self.make_tf("local", backend="local")
        stated = self.make_tf("stated")
        self.write("stated", "terraform.tfstate", content="{}")
        gone = self.make_tf("remote")
        self.run_main(self.root, "--yes")
        self.assertTrue(os.path.isdir(local))
        self.assertTrue(os.path.isdir(stated))
        self.assertFalse(os.path.exists(gone))

    def test_running_process_blocks_deletion(self):
        tf = self.make_tf("proj")
        code, _out, err, _p = self.run_main(
            self.root, "--yes", running=lambda names: ["tofu"])
        self.assertEqual(code, cdd.EXIT_REFUSED)
        self.assertTrue(os.path.isdir(tf))
        self.assertIn("tofu", err)

    def test_running_process_does_not_block_listing(self):
        self.make_tf("proj")
        code, out, _err, _p = self.run_main(
            "--list", self.root, running=lambda names: ["tofu"])
        self.assertEqual(code, 0)
        self.assertIn("REMOVE", out)

    def test_process_check_failure_blocks_deletion(self):
        tf = self.make_tf("proj")

        def broken(_names):
            raise RuntimeError("no pgrep")

        code, _out, _err, _p = self.run_main(self.root, "-y", running=broken)
        self.assertEqual(code, cdd.EXIT_REFUSED)
        self.assertTrue(os.path.isdir(tf))

    def test_bad_root_is_refused(self):
        code, _out, err, _p = self.run_main(self.path("missing"))
        self.assertEqual(code, cdd.EXIT_REFUSED)
        self.assertIn("not a directory", err)

    def test_symlinked_root_is_resolved(self):
        self.make_tf(os.path.join("real", "proj"))
        link = self.path("link")
        os.symlink(self.path("real"), link)
        code, out, _err, _p = self.run_main("--list", link)
        self.assertEqual(code, 0)
        self.assertIn(self.path("real", "proj", ".terraform"), out)

    def test_nothing_to_do(self):
        os.makedirs(self.path("empty"))
        code, out, _err, prompts = self.run_main(self.root, tty=True)
        self.assertEqual(code, 0)
        self.assertEqual(prompts, [])
        self.assertIn("0 to remove", out)

    def test_delete_entry_refuses_a_symlink(self):
        target = self.path("keep")
        os.makedirs(target)
        link = self.path("proj", ".terraform")
        os.makedirs(os.path.dirname(link))
        os.symlink(target, link)
        entry = cdd.Entry(cdd.KINDS[0], link, True)
        self.assertIsNotNone(cdd.delete_entry(entry))
        self.assertTrue(os.path.isdir(target))

    def test_delete_entry_rechecks_state(self):
        tf = self.make_tf("proj")
        entry = cdd.discover([self.root])[0]
        self.write("proj", "terraform.tfstate", content="{}")
        self.assertIn("now kept", cdd.delete_entry(entry))
        self.assertTrue(os.path.isdir(tf))


class TtyStringIO(io.StringIO):
    def isatty(self):
        return True


class ProgressTests(TreeCase):
    def run_with_stderr(self, err, *argv):
        out = io.StringIO()
        code = cdd.main(list(argv), out=out, err=err, is_tty=False,
                        find_running_fn=no_processes)
        return code, out.getvalue()

    def test_no_progress_when_stderr_is_not_a_terminal(self):
        self.make_tf("proj")
        err = io.StringIO()
        self.run_with_stderr(err, self.root, "--yes")
        self.assertNotIn("\x1b", err.getvalue())
        self.assertNotIn("Scanning", err.getvalue())

    def test_progress_shown_and_cleared_on_a_terminal(self):
        tf = self.make_tf("proj")
        err = TtyStringIO()
        code, out = self.run_with_stderr(err, self.root, "--yes")
        self.assertEqual(code, 0)
        self.assertFalse(os.path.exists(tf))
        self.assertIn("Scanning", err.getvalue())
        self.assertIn("Sizing", err.getvalue())
        self.assertIn("Removing [1/1]", err.getvalue())
        self.assertIn("[1/1] removed", out)
        # The status line is erased, not left on screen.
        self.assertTrue(err.getvalue().endswith("\r\x1b[K"))

    def test_progress_does_not_pollute_stdout(self):
        self.make_tf("proj")
        _code, out = self.run_with_stderr(TtyStringIO(), "--list", self.root)
        self.assertNotIn("\x1b", out)
        self.assertNotIn("Scanning", out)

    def test_long_status_is_truncated(self):
        stream = io.StringIO()
        line = cdd.StatusLine(stream)
        # Pin the width: it otherwise follows the terminal running the test.
        with mock.patch.dict(os.environ, {"COLUMNS": "80"}):
            line.update("x" * 500, force=True)
        # Erase prefix, then the text cut to 79 columns ending in "...".
        self.assertEqual(stream.getvalue(), "\r\x1b[K" + "x" * 76 + "...")


class FindRunningTests(unittest.TestCase):
    def test_unlikely_process_name_is_not_found(self):
        self.assertEqual(cdd.find_running(["no-such-process-xyzzy-12345"]), [])


if __name__ == "__main__":
    unittest.main()
