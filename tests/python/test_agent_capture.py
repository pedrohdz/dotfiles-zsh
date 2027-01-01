"""Tests for home/.local/bin/agent-capture.

Run from the repo root:
    python3 -m unittest discover -s tests/python -v

Real processes and real files, all in temp directories: the script is run as
a command, once with stdout on a pipe and, for the terminal behaviour, once
with stdout on a pseudo-terminal.  Nothing is faked.  The clipboard and the
bell are not tested (--no-copy, and commands that finish quickly).  Strings
that look like secrets are built at run time, so that the repo's secret scan
does not flag this file.
"""

import importlib.machinery
import importlib.util
import contextlib
import io
import os
import pty
import re
import select
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SCRIPT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)),
    "..", "..", "home", ".local", "bin", "agent-capture")
START = "# ---- agent-capture: start ----"
FINISHED = "# ---- agent-capture: finished ----"


def fields(text):
    """The `# key:   value` lines of a capture, as a dict."""
    found = {}
    for line in text.splitlines():
        match = re.match(r"^# (\w+): +(.*)$", line)
        if match:
            found[match.group(1)] = match.group(2)
    return found


def load_script():
    # Don't leave a __pycache__ next to the script in home/.local/bin.
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("agent_capture", SCRIPT)
    spec = importlib.util.spec_from_loader("agent_capture", loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


ac = load_script()


#------------------------------------------------------------------------------
# Cleaning and scrubbing
#------------------------------------------------------------------------------
class CleanLineTests(unittest.TestCase):
    def test_colour_and_cursor_codes_are_removed(self):
        self.assertEqual(
            ac.clean_line("\x1b[1;31mred\x1b[0m \x1b[2Kok"), "red ok")

    def test_title_and_link_codes_are_removed(self):
        self.assertEqual(ac.clean_line("\x1b]0;title\x07text"), "text")
        self.assertEqual(
            ac.clean_line("\x1b]8;;http://x\x1b\\link\x1b]8;;\x1b\\"), "link")

    def test_a_progress_line_keeps_its_last_update(self):
        self.assertEqual(ac.clean_line("10%\r50%\r100%"), "100%")

    def test_a_trailing_erase_after_the_return_keeps_the_text(self):
        self.assertEqual(ac.clean_line("done\r\x1b[K"), "done")

    def test_crlf_and_other_control_characters(self):
        self.assertEqual(ac.clean_line("line\r"), "line")
        self.assertEqual(ac.clean_line("a\x00b\x07c\x08d"), "abcd")

    def test_tabs_and_utf8_are_kept(self):
        self.assertEqual(ac.clean_line("a\tb \u2192 c"), "a\tb \u2192 c")


class ScrubberTests(unittest.TestCase):
    def scrub(self, text):
        return ac.Scrubber().line(text)

    def test_key_value_secrets_keep_the_name_and_lose_the_value(self):
        self.assertEqual(
            self.scrub("export DB_PASSWORD=hunter22"),
            "export DB_PASSWORD=<REDACTED>")
        self.assertEqual(
            self.scrub('{"api_key": "abc def"}'),
            '{"api_key": <REDACTED>}')
        self.assertEqual(
            self.scrub("secret: s3cr3t!"), "secret: <REDACTED>")

    def test_bearer_tokens(self):
        out = self.scrub("Authorization: Bearer abcdef0123456789")
        self.assertNotIn("abcdef0123456789", out)

    def test_aws_keys(self):
        key = "AKIA" + "ABCDEFGHIJKLMNOP"
        self.assertEqual(self.scrub("key " + key), "key <AWS-KEY>")

    def test_service_tokens(self):
        token = "gh" + "p_" + "a" * 30
        self.assertEqual(self.scrub("t=" + token + " x"), "t=<TOKEN> x")

    def test_jwts(self):
        jwt = "ey" + "J" + "hbGciOiJIUzI1NiJ9" + "." + "payload.sig"
        self.assertEqual(self.scrub("jwt " + jwt), "jwt <JWT>")

    def test_credentials_in_urls(self):
        self.assertEqual(
            self.scrub("git clone https://user:pw@example.com/x"),
            "git clone https://<CREDS>@example.com/x")

    def test_yubikey_otps(self):
        otp = "ccccccbcdefg" + "hijklnrtuvcb" * 3
        self.assertEqual(self.scrub("pw" + otp), "pw<OTP>")

    def test_private_key_blocks_are_dropped_as_a_whole(self):
        begin = "-----BEGIN " + "RSA PRIVATE KEY-----"
        end = "-----END " + "RSA PRIVATE KEY-----"
        scrubber = ac.Scrubber()
        self.assertEqual(scrubber.line(begin), "<PRIVATE KEY REDACTED>")
        self.assertIsNone(scrubber.line("MIIEowIBAAKCAQEA"))
        self.assertIsNone(scrubber.line(end))
        self.assertEqual(scrubber.line("after"), "after")

    def test_ordinary_output_is_left_alone(self):
        for text in [
                "commit 0765034a1b2c3d4e5f60718293a4b5c6d7e8f901",
                "/nix/store/63l05dvbhn50bnzlrjc8l9i7yapvkpmi-openssh-10.6p2",
                "author: Pedro",
                "passenger: 4",
                "3 passed, 0 failed in 0.02s"]:
            with self.subTest(text=text):
                self.assertEqual(self.scrub(text), text)


class ScrubArgTests(unittest.TestCase):
    def test_the_whole_value_of_an_assignment_goes_spaces_and_all(self):
        self.assertEqual(ac.scrub_arg("DB_PASSWORD=alpha omega"),
                         "DB_PASSWORD=<REDACTED>")
        self.assertEqual(ac.scrub_arg("--password=a b c"),
                         "--password=<REDACTED>")
        self.assertEqual(ac.scrub_arg("api_key: 'x y'"),
                         "api_key: <REDACTED>")

    def test_escape_codes_in_an_argument_do_not_hide_a_secret(self):
        self.assertEqual(
            ac.scrub_arg("\x1b[1mpassword\x1b[0m=hunter22"),
            "password=<REDACTED>")
        self.assertEqual(ac.scrub_arg("\x1b[1mplain\x1b[0m"), "plain")

    def test_other_arguments_get_the_usual_scrubbing(self):
        self.assertEqual(ac.scrub_arg("https://u:pw@example.com/"),
                         "https://<CREDS>@example.com/")
        self.assertEqual(ac.scrub_arg("plain words here"), "plain words here")
        self.assertEqual(ac.scrub_arg("author=Pedro H"), "author=Pedro H")


class EscalationTests(unittest.TestCase):
    def test_interrupts_are_counted_within_the_window(self):
        escalation = ac.Escalation(window=3)
        self.assertEqual([escalation.hit(0), escalation.hit(1),
                          escalation.hit(2.5)], [1, 2, 3])

    def test_old_interrupts_are_forgotten(self):
        escalation = ac.Escalation(window=3)
        escalation.hit(0)
        escalation.hit(1)
        self.assertEqual(escalation.hit(10), 1)


class DescribeExitTests(unittest.TestCase):
    def test_the_exit_line(self):
        self.assertEqual(ac.describe_exit(3, 0, True, None), "3")
        self.assertEqual(ac.describe_exit(143, 15, True, None),
                         "143 (killed by signal 15, SIGTERM)")
        self.assertEqual(ac.describe_exit(0, 0, False, None),
                         "n/a (read from stdin)")
        self.assertEqual(ac.describe_exit(1, 0, True, "n/a (why)"),
                         "n/a (why)")


class CaptureTests(unittest.TestCase):
    def capture(self, chunks, head=1000, tail=1000, **options):
        out = io.BytesIO()
        cap = ac.Capture(out, head, tail, **options)
        for chunk in chunks:
            cap.feed(chunk)
        cap.finish()
        return out.getvalue().decode(), cap

    def test_lines_split_across_chunks_are_joined(self):
        text, _ = self.capture([b"hel", b"lo\nwor", b"ld\n"])
        self.assertEqual(text, "hello\nworld\n")

    def test_a_multibyte_character_split_across_chunks_survives(self):
        data = "caf\u00e9\n".encode()
        text, _ = self.capture([data[:4], data[4:]])
        self.assertEqual(text, "caf\u00e9\n")

    def test_a_last_line_without_a_newline_is_kept(self):
        text, _ = self.capture([b"a\nb"])
        self.assertEqual(text, "a\nb\n")

    def test_invalid_utf8_does_not_fail(self):
        text, _ = self.capture([b"a\xff\xfeb\n"])
        self.assertIn("a", text)
        self.assertIn("b", text)

    def test_long_output_keeps_the_head_and_the_tail(self):
        lines = ["line %03d\n" % number for number in range(100)]
        text, cap = self.capture(
            [line.encode() for line in lines], head=100, tail=50)
        self.assertTrue(text.startswith("line 000\n"))
        self.assertTrue(text.endswith("line 099\n"))
        self.assertIn("bytes omitted", text)
        self.assertNotIn("line 050\n", text)
        self.assertEqual(cap.omitted + cap.written + cap.tail_bytes,
                         sum(len(line) for line in lines))

    def test_output_that_fits_has_no_omitted_note(self):
        text, cap = self.capture([b"a\nb\n"])
        self.assertNotIn("omitted", text)
        self.assertEqual(cap.omitted, 0)

    def test_an_endless_line_keeps_only_its_start_and_its_end(self):
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=2000)
        for number in range(2000):
            cap.feed(b"x" * 1000)
            self.assertLessEqual(len(cap.pending), 2 * 2000 + 1000)
            self.assertLessEqual(len(cap.line_start), 2000)
        cap.feed(b"END\n")
        text = out.getvalue().decode()
        self.assertTrue(text.startswith("x" * 2000))
        self.assertIn("characters omitted", text)
        self.assertTrue(text.endswith("xxEND\n"))
        self.assertLess(len(text), 4500)

    def test_progress_updates_without_a_newline_do_not_pile_up(self):
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000)
        for percent in range(50000):
            cap.feed(("%d%%\r" % percent).encode())
            self.assertLess(len(cap.pending), 40)
        cap.finish()
        self.assertEqual(out.getvalue().decode(), "49999%\n")

    def test_a_progress_line_after_a_cut_starts_over(self):
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=10)
        cap.feed(b"a" * 100 + b"\rdone\n")
        self.assertEqual(out.getvalue().decode(), "done\n")

    def test_one_line_bigger_than_the_head_keeps_its_start_and_its_end(self):
        line = "A" * 250 + "B" * 250
        text, cap = self.capture(
            [(line + "\n").encode()], head=100, tail=50)
        self.assertTrue(text.startswith("A" * 100))
        self.assertTrue(text.endswith("B" * 49 + "\n"))
        self.assertIn("\n# ... 351 bytes omitted ...\n", text)
        self.assertEqual(cap.omitted + cap.written + cap.tail_bytes, 501)

    def test_the_head_is_never_exceeded_and_the_tail_never_empty(self):
        for head, tail in [(0, 50), (10, 0), (7, 7), (1000, 1000)]:
            with self.subTest(head=head, tail=tail):
                lines = [("x" * number + "\n").encode()
                         for number in range(1, 60)]
                text, cap = self.capture(lines, head=head, tail=tail)
                self.assertLessEqual(cap.written, head)
                self.assertLessEqual(cap.tail_bytes, tail)
                self.assertEqual(cap.omitted + cap.written + cap.tail_bytes,
                                 sum(len(line) for line in lines))

    def test_a_secret_running_through_the_cut_is_redacted_whole(self):
        line = "DB_PASSWORD=" + "A" * 5000 + "SECRET_SUFFIX\n"
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=1000)
        cap.feed(line.encode())
        cap.finish()
        text = out.getvalue().decode()
        self.assertEqual(text, "DB_PASSWORD=<REDACTED>\n")

    def test_a_secret_whose_name_was_cut_does_not_show_its_last_part(self):
        line = ("w " * 1500 + "PASSWORD=" + "Z" * 400 + " " + "t " * 425
                + "\n")
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=1000)
        cap.feed(line.encode())
        text = out.getvalue().decode()
        self.assertIn("characters omitted", text)
        self.assertNotIn("ZZZZZ", text)
        self.assertTrue(text.endswith("t t t \n"))

    def test_a_long_line_of_plain_text_keeps_both_ends_when_not_scrubbed(self):
        line = "a" * 3000 + "b" * 3000 + "\n"
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=1000,
                         scrub=False)
        cap.feed(line.encode())
        text = out.getvalue().decode()
        self.assertTrue(text.startswith("a" * 1000 + " ... 4000 characters"))
        self.assertTrue(text.endswith("b" * 1000 + "\n"))

    def test_the_cut_mark_cannot_be_forged_by_the_output(self):
        text, _ = self.capture(["a\ue000999\ue000b\n".encode()])
        self.assertEqual(text, "a999b\n")

    def test_raw_keeps_escape_codes_and_carriage_returns(self):
        data = b"\x1b[31mred\x1b[0m\r\n10%\r50%\r100%\n"
        text, _ = self.capture([data], scrub=False, clean=False)
        self.assertEqual(text, data.decode())

    def test_unredacted_still_cleans_the_output(self):
        text, _ = self.capture(
            [b"\x1b[31mpassword=hunter22\x1b[0m\n10%\r50%\n"], scrub=False)
        self.assertEqual(text, "password=hunter22\n50%\n")

    def test_raw_still_scrubs_and_a_found_secret_loses_its_colour(self):
        data = (b"\x1b[32mall good\x1b[0m\n"
                b"\x1b[1mpassword\x1b[0m= hunter22\n")
        text, _ = self.capture([data], clean=False)
        lines = text.splitlines()
        self.assertEqual(lines[0], "\x1b[32mall good\x1b[0m")
        self.assertNotIn("hunter22", text)
        self.assertEqual(lines[1], "password= <REDACTED>")

    def test_raw_checks_the_updates_that_cleaning_would_drop(self):
        text, _ = self.capture([b"password=hunter22\rcompleted\n"],
                               clean=False)
        self.assertEqual(text, "completed\n")

    def test_raw_checks_the_inside_of_escape_sequences(self):
        link = (b"\x1b]8;;https://user:hunter22@example.com/\x1b\\link"
                b"\x1b]8;;\x1b\\\n")
        text, _ = self.capture([link], clean=False)
        self.assertEqual(text, "link\n")

    def test_raw_keeps_a_link_and_progress_that_hold_no_secret(self):
        data = (b"\x1b]8;;https://example.com/\x1b\\link\x1b]8;;\x1b\\\n"
                b"10%\r50%\r100%\n")
        text, _ = self.capture([data], clean=False)
        self.assertEqual(text, data.decode())

    def test_views_of_a_line(self):
        self.assertEqual(ac.views_of("a\rb\rc"), ["a", "b", "c"])
        self.assertEqual(ac.views_of("\x1b]0;title\x07text"),
                         ["0;title", "text"])
        self.assertEqual(ac.views_of("plain line"), ["plain line"])
        self.assertEqual(ac.views_of("crlf line\r"), ["crlf line"])
        self.assertEqual(ac.views_of("pass\x07word=x\rdone"),
                         ["password=x", "done"])

    def test_raw_checks_the_dropped_updates_cleaned_of_control_codes(self):
        text, _ = self.capture([b"pass\x07word=hunter22\rcompleted\n"],
                               clean=False)
        self.assertEqual(text, "completed\n")

    def test_a_private_key_that_begins_in_a_dropped_update_is_still_dropped(
            self):
        begin = "-----BEGIN " + "PRIVATE KEY-----"
        end = "-----END " + "PRIVATE KEY-----"
        data = ("%s\rcompleted\nMIIEvQIBADANBgkq\nSECRETBODY\n%s\nafter\n"
                % (begin, end)).encode()
        # The overwritten BEGIN line is shown as a marker only with --raw,
        # which keeps overwritten text; either way the key body is gone.
        for options, expected in (
                ({}, "after\n"),
                ({"clean": False}, "<PRIVATE KEY REDACTED>\nafter\n")):
            with self.subTest(options=options):
                text, _ = self.capture([data], **options)
                self.assertEqual(text, expected)
                self.assertNotIn("SECRETBODY", text)

    def test_a_private_key_begun_inside_an_escape_sequence_is_dropped(self):
        begin = "-----BEGIN " + "PRIVATE KEY-----"
        end = "-----END " + "PRIVATE KEY-----"
        data = ("\x1b]0;%s\x07shown\rcompleted\nSECRETBODY\n%s\nafter\n"
                % (begin, end)).encode()
        for options in ({}, {"clean": False}):
            with self.subTest(options=options):
                text, _ = self.capture([data], **options)
                self.assertNotIn("SECRETBODY", text)
                self.assertTrue(text.endswith("after\n"))

    def test_a_long_run_of_every_kind_of_fragment_keeps_no_secret(self):
        data = (b"\x1b]8;;https://u:hunter22@example.com/\x1b\\x\x1b]8;;"
                b"\x1b\\\rpass\x07word=hunter22\rtoken: hunter22\rdone\n")
        text, _ = self.capture([data], clean=False)
        self.assertNotIn("hunter22", text)
        self.assertEqual(text, "done\n")

    def test_raw_still_drops_private_key_blocks(self):
        begin = "-----BEGIN " + "PRIVATE KEY-----"
        end = "-----END " + "PRIVATE KEY-----"
        text, _ = self.capture(
            [("\x1b[31m%s\nMIIE\n%s\x1b[0m\n" % (begin, end)).encode()],
            clean=False)
        self.assertEqual(text, "<PRIVATE KEY REDACTED>\n")

    def test_raw_keeps_an_endless_progress_line_but_bounds_it(self):
        out = io.BytesIO()
        cap = ac.Capture(out, 100000, 100000, line_chars=500, clean=False)
        for percent in range(20000):
            cap.feed(("%d%%\r" % percent).encode())
            self.assertLessEqual(len(cap.pending), 1100)
        cap.finish()
        self.assertIn("characters omitted", out.getvalue().decode())

    def test_scrubbing_can_be_turned_off(self):
        text, _ = self.capture([b"password=hunter22\n"], scrub=False)
        self.assertEqual(text, "password=hunter22\n")
        text, _ = self.capture([b"password=hunter22\n"])
        self.assertEqual(text, "password=<REDACTED>\n")


#------------------------------------------------------------------------------
# The command
#------------------------------------------------------------------------------
class ScriptTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="agent-capture-test.")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.home = os.path.join(self.tmp, "home")
        self.work = os.path.join(self.tmp, "work")
        self.cap = os.path.join(self.tmp, "cap")
        os.makedirs(self.home)
        os.makedirs(self.work)

    def env(self, **extra):
        env = {"PATH": os.environ["PATH"], "HOME": self.home,
               "AGENT_CAPTURE_DIR": self.cap}
        env.update(extra)
        return {key: value for key, value in env.items() if value is not None}

    def run_script(self, *args, stdin=b"", env=None, cwd=None, **extra):
        return subprocess.run(
            [SCRIPT, "--no-copy"] + list(args), input=stdin,
            capture_output=True, cwd=cwd or self.work,
            env=env or self.env(**extra), timeout=30)

    def files(self, directory=None):
        return sorted(os.listdir(directory or self.cap))

    def kill_pid_from(self, pidfile):
        """At the end of the test, kill the process whose pid is in the file
        (a background process that a test left running on purpose)."""
        def cleanup():
            try:
                with open(pidfile) as fh:
                    os.kill(int(fh.read().strip()), signal.SIGKILL)
            except (OSError, ValueError):
                pass
        self.addCleanup(cleanup)

    def latest(self, directory=None):
        with open(os.path.join(directory or self.cap, "latest")) as fh:
            return fh.read()


class RunTests(ScriptTestCase):
    def test_output_header_footer_and_exit_status(self):
        done = self.run_script("--", "sh", "-c", "echo out; exit 3")
        self.assertEqual(done.returncode, 3)
        text = self.latest()
        lines = text.splitlines()
        self.assertEqual(lines[0], "# agent-capture")
        found = fields(text)
        self.assertEqual(found["command"], "sh -c 'echo out; exit 3'")
        self.assertEqual(found["cwd"], os.path.realpath(self.work))
        self.assertTrue(found["host"])
        self.assertLess(lines.index(START), lines.index("out"))
        self.assertLess(lines.index("out"), lines.index(FINISHED))
        self.assertTrue(lines[lines.index(START) - 1].startswith("# host:"))
        self.assertEqual(found["exit"], "3")
        for key in ("started", "ended", "duration", "cpu"):
            self.assertIn(key, found)

    def test_the_values_line_up_in_one_column(self):
        self.run_script("--", "true")
        columns = {re.match(r"^# \w+: +", line).end()
                   for line in self.latest().splitlines()
                   if re.match(r"^# \w+: +", line)}
        self.assertEqual(len(columns), 1, columns)

    def test_the_screen_gets_the_same_lines_and_stderr_gets_the_path(self):
        done = self.run_script("--", "echo", "hello")
        out = done.stdout.decode()
        self.assertIn("hello\n", out)
        self.assertIn(FINISHED, out)
        path = done.stderr.decode().strip()
        self.assertTrue(os.path.isfile(path))
        self.assertEqual(os.path.realpath(path),
                         os.path.realpath(os.path.join(self.cap, "latest")))

    def test_stdout_and_stderr_keep_their_order(self):
        self.run_script(
            "--", "sh", "-c", "echo one; echo two >&2; echo three")
        lines = self.latest().splitlines()
        self.assertEqual(lines[lines.index("one"):][:3],
                         ["one", "two", "three"])

    def test_colour_is_left_out_of_the_file(self):
        self.run_script("--", "printf", r"\033[31mred\033[0m\n")
        self.assertIn("\nred\n", self.latest())
        self.assertNotIn("\x1b", self.latest())

    def test_a_command_in_a_pipe_sees_no_terminal(self):
        self.run_script("--", "sh", "-c", "[ -t 1 ] && echo tty || echo pipe")
        self.assertIn("\npipe\n", self.latest())

    def test_the_file_is_named_for_the_time_and_the_command(self):
        self.run_script("--", "echo", "hi")
        names = [name for name in self.files() if name != "latest"]
        self.assertEqual(len(names), 1)
        self.assertRegex(names[0], r"^\d{8}-\d{6}-echo\.log$")

    def test_a_secret_in_the_arguments_is_not_in_the_name_or_the_path(self):
        done = self.run_script("--", "echo", "password=hunter22")
        self.assertNotIn("hunter22", done.stderr.decode())
        self.assertNotIn("password", done.stderr.decode())
        self.assertFalse(
            any("hunter22" in name or "password" in name
                for name in self.files()), self.files())

    def test_two_runs_in_one_second_get_two_files(self):
        self.run_script("--", "true")
        self.run_script("--", "true")
        names = [name for name in self.files() if name != "latest"]
        self.assertEqual(len(names), 2)

    def test_latest_points_at_the_newest_file(self):
        self.run_script("--", "echo", "first")
        self.run_script("--", "echo", "second")
        self.assertIn("\nsecond\n", self.latest())

    def test_a_directory_it_creates_is_private_and_so_is_the_file(self):
        self.run_script("--", "true")
        mode = stat.S_IMODE(os.stat(self.cap).st_mode)
        self.assertEqual(mode, 0o700)
        name = [n for n in self.files() if n != "latest"][0]
        mode = stat.S_IMODE(os.stat(os.path.join(self.cap, name)).st_mode)
        self.assertEqual(mode, 0o600)

    def test_exit_statuses(self):
        self.assertEqual(self.run_script("--", "true").returncode, 0)
        self.assertEqual(
            self.run_script("--", "sh", "-c", "exit 42").returncode, 42)

    def test_a_missing_command_is_127_and_is_recorded(self):
        done = self.run_script("--", "no-such-command-here")
        self.assertEqual(done.returncode, 127)
        self.assertIn("no-such-command-here", self.latest())
        self.assertEqual(fields(self.latest())["exit"], "127")

    def test_a_command_killed_by_a_signal_reports_it(self):
        done = self.run_script("--", "sh", "-c", "kill -TERM $$")
        self.assertEqual(done.returncode, 143)
        self.assertEqual(fields(self.latest())["exit"],
                         "143 (killed by signal 15, SIGTERM)")

    def test_secrets_are_scrubbed_unless_unredacted(self):
        self.run_script("--", "echo", "password=hunter22")
        self.assertNotIn("hunter22", self.latest())
        self.assertIn("\npassword=<REDACTED>\n", self.latest())
        self.assertEqual(fields(self.latest())["command"],
                         "echo 'password=<REDACTED>'")
        self.run_script("--unredacted", "--", "echo", "password=hunter22")
        self.assertIn("\npassword=hunter22\n", self.latest())
        self.assertEqual(fields(self.latest())["command"],
                         "echo password=hunter22")

    def test_raw_keeps_colour_codes_in_the_file(self):
        self.run_script("--raw", "--", "printf", r"\033[31mred\033[0m\n")
        self.assertIn("\n\x1b[31mred\x1b[0m\n", self.latest())
        self.run_script("--", "printf", r"\033[31mred\033[0m\n")
        self.assertNotIn("\x1b", self.latest())

    def test_raw_still_scrubs_a_secret_that_colour_codes_split(self):
        # The secret comes from the environment, so it is not in the header.
        self.run_script(
            "--raw", "--", "sh", "-c",
            r'printf "\033[1mpassword\033[0m=%s\n" "$SECRET_VALUE"',
            SECRET_VALUE="hunter22")
        self.assertNotIn("hunter22", self.latest())
        self.assertIn("\npassword=<REDACTED>\n", self.latest())

    def test_raw_scrubs_a_secret_in_a_progress_update_that_was_overwritten(
            self):
        self.run_script(
            "--raw", "--", "sh", "-c",
            r'printf "password=%s\rcompleted\n" "$SECRET_VALUE"',
            SECRET_VALUE="hunter22")
        self.assertNotIn("hunter22", self.latest())
        self.assertIn("\ncompleted\n", self.latest())

    def test_an_escape_code_in_an_argument_does_not_hide_a_secret(self):
        self.run_script("--", "echo", "\x1b[1mpassword\x1b[0m=hunter22")
        self.assertNotIn("hunter22", self.latest())
        self.assertEqual(fields(self.latest())["command"],
                         "echo 'password=<REDACTED>'")

    def test_unredacted_still_removes_colour_codes(self):
        self.run_script("--unredacted", "--", "printf",
                        r"\033[31mpassword=hunter22\033[0m\n")
        self.assertIn("\npassword=hunter22\n", self.latest())
        self.assertNotIn("\x1b", self.latest())

    def test_the_header_says_which_switches_were_used(self):
        self.run_script("--", "true")
        self.assertNotIn("mode", fields(self.latest()))
        for flags, mode in ((["--unredacted"], "unredacted"),
                            (["--raw"], "raw"),
                            (["--raw", "--unredacted"], "unredacted, raw")):
            with self.subTest(flags=flags):
                self.run_script(*flags, "--", "true")
                self.assertEqual(fields(self.latest())["mode"], mode)
                lines = self.latest().splitlines()
                self.assertTrue(lines[lines.index(START) - 1]
                                .startswith("# mode:"))

    def test_a_secret_with_spaces_in_an_argument_is_redacted_whole(self):
        self.run_script("--", "env", "DB_PASSWORD=alpha omega", "true")
        shown = fields(self.latest())["command"]
        self.assertNotIn("alpha", shown)
        self.assertNotIn("omega", shown)
        self.assertEqual(shown, "env 'DB_PASSWORD=<REDACTED>' true")
        self.run_script("--unredacted", "--", "env",
                        "DB_PASSWORD=alpha omega", "true")
        self.assertIn("alpha omega", fields(self.latest())["command"])

    def test_long_output_is_cut_in_the_middle_and_still_finishes(self):
        self.run_script(
            "--", "seq", "1", "400",
            AGENT_CAPTURE_HEAD_BYTES="200", AGENT_CAPTURE_TAIL_BYTES="100")
        text = self.latest()
        self.assertIn("\n1\n", text)
        self.assertIn("\n400\n", text)
        self.assertNotIn("\n200\n", text)
        self.assertIn("bytes omitted", text)
        self.assertLess(text.index("400\n"), text.index(FINISHED))
        self.assertLess(len(text), 1500)

    def test_the_header_has_the_git_state(self):
        repo = os.path.join(self.tmp, "repo")
        os.makedirs(repo)
        git = ["git", "-c", "user.name=T", "-c", "user.email=t@example.com"]
        subprocess.run(git + ["init", "-q", "-b", "trunk"], cwd=repo,
                       check=True, env=self.env())
        subprocess.run(git + ["commit", "-q", "--allow-empty", "-m", "x"],
                       cwd=repo, check=True, env=self.env())
        self.run_script("--", "true", cwd=repo)
        self.assertRegex(fields(self.latest())["git"], r"^trunk @ [0-9a-f]+$")
        open(os.path.join(repo, "new"), "w").close()
        self.run_script("--", "true", cwd=repo)
        self.assertRegex(fields(self.latest())["git"],
                         r"^trunk @ [0-9a-f]+ \(dirty\)$")

    def test_no_git_line_outside_a_repository(self):
        self.run_script("--", "true", cwd=self.tmp)
        self.assertNotIn("git", fields(self.latest()))


class ConcurrencyTests(ScriptTestCase):
    def test_runs_at_the_same_time_all_run_and_leave_no_temporary_links(self):
        procs = [subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "--", "sh", "-c", "echo run %d" % n],
            cwd=self.work, env=self.env(), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE) for n in range(25)]
        outcomes = []
        for proc in procs:
            _, err = proc.communicate(timeout=60)
            outcomes.append((proc.returncode, err.decode()))
        self.assertEqual([code for code, _ in outcomes], [0] * 25, outcomes)
        names = self.files()
        self.assertEqual(len([n for n in names if n.endswith(".log")]), 25)
        self.assertEqual([n for n in names if n.endswith(".tmp")], [])
        self.assertTrue(os.path.isfile(os.path.join(self.cap, "latest")))

    def test_the_temporary_link_is_named_for_the_process(self):
        os.makedirs(self.cap)
        path = os.path.join(self.cap, "20200101-000000-x.log")
        open(path, "w").close()
        seen = []
        real = os.symlink
        def spy(src, dst, *args, **kwargs):
            seen.append(os.path.basename(dst))
            return real(src, dst, *args, **kwargs)
        original = ac.os.symlink
        ac.os.symlink = spy
        try:
            ac.point_latest(self.cap, path)
        finally:
            ac.os.symlink = original
        self.assertEqual(seen, ["latest.%d.tmp" % os.getpid()])


class StdinTests(ScriptTestCase):
    def test_piped_input_is_captured_and_the_status_is_zero(self):
        done = self.run_script(stdin=b"from a pipe\n")
        self.assertEqual(done.returncode, 0)
        text = self.latest()
        self.assertEqual(fields(text)["command"], "(stdin)")
        self.assertIn("\nfrom a pipe\n", text)
        self.assertEqual(fields(text)["exit"], "n/a (read from stdin)")
        self.assertIn("from a pipe", done.stdout.decode())
        names = [name for name in self.files() if name != "latest"]
        self.assertRegex(names[0], r"-stdin\.log$")

    def test_a_dash_dash_with_no_command_is_a_usage_error(self):
        done = self.run_script("--")
        self.assertEqual(done.returncode, 2)
        self.assertIn("no command after --", done.stderr.decode())
        self.assertFalse(os.path.exists(self.cap))


class QuietTests(ScriptTestCase):
    def test_quiet_prints_only_the_path_on_stderr(self):
        done = self.run_script("-q", "--", "sh", "-c", "echo noisy; exit 5")
        self.assertEqual(done.returncode, 5)
        self.assertEqual(done.stdout, b"")
        path = done.stderr.decode().strip()
        self.assertEqual(path.count("\n"), 0)
        with open(path) as fh:
            self.assertIn("\nnoisy\n", fh.read())


#------------------------------------------------------------------------------
# Where the file goes
#------------------------------------------------------------------------------
class PlaceTests(ScriptTestCase):
    def place(self, *args, **extra):
        done = self.run_script(*args, "--", "true", **extra)
        return os.path.dirname(done.stderr.decode().strip())

    def test_the_default_is_under_the_home_directory(self):
        where = self.place(AGENT_CAPTURE_DIR=None)
        self.assertEqual(where, os.path.join(
            self.home, ".local", "state", "agent-capture"))

    def test_xdg_state_home_comes_before_the_default(self):
        xdg = os.path.join(self.tmp, "xdg")
        where = self.place(AGENT_CAPTURE_DIR=None, XDG_STATE_HOME=xdg)
        self.assertEqual(where, os.path.join(xdg, "agent-capture"))

    def test_the_environment_variable_is_the_directory_itself(self):
        self.assertEqual(self.place(), self.cap)

    def test_the_dir_option_beats_the_environment(self):
        other = os.path.join(self.tmp, "other")
        self.assertEqual(self.place("--dir", other), other)
        self.assertTrue(os.path.islink(os.path.join(other, "latest")))

    def test_a_relative_dir_is_relative_to_where_it_runs(self):
        self.assertEqual(self.place("--dir", "rel"),
                         os.path.join(os.path.realpath(self.work), "rel"))


class FileArgumentTests(ScriptTestCase):
    def test_a_relative_file_and_its_missing_parents(self):
        self.run_script("sub/deeper/out.log", "--", "echo", "hi")
        path = os.path.join(self.work, "sub", "deeper", "out.log")
        with open(path) as fh:
            self.assertIn("\nhi\n", fh.read())
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_an_absolute_file_ignores_every_directory_setting(self):
        path = os.path.join(self.tmp, "elsewhere.log")
        done = self.run_script(
            "--dir", os.path.join(self.tmp, "d"), path, "--", "true")
        self.assertEqual(done.stderr.decode().strip(), path)
        self.assertTrue(os.path.isfile(path))
        self.assertFalse(os.path.exists(self.cap))
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "d")))

    def test_an_earlier_capture_is_overwritten(self):
        path = os.path.join(self.work, "out.log")
        self.run_script("out.log", "--", "echo", "first")
        self.run_script("out.log", "--", "echo", "second")
        with open(path) as fh:
            text = fh.read()
        self.assertIn("\nsecond\n", text)
        self.assertNotIn("first\n", text.replace("echo first", ""))

    def test_a_file_that_is_not_a_capture_is_refused(self):
        path = os.path.join(self.work, "main.py")
        with open(path, "w") as fh:
            fh.write("print('mine')\n")
        done = self.run_script("main.py", "--", "echo", "x")
        self.assertEqual(done.returncode, 1)
        self.assertIn("not an earlier capture", done.stderr.decode())
        with open(path) as fh:
            self.assertEqual(fh.read(), "print('mine')\n")

    def test_force_overwrites_a_file_that_is_not_a_capture(self):
        path = os.path.join(self.work, "main.py")
        with open(path, "w") as fh:
            fh.write("print('mine')\n")
        done = self.run_script("--force", "main.py", "--", "echo", "x")
        self.assertEqual(done.returncode, 0)
        with open(path) as fh:
            self.assertTrue(fh.read().startswith("# agent-capture\n"))

    def test_an_overwritten_file_becomes_private(self):
        path = os.path.join(self.work, "out.log")
        self.run_script("out.log", "--", "true")
        os.chmod(path, 0o644)
        self.run_script("out.log", "--", "true")
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_force_makes_an_ordinary_file_private_too(self):
        path = os.path.join(self.work, "plain.txt")
        with open(path, "w") as fh:
            fh.write("data\n")
        os.chmod(path, 0o644)
        self.run_script("--force", "plain.txt", "--", "true")
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_a_directory_is_refused(self):
        done = self.run_script(self.work, "--", "true")
        self.assertEqual(done.returncode, 1)
        self.assertIn("is a directory", done.stderr.decode())

    def test_stdin_can_go_to_a_file_too(self):
        self.run_script("in.log", stdin=b"piped\n")
        with open(os.path.join(self.work, "in.log")) as fh:
            self.assertIn("\npiped\n", fh.read())

    def test_two_words_before_the_dashes_are_a_usage_error(self):
        done = self.run_script("make", "test")
        self.assertEqual(done.returncode, 2)


class PruneTests(ScriptTestCase):
    def age(self, name, days):
        path = os.path.join(self.cap, name)
        old = time.time() - days * 86400
        os.utime(path, (old, old))

    def put(self, name, text, days):
        with open(os.path.join(self.cap, name), "w") as fh:
            fh.write(text)
        self.age(name, days)

    def seed(self):
        os.makedirs(self.cap)
        self.put("20200101-000000-old.log", "# agent-capture\nold\n", 30)
        self.put("20200101-000000-backup.log", "somebody's log\n", 30)
        self.put("notes.txt", "x", 30)
        self.put("20200101-000000-old.txt", "# agent-capture\n", 30)

    def test_old_captures_are_removed_and_nothing_else(self):
        self.seed()
        self.run_script("--", "true")
        names = self.files()
        self.assertNotIn("20200101-000000-old.log", names)
        self.assertIn("notes.txt", names)
        self.assertIn("20200101-000000-old.txt", names)

    def test_a_log_with_a_timestamp_name_that_is_not_ours_is_kept(self):
        self.seed()
        self.run_script("--", "true")
        self.assertIn("20200101-000000-backup.log", self.files())

    def test_a_capture_that_was_cut_short_before_its_header_is_pruned(self):
        os.makedirs(self.cap)
        self.put("20200101-000000-early.log",
                 "# agent-capture\n# ---- agent-capture: finished ----\n", 30)
        self.run_script("--", "true")
        self.assertNotIn("20200101-000000-early.log", self.files())

    def test_recent_captures_are_kept(self):
        self.seed()
        self.put("20200101-000000-new.log", "# agent-capture\n", 1)
        self.run_script("--", "true")
        self.assertIn("20200101-000000-new.log", self.files())

    def test_nothing_is_pruned_in_a_dir_given_with_dir(self):
        self.seed()
        self.run_script("--dir", self.cap, "--", "true")
        self.assertIn("20200101-000000-old.log", self.files())

    def test_nothing_is_pruned_when_a_file_is_named(self):
        self.seed()
        self.run_script("out.log", "--", "true")
        self.assertIn("20200101-000000-old.log", self.files())

    def test_a_file_that_vanishes_during_pruning_is_not_an_error(self):
        self.seed()
        real_remove = os.remove

        def vanish(path, *args, **kwargs):
            real_remove(path, *args, **kwargs)
            raise FileNotFoundError(path)  # another run got there first
        original = ac.os.remove
        ac.os.remove = vanish
        try:
            ac.prune(self.cap)
        finally:
            ac.os.remove = original
        self.assertNotIn("20200101-000000-old.log", self.files())

    def test_a_file_that_cannot_be_removed_is_not_an_error(self):
        self.seed()

        def refuse(path, *args, **kwargs):
            raise PermissionError(path)
        original = ac.os.remove
        ac.os.remove = refuse
        try:
            ac.prune(self.cap)
        finally:
            ac.os.remove = original
        self.assertIn("20200101-000000-old.log", self.files())


class BackgroundTests(ScriptTestCase):
    """A background process that holds the output open."""

    def test_the_pipe_mode_stops_reading_when_the_command_has_ended(self):
        pidfile = os.path.join(self.tmp, "bg.pid")
        self.kill_pid_from(pidfile)
        began = time.time()
        done = self.run_script(
            "--", "sh", "-c", "sleep 20 & echo $! > %s; echo main-done"
            % pidfile, AGENT_CAPTURE_LINGER_SECS="0.3")
        self.assertLess(time.time() - began, 10)
        self.assertEqual(done.returncode, 0)
        text = self.latest()
        self.assertIn("\nmain-done\n", text)
        self.assertIn("background", fields(text)["note"])

    def test_a_chatty_background_process_does_not_keep_it_either(self):
        pidfile = os.path.join(self.tmp, "chatty.pid")
        self.kill_pid_from(pidfile)
        began = time.time()
        self.run_script(
            "--", "sh", "-c",
            "(while :; do echo tick; sleep 0.05; done) & echo $! > %s; "
            "echo main-done" % pidfile, AGENT_CAPTURE_LINGER_SECS="0.3")
        self.assertLess(time.time() - began, 10)
        self.assertIn("note", fields(self.latest()))

    def test_a_command_that_ends_normally_has_no_note(self):
        self.run_script("--", "echo", "hi")
        self.assertNotIn("note", fields(self.latest()))

    def test_a_signal_still_ends_the_capture_when_the_shell_dies(self):
        # The case from the review: SIGTERM kills the shell, the sleeper
        # keeps the output pipe open.
        pidfile = os.path.join(self.tmp, "bgsig.pid")
        self.kill_pid_from(pidfile)
        path = os.path.join(self.work, "bgsig.log")
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "bgsig.log", "--", "sh", "-c",
             "sleep 60 & echo $! > %s; echo ready; wait" % pidfile],
            cwd=self.work, env=self.env(AGENT_CAPTURE_LINGER_SECS="0.3"),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True)
        self.addCleanup(lambda: proc.poll() is None
                        and os.killpg(proc.pid, signal.SIGKILL))
        deadline = time.time() + 10
        while time.time() < deadline:
            if os.path.exists(path):
                with open(path) as fh:
                    if "\nready\n" in fh.read():
                        break
            time.sleep(0.05)
        os.kill(proc.pid, signal.SIGTERM)
        proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 143)
        with open(path) as fh:
            text = fh.read()
        self.assertIn(FINISHED, text)
        self.assertEqual(fields(text)["exit"],
                         "143 (killed by signal 15, SIGTERM)")
        self.assertIn("note", fields(text))


class FooterAlwaysTests(ScriptTestCase):
    def call_main(self, path, failure):
        err = io.StringIO()
        with mock.patch.object(ac, "run_pipe", side_effect=failure), \
                mock.patch.object(ac, "run_pty", side_effect=failure), \
                contextlib.redirect_stderr(err):
            code = ac.main(["--no-copy", "-q", path, "--", "true"])
        with open(path) as fh:
            return code, fh.read(), err.getvalue()

    def test_an_error_of_ours_still_closes_the_file(self):
        path = os.path.join(self.work, "boom.log")
        code, text, err = self.call_main(path, RuntimeError("boom"))
        self.assertEqual(code, 1)
        self.assertIn(FINISHED, text)
        self.assertEqual(fields(text)["exit"],
                         "n/a (agent-capture failed: boom)")
        self.assertIn("error: boom", err)

    def test_a_signal_while_the_footer_is_written_does_not_stop_it(self):
        path = os.path.join(self.work, "late.log")
        before = signal.getsignal(signal.SIGTERM)
        real_finish = ac.Capture.finish

        def finish(capture):
            os.kill(os.getpid(), signal.SIGTERM)  # noted, not acted on
            return real_finish(capture)
        with mock.patch.object(ac.Capture, "finish", finish), \
                mock.patch.object(ac, "run_pipe",
                                  return_value=(0, 0, False)), \
                mock.patch.object(ac, "run_pty",
                                  return_value=(0, 0, False)), \
                contextlib.redirect_stderr(io.StringIO()):
            code = ac.main(["--no-copy", "-q", path, "--", "true"])
        self.assertEqual(code, 0)
        with open(path) as fh:
            self.assertIn(FINISHED, fh.read())
        self.assertEqual(signal.getsignal(signal.SIGTERM), before)

    def test_a_signal_while_the_header_is_made_is_recorded(self):
        stubs = os.path.join(self.tmp, "stubs")
        os.makedirs(stubs)
        mark = os.path.join(self.tmp, "git-started")
        with open(os.path.join(stubs, "git"), "w") as fh:
            fh.write("#!/bin/sh\necho started >> %s\nsleep 30\n" % mark)
        os.chmod(os.path.join(stubs, "git"), 0o755)
        path = os.path.join(self.work, "early.log")
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "early.log", "--", "true"],
            cwd=self.work,
            env=self.env(PATH=stubs + os.pathsep + os.environ["PATH"]),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True)
        self.addCleanup(lambda: proc.poll() is None
                        and os.killpg(proc.pid, signal.SIGKILL))
        deadline = time.time() + 10
        while time.time() < deadline and not os.path.exists(mark):
            time.sleep(0.05)
        self.assertTrue(os.path.exists(mark), "git never started")
        os.kill(proc.pid, signal.SIGTERM)  # while git gathers the state
        proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 143)
        with open(path) as fh:
            text = fh.read()
        self.assertIn(FINISHED, text)
        self.assertTrue(text.startswith("# agent-capture\n"))
        self.assertEqual(fields(text)["exit"],
                         "143 (interrupted by signal 15, SIGTERM)")
        # It is still one of ours: the same FILE can be used again.
        again = self.run_script("early.log", "--", "true")
        self.assertEqual(again.returncode, 0, again.stderr)

    def test_an_interrupt_outside_a_run_still_closes_the_file(self):
        path = os.path.join(self.work, "int.log")
        code, text, _ = self.call_main(path, KeyboardInterrupt())
        self.assertEqual(code, 130)
        self.assertIn(FINISHED, text)
        self.assertEqual(fields(text)["exit"],
                         "130 (interrupted by signal 2, SIGINT)")


class SignalTests(ScriptTestCase):
    """Signals sent to agent-capture while it runs a command on a pipe."""

    def start(self, name, script, stdin=None):
        path = os.path.join(self.work, name)
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", name] +
            (["--", "sh", "-c", script] if script else []),
            cwd=self.work, env=self.env(), stdin=stdin,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True)
        self.addCleanup(self.reap, proc)
        return proc, path

    def reap(self, proc):
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGKILL)
        proc.communicate()

    def wait_for(self, path, text, timeout=10):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if os.path.exists(path):
                with open(path) as fh:
                    if text in fh.read():
                        return
            time.sleep(0.05)
        self.fail("%r never appeared in %s" % (text, path))

    def read(self, path):
        with open(path) as fh:
            return fh.read()

    def test_term_hup_and_quit_are_passed_on_and_the_run_is_recorded(self):
        script = ('trap "echo got-signal; exit 3" TERM HUP QUIT; echo ready; '
                  'while :; do sleep 0.05; done')
        for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT):
            with self.subTest(signal=number.name):
                proc, path = self.start("s-%d.log" % number, script)
                self.wait_for(path, "\nready\n")
                os.kill(proc.pid, number)  # to agent-capture alone
                proc.communicate(timeout=30)
                self.assertEqual(proc.returncode, 3)
                text = self.read(path)
                self.assertIn("\ngot-signal\n", text)
                self.assertEqual(fields(text)["exit"], "3")

    def test_a_second_ctrl_c_asks_a_command_that_ignores_it_to_stop(self):
        proc, path = self.start(
            "two.log", 'trap "" INT; echo ready; while :; do sleep 0.05; done')
        self.wait_for(path, "\nready\n")
        os.killpg(proc.pid, signal.SIGINT)
        time.sleep(0.3)
        self.assertIsNone(proc.poll())  # one Ctrl-C is the command's to take
        os.killpg(proc.pid, signal.SIGINT)
        proc.communicate(timeout=30)
        self.assertEqual(proc.returncode, 143)
        self.assertEqual(fields(self.read(path))["exit"],
                         "143 (killed by signal 15, SIGTERM)")

    def test_a_third_ctrl_c_kills_a_command_that_ignores_term_too(self):
        proc, path = self.start(
            "three.log",
            'trap "" INT TERM; echo ready; while :; do sleep 0.05; done')
        self.wait_for(path, "\nready\n")
        for _ in range(3):
            os.killpg(proc.pid, signal.SIGINT)
            time.sleep(0.2)
        proc.communicate(timeout=30)
        self.assertEqual(proc.returncode, 137)
        self.assertEqual(fields(self.read(path))["exit"],
                         "137 (killed by signal 9, SIGKILL)")

    def test_a_repeated_term_kills_a_command_that_ignores_it(self):
        proc, path = self.start(
            "term2.log",
            'trap "" TERM; echo ready; while :; do sleep 0.05; done')
        self.wait_for(path, "\nready\n")
        os.kill(proc.pid, signal.SIGTERM)
        time.sleep(0.3)
        self.assertIsNone(proc.poll())
        os.kill(proc.pid, signal.SIGTERM)
        proc.communicate(timeout=30)
        self.assertEqual(proc.returncode, 137)

    def test_reading_stdin_an_interrupt_ends_the_read_and_is_recorded(self):
        for number, code in ((signal.SIGINT, 130), (signal.SIGTERM, 143)):
            with self.subTest(signal=number.name):
                proc, path = self.start("in-%d.log" % number, None,
                                        stdin=subprocess.PIPE)
                proc.stdin.write(b"some input\n")
                proc.stdin.flush()
                self.wait_for(path, "\nsome input\n")
                os.kill(proc.pid, number)
                proc.communicate(timeout=30)
                self.assertEqual(proc.returncode, code)
                text = self.read(path)
                self.assertIn(FINISHED, text)
                self.assertEqual(
                    fields(text)["exit"],
                    "%d (interrupted by signal %d, %s)" % (
                        code, number, number.name))


class InterruptTests(ScriptTestCase):
    def test_ctrl_c_goes_to_the_command_and_its_cleanup_is_captured(self):
        script = ('trap "echo cleaning up; exit 130" INT; echo ready; '
                  'while :; do sleep 0.05; done')
        path = os.path.join(self.work, "int.log")
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "int.log", "--", "sh", "-c", script],
            cwd=self.work, env=self.env(), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, start_new_session=True)
        try:
            deadline = time.time() + 10
            seen = ""
            while time.time() < deadline and "\nready\n" not in seen:
                time.sleep(0.05)
                if os.path.exists(path):
                    with open(path) as fh:
                        seen = fh.read()
            self.assertIn("\nready\n", seen)
            os.killpg(proc.pid, signal.SIGINT)  # what Ctrl-C does
            proc.communicate(timeout=30)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
        self.assertEqual(proc.returncode, 130)
        with open(path) as fh:
            text = fh.read()
        self.assertIn("\ncleaning up\n", text)
        self.assertEqual(fields(text)["exit"], "130")
        self.assertIn(FINISHED, text)

    def test_a_command_that_prints_a_lot_after_the_interrupt_does_not_block(
            self):
        script = ('trap "seq 1 200000; exit 7" INT; echo ready; '
                  'while :; do sleep 0.05; done')
        path = os.path.join(self.work, "flood.log")
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "flood.log", "--", "sh", "-c",
             script], cwd=self.work, env=self.env(), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, start_new_session=True)
        try:
            deadline = time.time() + 10
            seen = ""
            while time.time() < deadline and "\nready\n" not in seen:
                time.sleep(0.05)
                if os.path.exists(path):
                    with open(path) as fh:
                        seen = fh.read()
            os.killpg(proc.pid, signal.SIGINT)
            proc.communicate(timeout=60)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
        self.assertEqual(proc.returncode, 7)
        with open(path) as fh:
            self.assertIn("\n200000\n", fh.read())


class FollowTests(ScriptTestCase):
    def test_the_file_grows_while_the_command_runs(self):
        path = os.path.join(self.work, "live.log")
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy", "-q", "live.log", "--", "sh", "-c",
             "echo first; sleep 3; echo second"],
            cwd=self.work, env=self.env(), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE)
        try:
            deadline = time.time() + 2.5
            seen = ""
            while time.time() < deadline and "\nfirst\n" not in seen:
                time.sleep(0.05)
                if os.path.exists(path):
                    with open(path) as fh:
                        seen = fh.read()
            self.assertTrue(seen.startswith("# agent-capture\n"))
            self.assertIn("\nfirst\n", seen)
            self.assertNotIn("\nsecond\n", seen)
            self.assertNotIn(FINISHED, seen)
            self.assertIsNone(proc.poll())
        finally:
            proc.communicate(timeout=30)
        with open(path) as fh:
            final = fh.read()
        self.assertIn("\nsecond\n", final)
        self.assertIn(FINISHED, final)


#------------------------------------------------------------------------------
# A terminal
#------------------------------------------------------------------------------
class PtyTests(ScriptTestCase):
    def run_in_pty(self, *args, typed=None, stdin_tty=False,
                   stdin_data=None, wait_for=None, send=None, **extra):
        """Run with stdout (and maybe stdin) on a pseudo-terminal.  Returns
        (status, what the terminal showed).  `typed` (bytes to the terminal)
        and `send` (a signal number, sent to agent-capture alone) happen once
        `wait_for` has been shown (carriage returns ignored), or at once
        without it.  Match a whole output line: the header shown first holds
        the command line, and so the words in it."""
        master, slave = pty.openpty()
        proc = subprocess.Popen(
            [SCRIPT, "--no-copy"] + list(args), cwd=self.work,
            env=self.env(**extra), stdout=slave, stderr=slave,
            stdin=(subprocess.PIPE if stdin_data is not None else
                   slave if stdin_tty else subprocess.DEVNULL))
        os.close(slave)
        if stdin_data is not None:
            proc.stdin.write(stdin_data)
            proc.stdin.close()
        shown = b""
        deadline = time.time() + 30
        acted = typed is None and send is None
        try:
            while time.time() < deadline:
                ready, _, _ = select.select([master], [], [], 0.2)
                if master in ready:
                    try:
                        data = os.read(master, 65536)
                    except OSError:
                        break
                    if not data:
                        break
                    shown += data
                elif proc.poll() is not None:
                    break
                if not acted and (
                        wait_for is None
                        or wait_for in shown.decode(
                            errors="replace").replace("\r", "")):
                    time.sleep(0.3)  # let the command settle in
                    if typed is not None:
                        os.write(master, typed)
                    if send is not None:
                        os.kill(proc.pid, send)
                    acted = True
            status = proc.wait(timeout=20)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            os.close(master)
        return status, shown.decode(errors="replace")

    def test_the_command_keeps_its_colour_on_screen_but_not_in_the_file(self):
        script = ('if [ -t 1 ]; then printf "\\033[31mred\\033[0m\\n"; '
                  'else echo plain; fi')
        status, shown = self.run_in_pty("--", "sh", "-c", script)
        self.assertEqual(status, 0)
        self.assertIn("\x1b[31mred", shown)
        self.assertIn("\nred\n", self.latest())
        self.assertNotIn("\x1b", self.latest())

    def test_the_header_and_footer_are_coloured_on_screen_only(self):
        _, shown = self.run_in_pty("--", "true")
        self.assertIn("\x1b[36m# agent-capture", shown)
        self.assertIn("\x1b[36m" + START, shown)
        self.assertIn("\x1b[36m" + FINISHED, shown)
        self.assertNotIn("\x1b", self.latest())

    def test_the_footer_is_cyan_whatever_the_exit_status(self):
        status, shown = self.run_in_pty("--", "sh", "-c", "exit 4")
        self.assertEqual(status, 4)
        self.assertIn("\x1b[36m" + FINISHED, shown)

    def test_keys_are_cyan_and_values_green_and_they_line_up(self):
        _, shown = self.run_in_pty("--", "true")
        self.assertRegex(
            shown, "\x1b\\[36m# command: +\x1b\\[0m\x1b\\[32mtrue\x1b\\[0m")
        self.assertRegex(
            shown, "\x1b\\[36m# exit: +\x1b\\[0m\x1b\\[32m0\x1b\\[0m")
        columns = {len(re.sub(r"\x1b\[[0-9;]*m", "", m.group(0)))
                   for m in re.finditer(
                       r"\x1b\[36m# \w+: +\x1b\[0m", shown)}
        self.assertEqual(len(columns), 1, columns)

    def test_no_colour_when_no_color_is_set(self):
        _, shown = self.run_in_pty("--", "true", NO_COLOR="1")
        self.assertNotIn("\x1b[36m", shown)
        self.assertIn("# agent-capture", shown)

    def test_the_path_is_the_last_thing_shown(self):
        _, shown = self.run_in_pty("--", "echo", "hi")
        last = shown.strip().splitlines()[-1].strip()
        self.assertTrue(last.startswith(self.cap), last)
        self.assertTrue(last.endswith("-echo.log"), last)

    def test_piped_input_reaches_the_command_under_a_terminal(self):
        status, _ = self.run_in_pty("--", "cat", stdin_data=b"hello\n")
        self.assertEqual(status, 0)
        self.assertIn("\nhello\n", self.latest())

    def test_input_from_dev_null_gives_the_command_an_end_of_file(self):
        status, _ = self.run_in_pty(
            "--", "sh", "-c", "read x || echo no-input")
        self.assertEqual(status, 0)
        self.assertIn("\nno-input\n", self.latest())

    def test_ctrl_c_typed_at_the_terminal_reaches_the_command(self):
        status, _ = self.run_in_pty(
            "--", "sh", "-c",
            'trap "echo cleaned; exit 130" INT; echo ready; '
            'while :; do sleep 0.05; done',
            typed=b"\x03", stdin_tty=True, wait_for="\nready\n")
        self.assertEqual(status, 130)
        # The terminal echoes the typed Ctrl-C as ^C.
        self.assertRegex(self.latest(), r"\n(\^C)?cleaned\n")

    def test_two_ctrl_c_in_a_row_stop_a_command_that_ignores_them(self):
        status, _ = self.run_in_pty(
            "--", "sh", "-c",
            'trap "" INT; echo ready; while :; do sleep 0.05; done',
            typed=b"\x03\x03", stdin_tty=True, wait_for="\nready\n")
        self.assertEqual(status, 143)
        self.assertIn("killed by signal 15", self.latest())

    def test_an_interrupt_from_outside_goes_to_the_command(self):
        status, _ = self.run_in_pty(
            "--", "sh", "-c",
            'trap "echo cleaned; exit 130" INT; echo ready; '
            'while :; do sleep 0.05; done',
            send=signal.SIGINT, wait_for="\nready\n")
        self.assertEqual(status, 130)
        self.assertIn("\ncleaned\n", self.latest())

    def test_term_and_quit_are_passed_on_under_a_terminal_too(self):
        for number in (signal.SIGTERM, signal.SIGQUIT):
            with self.subTest(signal=number.name):
                status, _ = self.run_in_pty(
                    "--", "sh", "-c",
                    'trap "echo got; exit 4" TERM QUIT; echo ready; '
                    'while :; do sleep 0.05; done',
                    send=number, wait_for="\nready\n")
                self.assertEqual(status, 4)
                self.assertIn("\ngot\n", self.latest())

    def test_a_signal_reaches_the_whole_process_group_of_the_command(self):
        # HUP is ignored (and so inherited by the sleeper), because the
        # terminal's hang-up would otherwise kill it when the shell dies.
        pidfile = os.path.join(self.tmp, "sleeper.pid")
        began = time.time()
        status, _ = self.run_in_pty(
            "--", "sh", "-c",
            'trap "" HUP; sleep 40 & echo $! > %s; echo ready; wait' % pidfile,
            send=signal.SIGTERM, wait_for="\nready\n")
        # Without the group signal the sleeper would keep the terminal open
        # and agent-capture would wait for it.
        self.assertLess(time.time() - began, 15)
        self.assertEqual(status, 143)
        with open(pidfile) as fh:
            sleeper = int(fh.read())
        for _ in range(50):
            try:
                os.kill(sleeper, 0)
            except ProcessLookupError:
                break
            time.sleep(0.1)
        else:
            os.kill(sleeper, signal.SIGKILL)
            self.fail("the sleeper outlived agent-capture")

    def test_the_terminal_mode_stops_reading_when_the_command_has_ended(self):
        pidfile = os.path.join(self.tmp, "ptybg.pid")
        self.kill_pid_from(pidfile)
        began = time.time()
        status, _ = self.run_in_pty(
            "--", "sh", "-c",
            'trap "" HUP; sleep 20 & echo $! > %s; echo main-done' % pidfile,
            AGENT_CAPTURE_LINGER_SECS="0.3")
        self.assertLess(time.time() - began, 10)
        self.assertEqual(status, 0)
        self.assertIn("\nmain-done\n", self.latest())
        self.assertIn("note", fields(self.latest()))

    def test_keystrokes_reach_the_command(self):
        status, _ = self.run_in_pty(
            "--", "sh", "-c", 'read answer; echo "got:$answer"',
            typed=b"hello\n", stdin_tty=True)
        self.assertEqual(status, 0)
        self.assertIn("got:hello", self.latest())

    def test_without_a_command_and_with_a_terminal_for_stdin_it_is_an_error(
            self):
        status, shown = self.run_in_pty(stdin_tty=True)
        self.assertEqual(status, 2)
        self.assertIn("stdin is a terminal", shown)

    def test_a_missing_command_is_127_under_a_terminal_too(self):
        status, _ = self.run_in_pty("--", "no-such-command-here")
        self.assertEqual(status, 127)
        self.assertEqual(fields(self.latest())["exit"], "127")


if __name__ == "__main__":
    unittest.main()
