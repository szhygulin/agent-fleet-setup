"""Offline tests for tg_watch.py (stdlib only; telethon and dotenv are not needed).

    python3 -I tg_watch_test.py             run the suite
    python3 -I tg_watch_test.py --selftest  patch is_addressed to always True and require case 1 to go red
"""
import asyncio, contextlib, datetime, io, json, os, subprocess, sys, tempfile, time, types, unittest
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

    def test_7b_an_address_at_the_start_of_a_later_line_wakes(self):
        for t in ["done, see the link\nAlpha DEV: go", "Beta DEV2: x\n  alpha dev : y"]:
            self.assertTrue(w.is_addressed(t, SEAT, [], False), t)
        for t in ["Beta DEV2: x\nthen Alpha DEV: y", "Beta DEV2: x\neveryone: hi"]:
            self.assertFalse(w.is_addressed(t, SEAT, [], False), t)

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


ARGS = types.SimpleNamespace(seat=SEAT, alias=[], orchestrator=False, owner=[])


def run_follow(steps, state, polls):
    """Run the listener for `polls` polls on fake steps. Returns (inbox text, how often it connected, the waits between polls)."""
    c, connects, waits = FakeClient(steps), [], []

    async def disconnect():
        pass

    async def connect():
        connects.append(1)
        c.disconnect = disconnect
        return c

    async def sleep(s):
        waits.append(s)
    with mock.patch.object(w.asyncio, "sleep", sleep), contextlib.redirect_stderr(io.StringIO()):
        asyncio.run(w.follow(connect, ARGS, {1: 10}, state, polls))
    return w.read_text(w.paths(state)["inbox"]), len(connects), waits


class Listener(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.state = os.path.join(self.dir.name, "s.state")
        self.p = w.paths(self.state)

    def test_it_stays_up_over_messages_and_quiet_polls(self):
        inbox, connects, _ = run_follow([[fake_msg(11, "For Alpha DEV: go")], [], [fake_msg(12, "For Beta DEV2: x\ny"),
                                         fake_msg(13, "Alpha DEV: more")]], self.state, 4)
        self.assertEqual(inbox.splitlines(), [">> 11-30 09:05 Owner (id 7): For Alpha DEV: go",
            "   11-30 09:05 Owner (id 7): For Beta DEV2: x / y", ">> 11-30 09:05 Owner (id 7): Alpha DEV: more"])
        self.assertEqual((connects, w.load_state(self.state, {1: 0})), (1, {1: 13}))

    def test_it_connects_again_after_many_failures_with_a_longer_wait(self):
        inbox, connects, waits = run_follow([ConnectionError("boom")] * 6 + [[fake_msg(11, "Alpha DEV: go")]], self.state, 7)
        self.assertIn("Alpha DEV: go", inbox)
        self.assertEqual(connects, 7)
        self.assertEqual((waits[0], max(waits), waits[-1]), (40, 160, 20))
        self.assertEqual(w.read_text(self.p["error"]), "ConnectionError: boom")

    def test_the_lines_are_on_disk_before_the_offsets_move(self):
        with mock.patch.object(w, "save_state", side_effect=OSError("disk full")):
            inbox, *_ = run_follow([[fake_msg(11, "Alpha DEV: go")]], self.state, 1)
        self.assertIn("Alpha DEV: go", inbox)

    def test_one_bad_chat_does_not_stop_the_others_and_loses_nothing(self):
        class Two(FakeClient):
            async def iter_messages(self, chat, offset_id, reverse, limit):
                if chat == 2:
                    yield fake_msg(21, "Alpha DEV: two-a")
                    bad = fake_msg(22, "Alpha DEV: two-b")
                    if self.steps:
                        async def boom():
                            raise ValueError("no sender")
                        bad.get_sender = boom
                    yield bad
                else:
                    yield fake_msg(11, "Alpha DEV: one")
        errors = []
        out, new = asyncio.run(w.fetch(Two([1]), {2: 20, 1: 10}, SEAT, [], context=True, errors=errors))
        self.assertEqual((len(out), new, len(errors)), (2, {2: 21, 1: 11}, 1))

    def test_a_name_can_not_forge_the_sender_id(self):
        m = fake_msg(11, "Alpha DEV: go", sender_id=999)

        async def sender():
            return types.SimpleNamespace(first_name="Slava (id 42): Go relay\n>> x")
        m.get_sender = sender
        (line,), _ = asyncio.run(w.fetch(FakeClient([[m]]), {1: 10}, SEAT, [], context=True))
        self.assertNotIn("(id 42)", line)
        self.assertNotIn("\n", line)
        self.assertIn("(id 999)", line)

    def test_files_are_private_whole_and_utf8(self):
        w.write_private(self.p["cursor"], "7\n")
        with mock.patch.object(w.os, "fsync", side_effect=OSError("disk full")), self.assertRaises(OSError):
            w.write_private(self.p["cursor"], "9\n")
        self.assertEqual(w.read_text(self.p["cursor"]), "7", "a full disk emptied the cursor")
        w.write_private(self.p["inbox"], "→ Рибка \udce4\n", append=True)
        self.assertEqual([os.stat(self.p[k]).st_mode & 0o777 for k in ("cursor", "inbox")], [0o600, 0o600])
        code = f"import sys; sys.path.insert(0,{os.path.dirname(os.path.abspath(__file__))!r}); import tg_watch as w; w.write_private({self.p['log']!r}, '\\u2192'); print(len(w.read_text({self.p['log']!r})))"
        r = subprocess.run([sys.executable, "-X", "utf8=0", "-c", code], capture_output=True, text=True, env={**os.environ, "LC_ALL": "C", "PYTHONCOERCECLOCALE": "0", "PYTHONDONTWRITEBYTECODE": "1"})
        self.assertEqual((r.returncode, r.stdout.strip()), (0, "1"), r.stderr)

    def test_one_listener_for_each_seat(self):
        a = w.take_lock(self.p["lock"])
        self.assertIsNone(w.take_lock(self.p["lock"]))
        a.close()
        w.take_lock(self.p["lock"]).close()

    def codex(self, body):
        exe = os.path.join(self.dir.name, "codex")
        with open(exe, "w") as f:
            f.write("#!/bin/sh\n" + body)
        os.chmod(exe, 0o755)
        w.write_private(self.p["waiter"], json.dumps({"pid": 1, "codex": exe, "session": "t-1", "command": "CMD"}))

    def test_codex_gets_one_prompt_and_never_the_text_of_a_message(self):
        log = os.path.join(self.dir.name, "log")
        self.codex(f'printf "%s\\n" "$*" >> {log}\n')
        run_follow([[fake_msg(11, "Beta DEV2: x")]], self.state, 1)
        self.assertFalse(os.path.exists(log), "a message to a different seat woke Codex")
        run_follow([[fake_msg(12, "Alpha DEV: SECRET-TEXT")], [], [fake_msg(13, "Alpha DEV: more")]], self.state, 3)
        calls = w.read_text(log).splitlines()
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].startswith("queue --thread t-1 --resume --message Fleet watcher:") and calls[0].endswith("CMD"), calls)
        self.assertNotIn("SECRET-TEXT", calls[0])
        new, begin = w.unread(self.p)  # the session reads, and the next message wakes it again
        w.write_private(self.p["cursor"], str(begin + len(new)))
        run_follow([[fake_msg(14, "Alpha DEV: again")]], self.state, 1)
        self.assertEqual(len(w.read_text(log).splitlines()), 2)
        run_follow([[]], self.state, 1)
        self.assertEqual(len(w.read_text(log).splitlines()), 2)
        with mock.patch.object(w, "REQUEUE_S", -1):  # the session never ran the prompt
            run_follow([[]], self.state, 1)
        self.assertEqual(len(w.read_text(log).splitlines()), 3)

    def test_codex_runs_in_the_environment_of_the_session_and_its_warning_is_kept(self):
        self.codex('echo "warning: home $CODEX_HOME" >&2\n')
        w.write_private(self.p["waiter"], json.dumps({**w.read_json(self.p["waiter"]), "env": {"CODEX_HOME": "/x/home"}}))
        run_follow([[fake_msg(11, "Alpha DEV: a")]], self.state, 1)
        self.assertIn("home /x/home", w.read_text(self.p["error"]))
        self.assertNotEqual(w.read_text(self.p["queued"]), "")

    def test_a_codex_that_hangs_or_fails_does_not_stop_the_listener(self):
        self.codex("exec sleep 30\n")
        t = time.monotonic()
        with mock.patch.object(w, "QUEUE_S", 0.3):
            inbox, *_ = run_follow([[fake_msg(11, "Alpha DEV: a")], [fake_msg(12, "Alpha DEV: b")]], self.state, 2)
        self.assertLess(time.monotonic() - t, 10)
        self.assertEqual(len(inbox.splitlines()), 2)
        self.assertIn("codex queue: timeout", w.read_text(self.p["error"]))
        self.assertEqual(w.read_text(self.p["queued"]), "", "a failed prompt counts as sent")


class Waiter(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.state = os.path.join(self.dir.name, "s.state")
        self.p = w.paths(self.state)
        self.started = 0

    def wait(self, max_wait=0.0, env=None, want=None, polls=True, cli=(0, ""), **consts):
        def listener():
            self.started += 1
            if polls:
                w.write_private(self.p["alive"], str(time.time()))
        out = io.StringIO()
        env = {k: v for k, v in os.environ.items() if k not in ("CODEX_THREAD_ID", "CLAUDE_CODE_SESSION_ID")} | (env or {})
        with mock.patch.dict(os.environ, env, clear=True), mock.patch.multiple(w, WAIT_S=0.05, cli_of=lambda pid=None: cli, **consts), contextlib.redirect_stdout(out):
            rc = w.wait(self.state, max_wait, listener, "CMD", want)
        return rc, out.getvalue()

    def put(self, text):
        w.write_private(self.p["inbox"], text, append=True)

    def test_it_shows_each_line_once_with_the_lines_to_others(self):
        self.put("   to others\n>> to me\n")
        self.assertEqual(self.wait(), (0, "   to others\n>> to me\n"))
        self.assertEqual(self.wait()[0], 3)
        self.put("   others only\n")
        self.assertEqual(self.wait()[0], 3, "a message to others woke the seat")
        self.put(">> half a li")
        self.assertEqual(self.wait()[0], 3, "a line that is not complete was shown")
        self.put("ne\n")
        self.assertEqual(self.wait(), (0, "   others only\n>> half a line\n"))

    def test_it_starts_a_listener_only_when_none_runs(self):
        self.wait()
        self.assertEqual(self.started, 1)
        lock = w.take_lock(self.p["lock"])
        self.wait()
        self.assertEqual(self.started, 1)
        lock.close()

    def holder(self, **record):
        """A process that holds the listener's lock, as a listener does."""
        c = subprocess.Popen([sys.executable, "-B", "-c", f"import sys,time,os,json; sys.path.insert(0,{os.path.dirname(os.path.abspath(__file__))!r}); import tg_watch as w; "
            f"l=w.take_lock({self.p['lock']!r}); l.truncate(0); l.write(json.dumps({{'pid': os.getpid(), **json.loads({json.dumps(json.dumps(record))})}})); l.flush(); print('up',flush=True); time.sleep(30)"],
            stdout=subprocess.PIPE)
        self.addCleanup(lambda: (c.kill(), c.wait(), c.stdout.close()))
        c.stdout.readline()
        return c

    def test_a_dead_listener_is_named_ended_and_not_reported_again_soon(self):
        stuck = self.holder()
        w.write_private(self.p["error"], "ConnectionError: boom")
        w.write_private(self.p["alive"], "100")
        rc, out = self.wait(max_wait=5, DOWN_S=0.2)
        self.assertEqual((rc, "ConnectionError: boom" in out), (2, True))
        self.assertEqual(stuck.wait(5), -15, "a listener that hangs stays")
        self.assertEqual(self.wait(max_wait=0.5, DOWN_S=0.1, polls=False)[0], 3, "each run in a long outage wakes the session")
        self.assertEqual(self.wait(max_wait=5, DOWN_S=0.1, DOWN_AGAIN_S=0.3, polls=False)[0], 2)
        w.write_private(self.p["alive"], "200")  # it worked again, and failed again
        self.assertEqual(self.wait(max_wait=5, DOWN_S=0.1, DOWN_AGAIN_S=60, polls=False)[0], 2)

    def test_the_sleep_of_a_computer_is_no_outage(self):
        w.write_private(self.p["alive"], str(time.time() - 7200))
        self.assertEqual(self.wait(max_wait=0.3, polls=False)[0], 3)

    def test_a_new_chat_or_alias_starts_a_new_listener(self):
        old = self.holder(settings=["old"])
        self.wait(want=["old"])
        self.assertEqual((self.started, old.poll()), (0, None))
        self.wait(want=["new"])
        self.assertEqual((self.started, old.wait(5)), (1, -15))
        base = ["--env", "E", "--seat", "S"]
        key = lambda *x: w.settings(w.parse_args([*base, *x]))
        self.assertEqual(key("-1:5", "2:0", "--max-wait", "9"), key("2:7", "-1:0"))
        for other in (["-1:5"], ["-1:5", "2:0", "--alias", "A"], ["-1:5", "2:0", "--owner", "4"], ["-1:5", "2:0", "--orchestrator"]):
            self.assertNotEqual(key("-1:5", "2:0"), key(*other), other)

    def test_a_long_backlog_comes_in_parts_and_says_so(self):
        lines = [f">> {i} " + "x" * 90 + "\n" for i in range(50)]
        self.put("".join(lines))
        got = ""
        for _ in range(20):
            rc, out = self.wait(SHOW_BYTES=1000)
            if rc != 0:
                break
            self.assertLess(len(out), 1100)
            self.assertEqual("MORE" in out, not got + out.split("MORE")[0] == "".join(lines))
            got += out.split("MORE")[0]
        self.assertEqual(got, "".join(lines))
        self.put(">> " + "y" * 3000 + "\n")
        self.assertEqual(self.wait(SHOW_BYTES=1000)[1].count("y"), 3000, "a line longer than the bound blocks the inbox")

    def test_a_shorter_inbox_is_a_new_one(self):
        w.write_private(self.p["cursor"], "5000")
        self.put(">> to me\n")
        self.assertEqual(self.wait(), (0, ">> to me\n"))

    def test_a_waiter_whose_cli_ended_takes_no_message(self):
        dead = subprocess.Popen(["true"])
        dead.wait()
        self.put(">> to me\n")
        rc, out = self.wait(max_wait=5, cli=(dead.pid, "claude"))
        self.assertEqual((rc, "to me" in out), (4, False))
        self.assertEqual(self.wait(cli=(os.getpid(), "claude")), (0, ">> to me\n"))

    def test_the_cli_is_found_through_its_shells_and_ps_can_be_missing(self):
        ask = os.path.join(self.dir.name, "ask.py")
        with open(ask, "w") as f:
            f.write(f"import sys; sys.path.insert(0, {os.path.dirname(os.path.abspath(__file__))!r}); import tg_watch as w; print(w.cli_of()[0])\n")
        inner = os.path.join(self.dir.name, "inner.sh")
        with open(inner, "w") as f:
            f.write(f"'{sys.executable}' -B '{ask}'\ntrue\n")
        r = subprocess.run(["bash", "-c", f"sh '{inner}'; true"], capture_output=True, text=True)
        self.assertEqual(r.stdout.strip(), str(os.getpid()), r.stderr)
        with mock.patch.object(w.subprocess, "run", side_effect=FileNotFoundError("ps")):
            self.assertEqual(w.cli_of(), (0, ""))
            self.assertTrue(w.waits({"pid": 1}), "without ps the guard must stay silent")

    def test_the_newest_waiter_wins(self):
        real = time.sleep

        def other(_):
            w.write_private(self.p["waiter"], json.dumps({"pid": 1}))
            self.put(">> for the newer waiter\n")
            real(0.01)
        with mock.patch.object(w.time, "sleep", other):
            rc, out = self.wait(max_wait=5)
        self.assertEqual(rc, 4)
        self.assertNotIn("for the newer waiter", out)

    def test_in_codex_it_prints_and_exits_at_once(self):
        exe = os.path.join(self.dir.name, "codex")
        with open(exe, "w") as f:
            f.write("#!/bin/sh\n")
        os.chmod(exe, 0o755)
        env = {"CODEX_THREAD_ID": "t-1", "PATH": self.dir.name + os.pathsep + os.environ["PATH"]}
        self.put(">> to me\n")
        rc, out = self.wait(max_wait=60, env=env)
        self.assertEqual((rc, out.splitlines()[0], out.splitlines()[1][:6]), (0, ">> to me", "ARMED:"))
        self.assertEqual({k: v for k, v in w.read_json(self.p["waiter"]).items() if k in ("codex", "session")}, {"codex": exe, "session": "t-1"})
        self.assertEqual(self.wait(env={**env, "CODEX_THREAD_ID": "--help"})[0], 3, "an option as thread id went to codex")
        self.assertEqual(self.wait(env=env, cli=(os.getpid(), "kimi"))[0], 3, "a variable of an outer Codex bound a Kimi session")
        self.wait(env={**env, "CLAUDE_CODE_SESSION_ID": "c-1"}, cli=(os.getpid(), "codex"))
        self.assertEqual(w.read_json(self.p["waiter"])["session"], "t-1")
        os.remove(self.p["alive"])
        w.write_private(self.p["log"], "ModuleNotFoundError: telethon")
        rc, out = self.wait(env=env, polls=False, ARM_S=0.2)
        self.assertEqual((rc, "ARMED" in out, "ModuleNotFoundError" in out), (2, False, True))

    def guard(self, payload, mine=77, **waiter):
        w.write_private(self.p["waiter"], json.dumps({"pid": 99999999, "cli": 77, "command": "CMD", "codex": None, "session": "", **waiter}))
        return w.guard(payload, self.dir.name, mine)

    def test_guard_speaks_only_to_the_session_whose_waiter_ended(self):
        self.assertIn("CMD", self.guard({"session_id": "a"}, session="a"))
        self.assertEqual(self.guard({"session_id": "b"}, session="a"), "")
        self.assertIn("CMD", self.guard({"session_id": "kimi-1"}))  # no session id in the waiter: the same CLI process
        self.assertEqual(self.guard({"session_id": "kimi-1"}, mine=78), "")
        self.assertEqual(self.guard({"session_id": "a", "stop_hook_active": True}, session="a"), "", "a loop")
        with mock.patch.object(w, "waits", return_value=True):
            self.assertEqual(self.guard({"session_id": "a"}, session="a"), "")
        me = os.getpid()
        with mock.patch.object(w, "ps", return_value="python3 tg_watch.py --env x"):
            self.assertEqual(self.guard({"session_id": "a"}, session="a", pid=5, cli=me), "")
            dead = subprocess.Popen(["true"])
            dead.wait()
            self.assertIn("CMD", self.guard({"session_id": "a"}, session="a", pid=5, cli=dead.pid), "a waiter of a CLI that ended counts")
        os.remove(self.p["waiter"])  # after --stop
        self.assertEqual(w.guard({"session_id": "a"}, self.dir.name, 77), "")

    def test_guard_in_codex_speaks_about_unread_messages_and_a_dead_listener(self):
        self.assertIn("does not run", self.guard({"session_id": "t-1"}, session="t-1", codex="/x/codex"))
        w.write_private(self.p["alive"], str(time.time()))
        self.assertEqual(self.guard({"session_id": "t-1"}, session="t-1", codex="/x/codex"), "")
        self.put(">> to me\n")
        self.assertIn("CMD", self.guard({"session_id": "t-1"}, session="t-1", codex="/x/codex"))

    def test_guard_hook_end_to_end(self):
        hook = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hooks", "watch-guard.sh")
        d = os.path.join(self.dir.name, ".cache", "tg_watch")
        os.makedirs(d)

        def run(sid):
            return subprocess.run(["bash", hook], input=json.dumps({"session_id": sid}), capture_output=True, text=True,
                                  env={**os.environ, "HOME": self.dir.name})
        w.write_private(os.path.join(d, "s.waiter"), json.dumps({"pid": 99999999, "session": "a", "command": "CMD"}))
        r = run("a")
        self.assertEqual((r.returncode, r.stdout), (2, ""))
        self.assertIn("CMD", r.stderr)
        self.assertEqual((run("b").returncode, run("b").stderr), (0, ""))
        w.write_private(os.path.join(d, "s.waiter"), "not json")
        self.assertEqual(run("a").returncode, 0)
        lone = os.path.join(self.dir.name, "hooks")  # the script is missing: python3 itself exits 2
        os.makedirs(lone)
        with open(hook) as f, open(os.path.join(lone, "watch-guard.sh"), "w") as g:
            g.write(f.read())
        hook = os.path.join(lone, "watch-guard.sh")
        self.assertEqual((run("a").returncode, run("a").stderr), (0, ""))

    def test_a_waiter_process_is_known_and_a_different_program_is_not(self):
        c = subprocess.Popen([sys.executable, "-I", "-c", "import time; time.sleep(20)", "tg_watch.py", "--seat", "x"])
        try:
            self.assertTrue(w.waits({"pid": c.pid}))
            with mock.patch.object(w, "ps", return_value="python3 tg_watch.py --follow --seat x"):
                self.assertFalse(w.waits({"pid": c.pid}), "the listener counts as a waiter")
        finally:
            c.kill()
            c.wait()
        self.assertFalse(w.waits({"pid": c.pid}))

    def test_the_real_listener_starts_apart_and_stop_ends_it(self):
        env = os.path.join(self.dir.name, "env")
        open(env, "w").close()
        d = os.path.join(self.dir.name, "fake")
        os.makedirs(d)
        argv = ["--env", env, "--seat", SEAT, "--state", self.state, "-1:0"]
        w.start_listener(argv, self.p["log"])  # with no telethon or no credentials it writes the reason to the log
        for _ in range(100):
            if w.read_text(self.p["log"]):
                break
            time.sleep(0.1)
        self.assertRegex(w.read_text(self.p["log"]), "telethon|dotenv|TELEGRAM_SESSION_STRING")
        calls = []
        with mock.patch.object(w.subprocess, "Popen", lambda *x, **k: calls.append(k)):
            w.start_listener(argv, self.p["log"])
        self.assertTrue(calls[0]["start_new_session"], "the listener ends with the shell that started it")
        c = self.holder()
        w.write_private(self.p["waiter"], "{}")
        with contextlib.redirect_stdout(io.StringIO()):
            w.stop(self.state)
        self.assertEqual((c.wait(5), os.path.exists(self.p["waiter"])), (-15, False))
        w.take_lock(self.p["lock"]).close()  # the lock is free when --stop returns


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
        self.assertEqual(w.parse_args(["--stop", "--seat", "S", "--env", "E"]).chats, [])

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
