"""tg_watch.py --env ENV_FILE --seat "SEAT NAME" [--alias A ...] [--orchestrator] [--owner ID ...] [--state STATE_FILE] CHAT:OFFSET ...

Read-only watcher for the fleet's Telegram chat. Prints only messages addressed to this seat,
then a STATE line, and exits. With none, prints HOOK LISTENING (after the first good poll) and
polls every 20 s for at most 4 h (then HOOK TIMEOUT). After 3 failed polls in a row it prints
HOOK ERROR: <reason> and STATE and exits 1. Needs telethon and python-dotenv at run time only.

Addressed: the message's head contains, case-insensitively and on word boundaries (a name's internal
spaces match any whitespace), the seat name, an alias, or a broadcast term (every seat, all seats,
everyone, every agent, all agents; with --orchestrator also every orchestrator, all orchestrators,
host orchestrators, each orchestrator). The head is the text after any leading "[label]", minus a
leading "SENDER -> " or "SENDER → " (SENDER at most
four words; a bare "to" is not stripped). After a "[label]", which already names the sender, only a
bare leading arrow is stripped, so "[X] A → B" wakes both A and B. The head ends at the first ":",
"|" or em dash, at most 160 characters, and is cut at a "cc": a seat named later, or only as a cc,
is not woken. A message that starts with the seat's own label ("[SEAT]" or "[SEAT, ...]") is never
shown. A seat whose name is a prefix of another's ("Alpha DEV" vs "Alpha DEV B") matches both: give
such seats aliases or full names.

--owner ID (repeatable; meant for orchestrator seats): a message from that sender id also wakes the
seat when unaddressed, unless its text starts with a "[...]" label (an agent's or a relayed message).

Each line is "MM-DD HH:MM NAME (id SENDER_ID)[ fwd]: TEXT". The account id, not the display
name, authenticates a relay; " fwd" marks a forwarded message.

STATE_FILE (default ~/.cache/tg_watch/<seat-slug>.state) holds "CHAT:OFFSET ..." and, once it
exists, overrides the command-line offsets, which are only the first-run default.
"""
import argparse, asyncio, os, re, subprocess, sys, time

POLL_S, MAX_S, FETCH_S, LIMIT, MAX_FAILS = 20, 4 * 3600, 60, 200, 3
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
    names = [seat, *aliases, *BROADCAST, *(ORCHESTRATOR_BROADCAST if orchestrator else [])]
    pats = (r"(?<![\w-])" + r"\s+".join(map(re.escape, n.split())) + r"(?![\w-])" for n in names if n.strip())
    h = head(text)
    return any(re.search(p, h, re.I) for p in pats)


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


def start_wake(cmd):
    """Start the --wake command, detached, with umask 077 so that the files it writes are for this user only."""
    try:
        subprocess.Popen(["bash", "-c", cmd], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True, umask=0o077)
    except Exception as e:
        print(f"tg_watch: wake failed: {e}", file=sys.stderr, flush=True)


async def fetch(c, offsets, seat, aliases, orchestrator=False, owners=(), pm=None):
    """Return (lines, new offsets). Offsets advance over every message, shown or not."""
    if pm is not None:  # the old name, kept for one release
        orchestrator = pm
    new, out = dict(offsets), []
    for chat, off in offsets.items():
        async for m in c.iter_messages(chat, offset_id=off, reverse=True, limit=LIMIT):
            new[chat] = max(new[chat], m.id)
            text = m.message or (f"[{type(m.media).__name__}]" if m.media else "")
            if m.action and not text:
                text = f"[{type(m.action).__name__}]"
            if getattr(m, "out", False):  # the seat's own send echoes back from the same session; never wake on it
                continue
            if is_own(text, seat, aliases) or not (
                    is_addressed(text, seat, aliases, orchestrator) or is_owner_msg(m.sender_id, text, owners)):
                continue
            s = await m.get_sender()
            name = (getattr(s, "first_name", None) or getattr(s, "title", None) or "?") if s else "?"
            out.append(f"{m.date:%m-%d %H:%M} {name} (id {m.sender_id}){' fwd' if m.fwd_from else ''}: {text}")
    return out, new


def parse_args(argv):
    ap = argparse.ArgumentParser(description="Print Telegram messages addressed to one seat.")
    ap.add_argument("--env", required=True)
    ap.add_argument("--seat", required=True)
    ap.add_argument("--alias", action="append", default=[])
    ap.add_argument("--orchestrator", action="store_true")
    ap.add_argument("--owner", type=int, action="append", default=[])
    ap.add_argument("--state")
    ap.add_argument("--wake", help="command to run when an addressed message arrives: the event-driven wake (start.sh's seat session resumes here, not on a timer)")
    ap.add_argument("chats", nargs="*", metavar="CHAT:OFFSET")
    # A negative chat id ("-123:45") looks like an option to argparse: take CHAT:OFFSET tokens out first.
    rest, specs, i = [], [], 0
    while i < len(argv):
        t = argv[i]
        if t == "--":
            rest += argv[i:]
            break
        if t in ("--env", "--seat", "--alias", "--owner", "--state", "--wake"):  # its value is never a chat spec
            # "--opt=value" so a dash-leading value is not read as an option (argparse differs by Python version)
            rest += [f"{t}={argv[i + 1]}"] if i + 1 < len(argv) else [t]
            i += 2
            continue
        (specs if re.fullmatch(r"-?\d+:\d+", t) else rest).append(t)
        i += 1
    a = ap.parse_args(rest)
    a.chats += specs
    if not a.chats:
        ap.error("the following arguments are required: CHAT:OFFSET")
    return a


async def watch(c, a, offsets, state):
    """Poll until addressed messages arrive, MAX_S passes or MAX_FAILS polls fail in a row. Returns the exit code."""
    out, listening, fails, code, start = [], False, 0, 0, time.monotonic()
    while True:
        try:
            out, new = await asyncio.wait_for(fetch(c, offsets, a.seat, a.alias, a.orchestrator, a.owner), FETCH_S)
        except Exception as e:  # one bad poll must not end the watch; MAX_FAILS and MAX_S bound the retries
            fails += 1
            reason = f"{type(e).__name__}: {str(e) or 'timeout'}"
            print(f"tg_watch: poll failed ({fails}/{MAX_FAILS}): {reason}", file=sys.stderr, flush=True)
            if fails >= MAX_FAILS:
                print(f"HOOK ERROR: {reason}", flush=True)
                code = 1
                break
        else:
            fails, offsets = 0, new
            try:
                save_state(state, offsets)
            except OSError as e:
                print(f"tg_watch: cannot write state {state}: {e}", file=sys.stderr, flush=True)
            if out:
                break
            if not listening:
                print("HOOK LISTENING", flush=True)
                listening = True
        if time.monotonic() - start > MAX_S:
            print("HOOK TIMEOUT: no addressed messages within the bound", flush=True)
            break
        await asyncio.sleep(POLL_S)
    for line in out:
        print(line)
    print("STATE " + " ".join(f"{k}:{v}" for k, v in offsets.items()), flush=True)
    # The wake starts only after the lines and STATE are out, so the spool holds the message when the wake drains it.
    wake = getattr(a, "wake", None)
    if out and wake:
        start_wake(wake)
    return code


async def main():
    a = parse_args(sys.argv[1:])
    from dotenv import dotenv_values
    from telethon import TelegramClient
    from telethon.sessions import StringSession
    env = dotenv_values(a.env)
    ss = next((v for k, v in env.items() if k.startswith("TELEGRAM_SESSION_STRING") and v), None)
    if not (ss and env.get("TELEGRAM_API_ID") and env.get("TELEGRAM_API_HASH")):
        sys.exit("tg_watch: env file lacks a TELEGRAM_SESSION_STRING*, TELEGRAM_API_ID or TELEGRAM_API_HASH value")
    state = a.state or default_state(a.seat)
    offsets = load_state(state, {int(c): int(o) for c, o in (x.rsplit(":", 1) for x in a.chats)})
    async with TelegramClient(StringSession(ss), int(env["TELEGRAM_API_ID"]),
                              env["TELEGRAM_API_HASH"], flood_sleep_threshold=120) as c:
        return await watch(c, a, offsets, state)


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
