"""tg_watch.py --env ENV_FILE --seat "SEAT NAME" [--alias A ...] [--orchestrator] [--owner ID ...] [--state STATE_FILE] CHAT:OFFSET ...

Read-only watcher for the fleet's Telegram chat, the same for Claude Code, Codex, Kimi Code and Kilo. It has two parts:

- The LISTENER is one resident process for each seat. It polls every 20 s and appends each message to the inbox file, one
  line for each message. It does not exit on a message, a quiet time or a failed poll: it connects again, with a longer
  wait after each failure. The only other program it starts is `codex queue`, for at most 60 s.
- The WAITER is the command above, which a session runs. It starts the listener if none runs. It waits for a message that
  is addressed to this seat, prints all messages since the last wake and exits. ">>" marks the addressed ones.

How a message wakes the session:
- Claude Code, Kimi Code, Kilo: run the waiter as a background task. Its end wakes the session. Run it again after each wake.
- Codex: a background task does not wake a Codex session. The waiter sees CODEX_THREAD_ID, gives the thread to the listener,
  prints what is new and exits at once. For each new message the listener queues a prompt for that thread. The prompt tells
  the session to run the same command, which prints the messages.

Exit codes of the waiter: 0 new lines (Codex: or armed); 2 WATCHER DOWN (no good poll for 5 min, in Codex for 25 s; the last
error is shown, and the next run starts a new listener);
3 IDLE (nothing in --max-wait seconds, default 23 h); 4 REPLACED (a newer waiter of this seat runs: do not run it again).
Run it again after 0, 2 and 3. The newest waiter wins, and a waiter whose CLI ended stops and takes no message. A command
with a new chat, alias or owner starts a new listener. One wake shows at most 20 KB; MORE says that lines are left.

--stop ends the listener and forgets the waiter: for a seat that stands down.
--guard is the hook at the end of a turn (agents/hooks/watch-guard.sh). If this session ran a waiter and none runs now, it
exits 10 and gives the command to run again on stderr; the hook makes it the exit code 2 of the CLIs. It says so once for each turn, and never to a different session.

Files, for this user only, in the directory of STATE_FILE: SLUG.state (offsets), SLUG.inbox (lines), SLUG.cursor
(what the waiter showed), SLUG.alive (time of the last good poll), SLUG.error (last failure), SLUG.lock, SLUG.waiter (who waits), SLUG.queued
(what Codex was told), SLUG.down (reported outage), SLUG.log.
It needs telethon and python-dotenv, for the listener only. It works on Linux and macOS.

Addressed: the message's head contains, case-insensitively and on word boundaries (a name's internal
spaces match any whitespace), the seat name, an alias, or a broadcast term (every seat, all seats,
everyone, every agent, all agents; with --orchestrator also every orchestrator, all orchestrators,
host orchestrators, each orchestrator). The head is the text after any leading "[label]", minus a
leading "SENDER -> " or "SENDER → " (SENDER at most
four words; a bare "to" is not stripped). After a "[label]", which already names the sender, only a
bare leading arrow is stripped, so "[X] A → B" wakes both A and B. The head ends at the first ":",
"|" or em dash, at most 160 characters, and is cut at a "cc": a seat named later, or only as a cc,
is not woken. A later line that starts with the seat name or an alias and a ":" also wakes the seat, so one
post can hold asks for several seats. A message that starts with the seat's own label ("[SEAT]" or "[SEAT, ...]") is never
shown. A seat whose name is a prefix of another's ("Alpha DEV" vs "Alpha DEV B") matches both: give
such seats aliases or full names.

--owner ID (repeatable; meant for orchestrator seats): a message from that sender id also wakes the
seat when unaddressed, unless its text starts with a "[...]" label (an agent's or a relayed message).

Each line is ">> " (addressed) or three spaces, then "MM-DD HH:MM NAME (id SENDER_ID)[ fwd]: TEXT", with each line break as " / ". The account id, not the display
name, authenticates a relay; posts of the watcher's own Telegram account are not shown; " fwd" marks a forwarded message.

STATE_FILE (default ~/.cache/tg_watch/<seat-slug>.state) holds "CHAT:OFFSET ..." and, once it
exists, overrides the command-line offsets, which are only the first-run default.
"""
import argparse, asyncio, fcntl, glob, json, os, re, shlex, shutil, signal, subprocess, sys, time

POLL_S, FETCH_S, LIMIT, MAX_BACKOFF_S = 20, 60, 200, 160
WAIT_S, DOWN_S, MAX_WAIT_S, QUEUE_S, REQUEUE_S = 2, 300, 23 * 3600, 60, 1800
DOWN_AGAIN_S, ARM_S, SHOW_BYTES, GO_ON = 3600, 25, 20_000, 10
SHELLS = {"bash", "sh", "zsh", "dash", "fish", "timeout", "gtimeout", "env"}
BROADCAST = ["every seat", "all seats", "everyone", "every agent", "all agents"]
ORCHESTRATOR_BROADCAST = ["every orchestrator", "all orchestrators", "host orchestrators", "each orchestrator"]
LABEL = r"\[([^\],]+)(?:,[^\]]*)?\]"  # "[L]" or "[L, ...]" at the start of a message


SENDER_TO = r"(?:[^\s,:|\u2014\u2192]+(?:\s+[^\s,:|\u2014\u2192]+){0,3}\s+)?(?:->|\u2192)\s*"


def head(text):
    """The part of a message that names its addressees (see the module docstring)."""
    t, labelled = re.subn(r"^\s*" + LABEL, "", text)
    # A "[label]" already names the sender, so after one a leading "NAME →" names the addressee and stays.
    t = re.sub(r"^(?:->|\u2192)\s*" if labelled else r"^(?:" + SENDER_TO + ")", "", t.lstrip(), flags=re.I)
    t = re.split(r"[:|\u2014]", t[:160], maxsplit=1)[0]
    return re.split(r"\bcc\b", t, maxsplit=1, flags=re.I)[0]


def is_addressed(text, seat, aliases, orchestrator=False, pm=None):
    if pm is not None:  # the old name, kept for one release so that local bridges keep working
        orchestrator = pm
    name = lambda n: r"\s+".join(map(re.escape, n.split()))
    names = [seat, *aliases, *BROADCAST, *(ORCHESTRATOR_BROADCAST if orchestrator else [])]
    h = head(text)
    if any(re.search(r"(?<![\w-])" + name(n) + r"(?![\w-])", h, re.I) for n in names if n.strip()):
        return True
    # "NAME: ..." at the start of a later line is an address too: one post can hold asks for several seats.
    return any(re.match(r"\s*" + name(n) + r"\s*:", line, re.I)
               for line in text.splitlines()[1:] for n in [seat, *aliases] if n.strip())


def is_own(text, seat, aliases):
    norm = lambda s: " ".join(s.split()).casefold()
    m = re.match(LABEL, text.lstrip())
    return bool(m) and norm(m.group(1)) in {norm(n) for n in [seat, *aliases] if n.strip()}


def is_owner_msg(sender_id, text, owners):
    return sender_id in owners and not re.match(r"\s*\[[^\]]*\]", text)


def default_state(seat):
    return os.path.expanduser(f"~/.cache/tg_watch/{re.sub(r'[^a-z0-9]', '-', seat.lower())}.state")


def load_state(path, offsets):
    merged = dict(offsets)
    try:
        with open(path) as f:
            for tok in f.read().split():
                chat, off = tok.rsplit(":", 1)
                if int(chat) in merged:
                    merged[int(chat)] = int(off)
    except FileNotFoundError:
        pass
    except ValueError as e:
        print(f"tg_watch: ignoring unreadable state file {path}: {e}", file=sys.stderr)
        return dict(offsets)
    return merged


def save_state(path, offsets):
    # The state directory and file are for this user only (0700 and 0600), whatever the umask.
    os.makedirs(os.path.dirname(path) or ".", mode=0o700, exist_ok=True)
    tmp = f"{path}.tmp{os.getpid()}"
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write(" ".join(f"{k}:{v}" for k, v in offsets.items()) + "\n")
    os.replace(tmp, path)


def paths(state):
    """The files of one seat, beside its state file."""
    base = state[:-len(".state")] if state.endswith(".state") else state
    return {k: f"{base}.{k}" for k in ("inbox", "cursor", "alive", "error", "lock", "waiter", "queued", "down", "log")}


def write_private(path, text, append=False):
    """Write for this user only. A file that is replaced is never seen empty or half written, also on a full disk."""
    os.makedirs(os.path.dirname(path) or ".", mode=0o700, exist_ok=True)
    target = path if append else f"{path}.tmp{os.getpid()}"
    flags = os.O_WRONLY | os.O_CREAT | (os.O_APPEND if append else os.O_TRUNC)
    with os.fdopen(os.open(target, flags, 0o600), "a" if append else "w", encoding="utf-8", errors="replace") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    if not append:
        os.replace(target, path)


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return ""


def forget(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def take_lock(path):
    """The listener's lock, or None where another listener holds it. It ends with the process."""
    os.makedirs(os.path.dirname(path) or ".", mode=0o700, exist_ok=True)
    f = os.fdopen(os.open(path, os.O_RDWR | os.O_CREAT, 0o600), "r+")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return f
    except OSError:
        f.close()
        return None


async def fetch(c, offsets, seat, aliases, orchestrator=False, owners=(), pm=None, context=False, errors=None):
    """Return (lines, new offsets). Offsets advance over every message, shown or not.
    With context, the messages to others are lines too, and ">> " marks the addressed ones.
    With a list in errors, a chat that fails goes there, and the other chats still give their lines."""
    if pm is not None:  # the old name, kept for one release
        orchestrator = pm
    new, out = dict(offsets), []
    for chat, off in offsets.items():
        before = off
        try:
            async for m in c.iter_messages(chat, offset_id=off, reverse=True, limit=LIMIT):
                before, new[chat] = new[chat], max(new[chat], m.id)
                text = m.message or (f"[{type(m.media).__name__}]" if m.media else "")
                if m.action and not text:
                    text = f"[{type(m.action).__name__}]"
                if getattr(m, "out", False):  # the seat's own send echoes back from the same session; never wake on it
                    continue
                if is_own(text, seat, aliases):
                    continue
                mine = is_addressed(text, seat, aliases, orchestrator) or is_owner_msg(m.sender_id, text, owners)
                if not mine and not context:
                    continue
                mark = "" if not context else ">> " if mine else "   "
                s = await m.get_sender()
                name = (getattr(s, "first_name", None) or getattr(s, "title", None) or "?") if s else "?"
                name = " ".join(name.split()).replace("(id", "(")  # a name must not look like the id that follows it
                text = " / ".join(text.splitlines())  # one line for each message, so that the inbox can be counted
                out.append(f"{mark}{m.date:%m-%d %H:%M} {name} (id {m.sender_id}){' fwd' if m.fwd_from else ''}: {text}")
        except Exception as e:
            if errors is None or len(offsets) == 1:
                raise
            new[chat] = before  # the message that failed comes again: a repeated line, and no lost one
            errors.append(f"chat {chat}: {type(e).__name__}: {e}")
            if len(errors) == len(offsets):
                raise
    return out, new


def parse_args(argv):
    ap = argparse.ArgumentParser(description="Print Telegram messages addressed to one seat.")
    ap.add_argument("--env", required=True)
    ap.add_argument("--seat", required=True)
    ap.add_argument("--alias", action="append", default=[])
    ap.add_argument("--orchestrator", action="store_true")
    ap.add_argument("--owner", type=int, action="append", default=[])
    ap.add_argument("--state")
    ap.add_argument("--follow", action="store_true", help="be the resident listener (a service manager can run this)")
    ap.add_argument("--stop", action="store_true", help="end the listener of this seat and forget its waiter")
    ap.add_argument("--max-wait", type=float, default=MAX_WAIT_S, help="seconds until the waiter exits with IDLE")
    ap.add_argument("--wake", help="ignored: a command that resumed a CLI could block the watcher for hours")
    ap.add_argument("chats", nargs="*", metavar="CHAT:OFFSET")
    # A negative chat id ("-123:45") looks like an option to argparse: take CHAT:OFFSET tokens out first.
    rest, specs, i = [], [], 0
    while i < len(argv):
        t = argv[i]
        if t == "--":
            rest += argv[i:]
            break
        if t in ("--env", "--seat", "--alias", "--owner", "--state", "--wake", "--max-wait"):  # its value is never a chat spec
            # "--opt=value" so a dash-leading value is not read as an option (argparse differs by Python version)
            rest += [f"{t}={argv[i + 1]}"] if i + 1 < len(argv) else [t]
            i += 2
            continue
        (specs if re.fullmatch(r"-?\d+:\d+", t) else rest).append(t)
        i += 1
    a = ap.parse_args(rest)
    a.chats += specs
    if not a.chats and not a.stop:
        ap.error("the following arguments are required: CHAT:OFFSET")
    return a


def read_json(path):
    try:
        v = json.loads(read_text(path) or "{}")
        return v if isinstance(v, dict) else {}
    except ValueError:
        return {}


def unread(p):
    """(the inbox bytes that no waiter showed, up to the last whole line; the offset where they begin)"""
    try:
        with open(p["inbox"], "rb") as f:
            cursor = int(read_text(p["cursor"]) or 0)
            begin = cursor if cursor <= os.fstat(f.fileno()).st_size else 0  # a shorter inbox is a new one
            f.seek(begin)
            new = f.read()
            return new[:new.rfind(b"\n") + 1], begin
    except FileNotFoundError:
        return b"", 0


def addressed(new):
    return any(line.startswith(b">> ") for line in new.splitlines())


def ps(pid, field):
    try:
        return subprocess.run(["ps", "-o", field + "=", "-p", str(pid)], capture_output=True, text=True, errors="replace").stdout.strip()
    except OSError:  # a small image or a sandbox has no ps
        return None


def cli_of(pid=None):
    """(pid, name) of the agent CLI that runs this process: the first ancestor that is not a shell. (0, "") is unknown."""
    p = pid or os.getppid()
    for _ in range(12):
        comm = ps(p, "comm")
        if p <= 1 or not comm:
            return 0, ""
        name = os.path.basename(comm).lstrip("-")
        if name not in SHELLS:
            return p, name
        p = int(ps(p, "ppid") or 0)
    return 0, ""


def gone(pid):
    if not pid:
        return False  # unknown
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    except OSError:
        pass
    return False


def waits(w):
    """Whether the waiter W can still wake its session: it lives, it is not a different program with its number, and its CLI lives."""
    args = ps(w["pid"], "command")
    return args is None or ("tg_watch.py" in args and "--follow" not in args and not gone(w.get("cli")))


def settings(a):
    """What a listener does, for the comparison with the command of a new waiter."""
    return [os.path.abspath(a.env), a.seat, sorted(a.alias), a.orchestrator, sorted(a.owner), sorted(x.rsplit(":", 1)[0] for x in a.chats)]


async def queue_codex(p):
    """Tell a Codex session once about the unread messages. A failure is tried again at the next poll."""
    w = read_json(p["waiter"])
    if not w.get("codex"):
        return
    new, begin = unread(p)
    end = str(begin + len(new))
    if not addressed(new):
        return
    if begin < int(read_text(p["queued"]) or 0) and time.time() - os.path.getmtime(p["queued"]) < REQUEUE_S:
        return  # the session did not run the last prompt yet, and it will print these messages too
    prompt = ("Fleet watcher: new Telegram messages for your seat are in its inbox. Run this command now. It prints them and "
              "keeps the watcher armed: " + w["command"])  # never the text of a message: it would arrive as a user prompt
    env = {**os.environ, **w.get("env", {})}  # the session's own: a service manager gives the listener a different one
    proc = await asyncio.create_subprocess_exec(w["codex"], "queue", "--thread", w["session"], "--resume", "--message", prompt,
        stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE, env=env)
    try:
        _, err = await asyncio.wait_for(proc.communicate(), QUEUE_S)
    except asyncio.TimeoutError:
        proc.kill()
        await proc.wait()
        err = b"timeout"
    if proc.returncode == 0:
        write_private(p["queued"], end + "\n")
    if proc.returncode != 0 or err.strip():  # a resume that failed is only a warning of codex
        write_private(p["error"], "codex queue: " + err.decode("utf-8", "replace")[-300:] + "\n")


async def follow(connect, a, offsets, state, polls=None):
    """Append addressed messages to the inbox until the process is stopped. `polls` bounds the loop in a test.
    The lines are on disk before the offsets move, so a stop between the two repeats a line and loses none."""
    p, c, fails = paths(state), None, 0
    forget(p["error"])  # of an earlier listener
    while polls is None or polls > 0:
        polls = None if polls is None else polls - 1
        try:
            if c is None:
                c = await asyncio.wait_for(connect(), FETCH_S)
            errors = []
            out, new = await asyncio.wait_for(fetch(c, offsets, a.seat, a.alias, a.orchestrator, a.owner, context=True, errors=errors), FETCH_S)
            if errors:
                write_private(p["error"], "; ".join(errors) + "\n")
            if out:
                write_private(p["inbox"], "".join(line + "\n" for line in out), append=True)
            offsets = new
            save_state(state, offsets)
            write_private(p["alive"], f"{time.time():.0f}\n")
            await queue_codex(p)
            fails = 0
        except Exception as e:
            fails += 1
            reason = f"{type(e).__name__}: {str(e) or 'timeout'}"
            print(f"tg_watch: poll failed ({fails} in a row): {reason}", file=sys.stderr, flush=True)
            try:
                write_private(p["error"], reason + "\n")
            except OSError:
                pass  # a full disk must not end the listener
            if c is not None:  # a new connection for the next poll
                try:
                    await asyncio.wait_for(c.disconnect(), 10)
                except Exception:
                    pass
                c = None
        await asyncio.sleep(min(POLL_S * 2 ** min(fails, 4), MAX_BACKOFF_S))


def start_listener(argv, log):
    """Start the listener in its own session, so that the end of the waiter or of its shell does not stop it."""
    os.makedirs(os.path.dirname(log) or ".", mode=0o700, exist_ok=True)
    with os.fdopen(os.open(log, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "--follow", *argv], stdin=subprocess.DEVNULL,
                         stdout=f, stderr=f, start_new_session=True, close_fds=True)


def show(p, new, begin):
    """Print whole lines up to SHOW_BYTES, because a CLI can cut a longer output, and mark only these as shown."""
    part = new
    if len(new) > SHOW_BYTES:
        part = new[:new.rfind(b"\n", 0, SHOW_BYTES) + 1] or new[:new.index(b"\n") + 1]
    print(part.decode("utf-8", "replace"), end="", flush=True)
    write_private(p["cursor"], f"{begin + len(part)}\n")
    if len(part) < len(new):
        print("MORE messages wait. Run the same command again now.", flush=True)


def down(p, seconds):
    """Say why the listener does not work, and end it, so that the next waiter starts a new one."""
    write_private(p["down"], read_text(p["alive"]) + "\n")
    print(f"WATCHER DOWN: no good poll for {seconds:.0f} s. Last error: "
          f"{read_text(p['error']) or read_text(p['log'])[-300:] or 'none'}", flush=True)
    end_listener(p)
    return 2


def end_listener(p):
    """End the listener and wait for its lock. Returns whether one ran."""
    lock = take_lock(p["lock"])
    ran = lock is None
    pid = read_json(p["lock"]).get("pid")
    if ran and pid:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        until = time.monotonic() + 5
        while lock is None and time.monotonic() < until:
            time.sleep(0.05)
            lock = take_lock(p["lock"])
    if lock is not None:
        lock.close()
    return ran


def wait(state, max_wait, listener, command="", want=None):
    """Print the messages since the last wake when one is addressed, and return the exit code of the module docstring."""
    p, me = paths(state), os.getpid()
    cli, name = cli_of()
    # A variable that a different CLI left in the environment names a different session.
    other = lambda *names: any(n in name for n in names)
    thread = "" if other("claude", "kimi", "kilo") else os.environ.get("CODEX_THREAD_ID", "")
    claude = "" if other("codex", "kimi", "kilo") else os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    codex = shutil.which("codex") if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*", thread) else None
    write_private(p["waiter"], json.dumps({"pid": me, "cli": cli, "command": command, "codex": codex, "session": thread if codex else claude,
        "env": {k: os.environ[k] for k in ("PATH", "CODEX_HOME") if k in os.environ} if codex else {}}) + "\n")
    lock = take_lock(p["lock"])
    if lock is None and want is not None and read_json(p["lock"]).get("settings") not in (None, want):
        end_listener(p)  # it runs for an older command: a new chat, alias or owner needs a new listener
        lock = take_lock(p["lock"])
    if lock is not None:  # no listener holds it
        lock.close()
        listener()
    start = changed = time.monotonic()  # it does not count the sleep of a computer
    alive = first = read_text(p["alive"])
    if codex:
        new, begin = unread(p)
        if new:
            show(p, new, begin)
        # A listener that works wrote it less than some polls ago. One that starts now writes it at its first good poll.
        while read_text(p["alive"]) == first and time.time() - float(first or 0) > 3 * POLL_S:
            if time.monotonic() - start > ARM_S:
                return down(p, ARM_S)
            time.sleep(min(WAIT_S, 0.5))
        print("ARMED: the watcher queues a prompt for this Codex session at the next message. End your turn normally.", flush=True)
        return 0
    # An outage that a waiter reported already wakes the session again only after a longer time.
    limit = DOWN_AGAIN_S if first and read_text(p["down"]) == first else DOWN_S
    while True:
        if read_json(p["waiter"]).get("pid") != me or gone(cli):  # its CLI ended: nobody would read the lines
            print("REPLACED: a newer waiter of this seat runs. Do not run this one again.", flush=True)
            return 4
        new, begin = unread(p)
        if addressed(new):
            show(p, new, begin)
            return 0
        now = time.monotonic()
        if read_text(p["alive"]) != alive:
            alive, changed, limit = read_text(p["alive"]), now, DOWN_S
        if now - changed > limit:
            return down(p, now - changed)
        if now - start > max_wait:
            print("IDLE: no new message. Run the waiter again.", flush=True)
            return 3
        time.sleep(WAIT_S)


def stop(state):
    p = paths(state)
    ran = end_listener(p)
    for k in ("waiter", "queued", "down"):
        forget(p[k])
    print("STOPPED" if ran else "NO LISTENER ran", flush=True)
    return 0


def guard(payload, directory=None, cli=None):
    """The reason to go on with the turn, or "" where this session has nothing to do."""
    if payload.get("stop_hook_active"):
        return ""  # said once in this turn
    sid = payload.get("session_id") or payload.get("sessionID") or ""
    cli = cli_of()[0] if cli is None else cli
    for f in sorted(glob.glob(os.path.join(glob.escape(directory or os.path.dirname(default_state("x"))), "*.waiter"))):
        w = read_json(f)
        mine = w.get("session") == sid if w.get("session") and sid else bool(cli) and w.get("cli") == cli
        if not mine or not w.get("command") or not w.get("pid"):
            continue
        p = paths(f[:-len(".waiter")] + ".state")
        if w.get("codex"):
            if addressed(unread(p)[0]):
                return "Fleet watcher: messages for your seat wait in the inbox. Run this command, it prints them: " + w["command"]
            if time.time() - float(read_text(p["alive"]) or 0) > DOWN_S:
                return "Fleet watcher: the listener of your seat does not run. Run this command, it starts it again: " + w["command"]
        elif not waits(w):
            return ("Fleet watcher: no waiter runs for your seat, so no message can wake this session. Run this command as a "
                    "background task, then end the turn: " + w["command"])
    return ""


async def listen(a, state):
    from dotenv import dotenv_values
    from telethon import TelegramClient
    from telethon.sessions import StringSession
    env = dotenv_values(a.env)
    ss = next((v for k, v in env.items() if k.startswith("TELEGRAM_SESSION_STRING") and v), None)
    if not (ss and env.get("TELEGRAM_API_ID") and env.get("TELEGRAM_API_HASH")):
        sys.exit("tg_watch: env file lacks a TELEGRAM_SESSION_STRING*, TELEGRAM_API_ID or TELEGRAM_API_HASH value")

    async def connect():
        c = TelegramClient(StringSession(ss), int(env["TELEGRAM_API_ID"]), env["TELEGRAM_API_HASH"], flood_sleep_threshold=30)
        await c.connect()
        if not await c.is_user_authorized():
            await c.disconnect()
            raise RuntimeError("the Telegram session is not authorized: make a new session string")
        return c

    offsets = load_state(state, {int(c): int(o) for c, o in (x.rsplit(":", 1) for x in a.chats)})
    await follow(connect, a, offsets, state)


def main():
    argv = sys.argv[1:]
    if argv == ["--guard"]:
        try:
            reason = guard(json.load(sys.stdin))
        except Exception as e:  # a broken guard must never hold a session
            print(f"tg_watch: guard failed: {e}", file=sys.stderr)
            return 1
        if reason:
            print(reason, file=sys.stderr)
        return GO_ON if reason else 0  # not 2: python3 itself exits 2 when it cannot open this file
    a = parse_args(argv)
    state = os.path.abspath(a.state or default_state(a.seat))
    if a.stop:
        return stop(state)
    if a.wake:
        print("tg_watch: --wake is ignored; the end of the waiter wakes the session", file=sys.stderr, flush=True)
    if not a.follow:
        command = shlex.join([sys.executable, "-I", os.path.abspath(__file__), *argv])
        return wait(state, a.max_wait, lambda: start_listener(argv, paths(state)["log"]), command, settings(a))
    lock = take_lock(paths(state)["lock"])
    if lock is None:
        print("tg_watch: a listener of this seat runs already", file=sys.stderr, flush=True)
        return 0
    lock.truncate(0)
    lock.write(json.dumps({"pid": os.getpid(), "settings": settings(a)}))
    lock.flush()
    asyncio.run(listen(a, state))
    return 0


if __name__ == "__main__":
    sys.exit(main())
