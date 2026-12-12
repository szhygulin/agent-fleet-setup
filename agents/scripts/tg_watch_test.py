"""Offline tests for tg_watch.py (stdlib only; telethon and dotenv are not needed).

    python3 -I tg_watch_test.py             run the suite
    python3 -I tg_watch_test.py --selftest  patch is_addressed to always True and require case 1 to go red
"""
import asyncio, contextlib, datetime, io, os, sys, tempfile, types, unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I drops the script dir
import tg_watch as w

SEAT = "Alpha DEV"


def check_other_seat_not_woken():
    """Case 1: a message naming another seat must not wake this one."""
    assert not w.is_addressed("For Beta DEV2: please check", SEAT, [], False), "woke on another seat's message"


class Addressing(unittest.TestCase):
    def test_1_other_seat_does_not_wake(self):
        check_other_seat_not_woken()

    def test_2_own_name_wakes_any_case_and_line_break(self):
        for t in ["For Alpha DEV: go", "for alpha dev: go", "FOR ALPHA DEV go", "Alpha\nDEV, status?", "ping Alpha \t DEV."]:
            self.assertTrue(w.is_addressed(t, SEAT, [], False), t)

    def test_3_no_substring_match(self):
        for t in ["DEVNET is down", "Alpha DEV-B: go", "undev work", "xDEV"]:
            self.assertFalse(w.is_addressed(t, "DEV", [], False), t)
        self.assertFalse(w.is_addressed("Alpha DEVNET", SEAT, [], False))
        # "Alpha DEV B" is not a boundary problem: "Alpha DEV" is followed by a space, so it matches.
        # Seats whose names are prefixes of others' ("Alpha DEV" vs "Alpha DEV B") should use aliases or full names.
        self.assertTrue(w.is_addressed("Alpha DEV B: go", SEAT, [], False))

    def test_4_broadcasts(self):
        for t in ["every seat: stop", "All Seats stop", "hello everyone", "Every agent, stop", "ALL AGENTS"]:
            self.assertTrue(w.is_addressed(t, SEAT, [], False), t)
        for t in ["every orchestrator: report", "all orchestrators report", "host orchestrators please", "each orchestrator: ack"]:
            self.assertFalse(w.is_addressed(t, SEAT, [], False), t)
            self.assertTrue(w.is_addressed(t, SEAT, [], True), t)

    def test_4b_pm_alias(self):
        # The old keyword pm= stays an alias of orchestrator= for one release.
        self.assertTrue(w.is_addressed("every orchestrator: report", SEAT, [], pm=True))
        self.assertFalse(w.is_addressed("every orchestrator: report", SEAT, [], pm=False))

    def test_5_is_own(self):
        for t in ["[Alpha DEV] applied", "  [alpha dev, session 1] applied", "[Alpha DEV, session 1] done"]:
            self.assertTrue(w.is_own(t, SEAT, []), t)
        # Only the bracket label marks a seat's own post. "NAME:" and "NAME |" are how others address it.
        for t in ["Alpha DEV: done", "Alpha DEV | applied", "Alpha DEV: please do X", "For Alpha DEV: please do it",
                  "[ORCH, session x] For Alpha DEV: go", "Beta DEV2: done", "applied by Alpha DEV"]:
            self.assertFalse(w.is_own(t, SEAT, []), t)
        self.assertFalse(w.is_own("Alpha DEV B: please take #103", "Alpha DEV B", []))
        self.assertFalse(w.is_own("ORCH: need the owner go", "ORCH", []))
        self.assertTrue(w.is_own("[ADV] done", SEAT, ["ADV"]))

    def test_6_alias_wakes(self):
        self.assertTrue(w.is_addressed("For ADV: go", SEAT, ["ADV"], False))
        self.assertFalse(w.is_addressed("For ADX: go", SEAT, ["ADV"], False))

    def test_7_only_the_head_wakes(self):
        wake = ["[ORCH, session x] For Alpha DEV: go", "For Alpha DEV, cc Beta DEV2: go", "Gamma DEV \u2192 Alpha DEV, Beta ORCH | x",
                "[beta DEV2] \u2192 Alpha DEV (via Beta ORCH) \u2014 values", "Beta ORCH -> Alpha DEV: x", "Alpha DEV, Beta ORCH | x",
                "Alpha DEV to take #104 | x", "Alpha DEV to decide: x", "[ORCH] Alpha DEV to rerun the gate: x",
                "Everyone to stop using host 7 | x", "All seats to re-read AGENTS.md at abc1234"]
        sleep = ["For Beta DEV2: then Alpha DEV reviews", "For Beta DEV2, cc Alpha DEV: go", "Beta ORCH -> Beta DEV2: x",
                 "status: everyone is fine", "[Beta ORCH] For ORCH \u2014 Alpha DEV will take it", "x" * 160 + " Alpha DEV"]
        for t in wake:
            self.assertTrue(w.is_addressed(t, SEAT, [], False), t)
        for t in sleep:
            self.assertFalse(w.is_addressed(t, SEAT, [], False), t)
        self.assertTrue(w.is_addressed("Alpha DEV to Beta ORCH | done", "Beta ORCH", [], False))
        self.assertTrue(w.is_addressed("For ORCH to decide: x", "ORCH", [], True))

    def test_8_labelled_name_arrow_wakes_the_named_seat(self):
        # After a "[label]" the label already names the sender, so a leading "NAME →" names the addressee
        # (two "[Iso ORCH] Top SUPER → BLOCKED …" reports once never woke Top SUPER).
        for t in ["[Iso ORCH] Top SUPER → BLOCKED #101, filter stop. x",
                  "[Iso ORCH] Top SUPER -> DONE #102: x"]:
            self.assertTrue(w.is_addressed(t, "Top SUPER", [], True), t)
        # Without a label, "NAME →" is still the sender and does not wake that seat.
        self.assertFalse(w.is_addressed("Top SUPER → Alpha DEV: x", "Top SUPER", [], True))


def fake_msg(i, text, sender_id=7, fwd=None, out=False):
    async def sender():
        return types.SimpleNamespace(first_name="Owner")
    return types.SimpleNamespace(id=i, message=text, media=None, action=None, get_sender=sender, sender_id=sender_id,
                                 fwd_from=fwd, out=out, date=datetime.datetime(2026, 11, 30, 9, 5))


class FakeClient:
    """One step per poll (the last repeats): a list of messages, or an exception to raise."""
    def __init__(self, steps):
        self.steps, self.calls = steps, 0

    async def iter_messages(self, chat, offset_id, reverse, limit):
        assert (reverse, limit) == (True, 200)
        step = self.steps[min(self.calls, len(self.steps) - 1)]
        self.calls += 1
        if isinstance(step, Exception):
            raise step
        for m in sorted(step, key=lambda m: m.id):
            if m.id > offset_id:
                yield m


def run_watch(steps, state, wake=None, popen=None):
    """Run watch() on fake polls. Without wake, the namespace has no "wake" attribute, as in an older caller.
    popen(stdout so far, args, kwargs) stands in for subprocess.Popen."""
    c, out, err = FakeClient(steps), io.StringIO(), io.StringIO()
    a = types.SimpleNamespace(seat=SEAT, alias=[], orchestrator=False, owner=[])
    if wake is not None:
        a.wake = wake
    fake = mock.Mock(side_effect=lambda *x, **k: popen(out.getvalue(), x, k) if popen else None)
    with mock.patch.object(w, "POLL_S", 0), mock.patch.object(w.subprocess, "Popen", fake), \
            contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        rc = asyncio.run(w.watch(c, a, {1: 10}, state))
    return rc, out.getvalue().splitlines(), c.calls


class Plumbing(unittest.TestCase):
    def test_fetch_advances_over_every_message_and_shows_only_addressed(self):
        msgs = [fake_msg(11, "For Beta DEV2: x"), fake_msg(12, "[Alpha DEV] done"), fake_msg(13, "For Alpha DEV: go"),
                fake_msg(14, "everyone: hi", sender_id=42, fwd=object()),
                fake_msg(15, "Alpha DEV: please do X")]  # must show: the old is_own hid it as the seat's own
        out, new = asyncio.run(w.fetch(FakeClient([msgs]), {1: 10}, SEAT, [], False))
        self.assertEqual(out, ["11-30 09:05 Owner (id 7): For Alpha DEV: go",
                               "11-30 09:05 Owner (id 42) fwd: everyone: hi",
                               "11-30 09:05 Owner (id 7): Alpha DEV: please do X"])
        self.assertEqual(new, {1: 15})

    def test_fetch_skips_the_seats_own_sent_lines(self):
        # A seat's fleet report starts with "Seat: ..." and echoes back from the same session as out=True.
        msgs = [fake_msg(41, "Alpha DEV: report posted", out=True), fake_msg(42, "For Alpha DEV: go")]
        out, new = asyncio.run(w.fetch(FakeClient([msgs]), {1: 40}, SEAT, [], False))
        self.assertEqual(out, ["11-30 09:05 Owner (id 7): For Alpha DEV: go"])
        self.assertEqual(new, {1: 42})

    def test_fetch_pm_alias(self):
        # The old keyword pm= of fetch stays an alias of orchestrator= for one release.
        msgs = [fake_msg(31, "every orchestrator: report")]
        self.assertEqual(len(asyncio.run(w.fetch(FakeClient([msgs]), {1: 30}, SEAT, [], pm=True))[0]), 1)
        self.assertEqual(asyncio.run(w.fetch(FakeClient([msgs]), {1: 30}, SEAT, [], pm=False))[0], [])

    def test_fetch_has_a_docstring(self):
        self.assertTrue(w.fetch.__doc__)

    def test_owner_message_wakes_unless_it_starts_with_a_label(self):
        msgs = [fake_msg(21, "ship it", sender_id=42), fake_msg(22, "ship it", sender_id=43),
                fake_msg(23, "[ORCH, session x] ship it", sender_id=42)]
        out, new = asyncio.run(w.fetch(FakeClient([msgs]), {1: 20}, SEAT, [], False, owners=[42]))
        self.assertEqual(out, ["11-30 09:05 Owner (id 42): ship it"])
        self.assertEqual(new, {1: 23})
        self.assertEqual(asyncio.run(w.fetch(FakeClient([msgs]), {1: 20}, SEAT, [], False))[0], [])

    def test_three_failed_polls_in_a_row_end_with_hook_error(self):
        with tempfile.TemporaryDirectory() as d:
            rc, lines, calls = run_watch([ConnectionError("boom")], os.path.join(d, "s.state"))
        self.assertEqual((rc, lines, calls), (1, ["HOOK ERROR: ConnectionError: boom", "STATE 1:10"], 3))

    def test_a_good_poll_resets_the_failure_count_and_starts_listening(self):
        e = ConnectionError("boom")
        with tempfile.TemporaryDirectory() as d:
            rc, lines, calls = run_watch([e, e, [], e, e, [fake_msg(13, "For Alpha DEV: go")]], os.path.join(d, "s.state"))
        self.assertEqual((rc, calls), (0, 6))
        self.assertEqual(lines, ["HOOK LISTENING", "11-30 09:05 Owner (id 7): For Alpha DEV: go", "STATE 1:13"])

    def test_wake_starts_after_the_lines_and_state_with_umask_077(self):
        seen = []
        with tempfile.TemporaryDirectory() as d:
            run_watch([[], [fake_msg(13, "For Alpha DEV: go")]], os.path.join(d, "s.state"), wake="true",
                      popen=lambda so_far, x, k: seen.append((so_far, x, k)))
            run_watch([ConnectionError("boom")], os.path.join(d, "s.state"), wake="true", popen=lambda *x: seen.append("no message"))
        self.assertEqual(len(seen), 1, "one wake, and only for an addressed message")
        so_far, args, kw = seen[0]
        self.assertEqual(args, (["bash", "-c", "true"],))
        self.assertIn("11-30 09:05 Owner (id 7): For Alpha DEV: go\nSTATE 1:13\n", so_far, "the wake started before the output")
        self.assertEqual(kw.get("umask"), 0o077)

    def test_state_dir_and_file_are_private(self):
        old = os.umask(0o022)
        try:
            with tempfile.TemporaryDirectory() as d:
                p = os.path.join(d, "tg_watch", "s.state")
                w.save_state(p, {1: 2})
                self.assertEqual(os.stat(os.path.dirname(p)).st_mode & 0o777, 0o700)
                self.assertEqual(os.stat(p).st_mode & 0o777, 0o600)
        finally:
            os.umask(old)

    def test_wake_value_is_never_a_chat_spec(self):
        a = w.parse_args(["--env", "E", "--seat", "S", "--wake", "-1:2", "3:4"])
        self.assertEqual((a.wake, a.chats), ("-1:2", ["3:4"]))

    def test_state_file_overrides_cli_and_is_atomic(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "sub", "s.state")
            self.assertEqual(w.load_state(p, {-100: 5}), {-100: 5})
            w.save_state(p, {-100: 9, 7: 2})
            with open(p) as f:
                self.assertEqual(f.read(), "-100:9 7:2\n")
            self.assertEqual(os.listdir(os.path.dirname(p)), ["s.state"])
            self.assertEqual(w.load_state(p, {-100: 5}), {-100: 9})

    def test_negative_chat_spec_is_a_plain_positional(self):
        base = ["--env", "E", "--seat", "Beta ORCH", "--orchestrator", "--state", "F"]
        a = w.parse_args(base + ["-1000000001:500"])
        self.assertEqual((a.chats, a.orchestrator, a.state, a.seat), (["-1000000001:500"], True, "F", "Beta ORCH"))
        self.assertEqual(w.parse_args(["-1:2", *base, "3:4"]).chats, ["-1:2", "3:4"])
        self.assertEqual(w.parse_args(base + ["--", "-1000000001:500"]).chats, ["-1000000001:500"])
        self.assertEqual(w.parse_args(["--env", "E", "--seat", "S", "--alias", "-7:8", "-5:6"]).alias, ["-7:8"])
        self.assertEqual(w.parse_args(base + ["--owner", "42", "--owner", "7", "-1:2"]).owner, [42, 7])
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            w.parse_args(base)

    def test_default_state_slug(self):
        self.assertTrue(w.default_state("Alpha DEV").endswith("/.cache/tg_watch/alpha-dev.state"))


def selftest():
    orig = w.is_addressed
    w.is_addressed = lambda *a, **k: True
    try:
        check_other_seat_not_woken()
    except AssertionError as e:
        print(f"selftest OK: case 1 went red with is_addressed forced True ({e})")
        return 0
    finally:
        w.is_addressed = orig
    print("selftest FAILED: case 1 stayed green with is_addressed forced True")
    return 1


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    unittest.main()
