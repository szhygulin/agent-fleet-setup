"""rule-parity.py [--claude DIR] [--codex DIR] [--claude-ref REF] [--codex-ref REF] [--ledger FILE] | --selftest

Checks that the user's rules hold on both sides of this setup: the Claude side (--claude, CLAUDE.md)
and the Codex side (--codex, AGENTS.md). Both default to this checkout, which holds both sides; give
two directories if the sides live in two checkouts. Reads working trees, or a git ref with
--claude-ref / --codex-ref. agents/rules-ledger.tsv holds one row per user ruling: its date, a key,
and per side a "file|verbatim phrase" or "-" with a note saying why.

  1. each row's phrase sits on one line of its file on that side;
  2. every agents/*.md file is byte-identical in both repos;
  3. each SHARED_SECTIONS section is byte-identical in CLAUDE.md and AGENTS.md.

Exit 0 clean, 1 with every mismatch listed. The ledger is read from the --claude tree unless
--ledger names one. --selftest proves each kind of mismatch goes red on fixture trees.
"""
import argparse, os, re, subprocess, sys, tempfile

HEADER = ["date", "key", "claude", "codex", "note"]
SIDES = ("claude", "codex")
LEDGER = "agents/rules-ledger.tsv"
SHARED_SECTIONS = ("## Standing grants",)  # the user's grants; a drift between the twins would widen one side


def section(text, heading):
    """The lines from `heading` up to the next '## ' heading, or None."""
    lines = (text or "").split("\n")
    if heading not in lines:
        return None
    i = lines.index(heading)
    j = next((k for k in range(i + 1, len(lines)) if lines[k].startswith("## ")), len(lines))
    return "\n".join(lines[i:j])


def in_scope(path):
    return path in ("CLAUDE.md", "AGENTS.md") or re.fullmatch(r"agents/[^/]+\.md", path) is not None


def git(root, *args):
    return subprocess.run(["git", "-C", root, *args], capture_output=True, text=True, check=True, timeout=30).stdout


def read_file(root, ref, path):
    if ref:
        return git(root, "show", f"{ref}:{path}")
    with open(os.path.join(root, path), encoding="utf-8") as f:
        return f.read()


def read_tree(root, ref=None):
    """{repo-relative path: text} for CLAUDE.md, AGENTS.md and agents/*.md."""
    if ref:
        paths = git(root, "ls-tree", "-r", "--name-only", ref).split("\n")
    else:
        paths = [p for p in ("CLAUDE.md", "AGENTS.md") if os.path.isfile(os.path.join(root, p))]
        if os.path.isdir(os.path.join(root, "agents")):
            paths += ["agents/" + f for f in os.listdir(os.path.join(root, "agents"))]
    return {p: read_file(root, ref, p) for p in sorted(paths) if in_scope(p)}


def parse_ledger(text):
    """(rows, problems). A row is a dict over HEADER."""
    lines = [l for l in text.split("\n") if l.strip() and not l.startswith("#")]
    if not lines or lines[0].split("\t") != HEADER:
        return [], [f"ledger: first line must be the header {' '.join(HEADER)}"]
    rows, problems, keys = [], [], set()
    for n, line in enumerate(lines[1:], 2):
        f = line.split("\t")
        if len(f) != len(HEADER):
            problems.append(f"ledger row {n}: {len(f)} columns, want {len(HEADER)}")
            continue
        r = dict(zip(HEADER, f))
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", r["date"]):
            problems.append(f"ledger row {n}: bad date {r['date']!r}")
        if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", r["key"]) or r["key"] in keys:
            problems.append(f"ledger row {n}: key {r['key']!r} is not unique kebab-case")
        keys.add(r["key"])
        for s in SIDES:
            if r[s] != "-" and not re.fullmatch(r"[^|]+\|.+", r[s]):
                problems.append(f"ledger {r['key']}: {s} must be '-' or 'file|phrase'")
        if "-" in (r["claude"], r["codex"]) and not r["note"].strip():
            problems.append(f"ledger {r['key']}: one-sided row without a note saying why")
        if r["claude"] == r["codex"] == "-":
            problems.append(f"ledger {r['key']}: names neither side")
        rows.append(r)
    return rows, problems


def check(trees, rows):
    """Mismatches between the ledger rows and {side: tree}, and between the shared agents/*.md files."""
    out = []
    for r in rows:
        for s in SIDES:
            if r[s] == "-" or "|" not in r[s]:
                continue
            path, phrase = r[s].split("|", 1)
            text = trees[s].get(path)
            if text is None:
                out.append(f"{s} {r['key']}: {path} is not in the tree")
            elif not any(phrase in l for l in text.split("\n")):
                out.append(f"{s} {r['key']}: phrase not on a line of {path}: {phrase!r}")
    shared = {p for s in SIDES for p in trees[s] if p.startswith("agents/")}
    for p in sorted(shared):
        a, b = trees["claude"].get(p), trees["codex"].get(p)
        if a != b:
            out.append(f"shared {p}: " + ("missing on the " + ("codex" if b is None else "claude") + " side"
                                          if a is None or b is None else "differs between the repos"))
    for h in SHARED_SECTIONS:
        a, b = section(trees["claude"].get("CLAUDE.md"), h), section(trees["codex"].get("AGENTS.md"), h)
        if a != b:
            out.append(f"shared section {h!r}: " + ("missing in " + ("AGENTS.md" if b is None else "CLAUDE.md")
                                                    if a is None or b is None else "differs between CLAUDE.md and AGENTS.md"))
    return out


def run(claude, codex, claude_ref=None, codex_ref=None, ledger=None):
    trees = {"claude": read_tree(claude, claude_ref), "codex": read_tree(codex, codex_ref)}
    if ledger:
        with open(ledger, encoding="utf-8") as f:
            text = f.read()
    else:
        text = read_file(claude, claude_ref, LEDGER)
    rows, problems = parse_ledger(text)
    return rows, problems + check(trees, rows)


def selftest():
    def tree(root, files):
        for p, t in files.items():
            os.makedirs(os.path.dirname(os.path.join(root, p)), exist_ok=True)
            with open(os.path.join(root, p), "w") as f:
                f.write(t)
    ledger = "\t".join(HEADER) + "\n" + "\n".join("\t".join(r) for r in [
        ("2026-01-01", "alpha", "CLAUDE.md|Rule alpha holds", "AGENTS.md|Alpha rule holds", ""),
        ("2026-01-01", "gamma", "agents/README.md|Contract gamma", "agents/README.md|Contract gamma", ""),
        ("2026-01-02", "beta", "CLAUDE.md|Rule beta", "-", "Codex has no counterpart")]) + "\n"
    base = {
        "claude/CLAUDE.md": "- Rule alpha holds.\n- Rule beta.\n## Standing grants\n- Grant one.\n## Next\n",
        "claude/agents/README.md": "Contract gamma.\n",
        "claude/agents/x.toml": "never read\n",
        "claude/" + LEDGER: ledger,
        "codex/AGENTS.md": "- Alpha rule holds.\n## Standing grants\n- Grant one.\n## Other\n",
        "codex/agents/README.md": "Contract gamma.\n",
    }
    cases = [  # (name, overrides, a substring every red run must report)
        ("clean", {}, None),
        ("phrase drift", {"codex/AGENTS.md": "- Alpha rule now reads otherwise.\n"}, "codex alpha: phrase not on a line"),
        ("rule file gone", {"claude/" + LEDGER: ledger.replace("CLAUDE.md|Rule beta", "agents/gone.md|Rule beta")},
         "claude beta: agents/gone.md is not in the tree"),
        ("one-sided row without a note", {"claude/" + LEDGER: ledger.replace("Codex has no counterpart", "")},
         "one-sided row without a note"),
        ("shared file drift", {"codex/agents/README.md": "Contract gamma.\nCodex-only addition.\n"},
         "shared agents/README.md: differs"),
        ("shared section drift", {"codex/AGENTS.md": "- Alpha rule holds.\n## Standing grants\n- Grant one, widened.\n"},
         "shared section '## Standing grants': differs"),
        ("shared file on one side", {"claude/agents/orchestrator.md": "Orchestrator.\n"}, "shared agents/orchestrator.md: missing on the codex side"),
    ]
    bad = 0
    for name, over, want in cases:
        with tempfile.TemporaryDirectory() as d:
            tree(d, {**base, **over})
            _, problems = run(os.path.join(d, "claude"), os.path.join(d, "codex"))
        ok = (not problems) if want is None else any(want in p for p in problems)
        print(f"{'OK  ' if ok else 'FAIL'} {name}: {problems or 'clean'}")
        bad += not ok
    print("selftest OK: the clean fixture passes and every mismatch goes red" if not bad
          else f"selftest BROKEN: {bad} case(s) did not behave")
    return 1 if bad else 0


def main(argv):
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap = argparse.ArgumentParser(description="Check the user-rule ledger and the shared agents files across both sides of the setup.")
    ap.add_argument("--claude", default=here)
    ap.add_argument("--codex", default=here)
    ap.add_argument("--claude-ref")
    ap.add_argument("--codex-ref")
    ap.add_argument("--ledger")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return selftest()
    rows, problems = run(a.claude, a.codex, a.claude_ref, a.codex_ref, a.ledger)
    for p in problems:
        print(p)
    print(f"rule-parity: {len(rows)} ledger rows, {len(problems)} mismatch(es)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
