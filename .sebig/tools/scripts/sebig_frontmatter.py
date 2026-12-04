"""sebig 0.0.5 frontmatter rules, in one place (decision R5DU).

Imported by frontmatter-migrate and the Python scripts. spec-validate runs
`python3 tools/scripts/sebig_frontmatter.py validate`, which prints one
`LEVEL|file|message` line per result.

Rules implemented here:
  R5D1 aliases key          R5D2 typed fields        R5D3/R5D9 echo tags
  R5D4/R5DJ superseding     R5D5 old shape and nag   R5D6 local/bare/legacy types
  R5D7 derived_from
"""

import os
import re
import sys
from pathlib import Path

# ---------------------------------------------------------------- types (R5D6)

SEBIG_TYPES = {
    "spec", "concept", "narrative", "guide", "protocol", "check",
    "alternative-how", "alternative-corpus", "trigger-how", "trigger-corpus",
    "decision-how", "decision-corpus", "todo", "question-how", "question-corpus",
    "finding-how", "finding-corpus", "runbook", "contract", "index",
    "job", "session", "project",
}
LEGACY_TYPES = {"session-note": "session"}          # mapped mechanically
BARE_TYPES = {                                     # mapped by the agent's type map
    "decision": "decision", "adr": "decision", "alternative": "alternative",
    "trigger": "trigger", "finding": "finding", "question": "question",
}

# ------------------------------------------------------- typed fields (R5D2)

AUTHORITY = ["ruled-by-person", "judgement-by-agent"]
AUTHORITY_ALIASES = {"decided-by-agent": "judgement-by-agent"}
PRIORITY = ["high", "medium", "low"]
SEVERITY = ["low", "medium", "high", "critical"]
CATEGORY = ["investigation", "anomaly", "pattern", "concern", "opportunity"]
TYPED_ORDER = ["authority", "status", "priority", "severity", "category"]

# base type -> {field: (allowed values, required)}
FIELDS = {
    "decision": {"authority": (AUTHORITY, True)},
    "job": {"status": (["open", "in-progress", "done", "blocked"], True),
            "priority": (PRIORITY, True)},
    "todo": {"status": (["open", "done"], False), "priority": (PRIORITY, False)},
    "session": {"status": (["planned", "active", "completed"], True)},
    "finding": {"status": (["open", "review", "resolved", "archived"], True),
                "severity": (SEVERITY, True), "category": (CATEGORY, True)},
    "project": {"status": (["active", "archived"], False)},
}
# Decisions carry no status; these values mean "in force" and are dropped.
DECISION_STATUS_IN_FORCE = {"accepted", "settled", "active", "adopted"}

# ---------------------------------------------------------- echo tags (R5D9)

ALWAYS_DROP = {"subject-matter", "meta-procedure", "domain"}
ECHO_BY_BASE = {
    "decision": {"decision"}, "alternative": {"alternative", "rejected"},
    "trigger": {"trigger", "review"}, "index": {"index", "completed", "planned"},
}


def base_type(t):
    t = t or ""
    for suf in ("-how", "-corpus"):
        if t.endswith(suf):
            return t[: -len(suf)]
    return LEGACY_TYPES.get(t, t)


def echo_tags(t):
    b = base_type(t)
    return {t, b} | ECHO_BY_BASE.get(b, set())


def fields_for(t):
    """Typed fields for type t; authority is optional on every type."""
    f = dict(FIELDS.get(base_type(t), {}))
    f.setdefault("authority", (AUTHORITY, False))
    return f


# --------------------------------------------------------------- config

def read_toml(p):
    """Parsed TOML from path p, or None when tomllib is missing (Python < 3.11)."""
    try:
        import tomllib
    except ImportError:
        return None
    with open(p, "rb") as f:
        return tomllib.load(f)


def conf(root="."):
    """.sebig.conf as a dict (decision R5E2).

    Keys: local_types (from [types] local, or the 0.0.4 top-level
    local_types string, which sets legacy_local_types), base, raw (the whole
    parsed TOML; without tomllib, the top-level keys and [layout] the line
    parser found). The folders are in layout()."""
    out = {"local_types": [], "base": ".sebig",
           "legacy_local_types": False, "raw": {}}
    p = Path(root) / ".sebig.conf"
    if not p.exists():
        return out
    try:
        raw = read_toml(p)
    except Exception:
        raw = None
    if raw is not None:
        out["raw"] = raw
        out["base"] = str(raw.get("base") or ".sebig").rstrip("/") or "."
        lt = (raw.get("types") or {}).get("local")
        if isinstance(lt, list):
            out["local_types"] = [str(x) for x in lt]
        elif "local_types" in raw:
            out["legacy_local_types"] = True
            v = raw["local_types"]
            items = v if isinstance(v, list) else str(v).split(",")
            out["local_types"] = [x.strip() for x in items if x.strip()]
        return out
    # No tomllib, or not valid TOML: the 0.0.4 line format, plus [layout].
    table = ""
    for line in p.read_text().splitlines():
        t = re.match(r'\s*\[([^\]]+)\]', line)
        if t:
            table = t.group(1).strip()
            continue
        m = re.match(r'\s*([A-Za-z_]+)\s*=\s*(.*?)\s*$', line)
        if not m or line.lstrip().startswith("#"):
            continue
        k, v = m.group(1), m.group(2)
        if table == "layout" and k in LAYOUT_KEYS:
            out["raw"].setdefault("layout", {})[k] = re.sub(r'\s*#.*$', '', v).strip('"')
            continue
        if table:
            continue
        if k == "docs_dir":
            out["raw"]["docs_dir"] = re.sub(r'\s*#.*$', '', v).strip('"')
        elif k == "base":
            out["base"] = v.strip('"').rstrip("/") or "."
        elif k == "local_types":
            out["legacy_local_types"] = True
            v = v.strip("[]")
            out["local_types"] = [x.strip().strip('"\'') for x in v.split(",") if x.strip().strip('"\'')]
    return out


# ------------------------------------------------------- layout (12O9, 804Y, DFHE)
#
# docs/                 what we are working on      [layout] docs
#   corpus/             the content                 [layout] corpus
#   records/            -corpus records
# tools/                how we work                 [layout] tools
#   meta/ checks/       hows (guide, protocol; check)
#   records/            -how records
#   work/               sessions, jobs, projects, todos

LAYOUT_KEYS = {"docs": "docs", "corpus": "corpus", "tools": "tools"}
RECORD_BASES = ("decision", "alternative", "trigger", "finding", "question")
WORK_TYPES = ("session", "job", "project", "todo")


def layout(root="."):
    """Folders of the layout, relative to the repo root.

    Keys: docs, corpus, docs_records, tools, meta, checks, scripts, agents,
    tools_records, work, base, legacy. `legacy` is the 0.0.5 corpus folder
    (`docs_dir` in .sebig.conf) while a repo has not migrated, else None."""
    c = conf(root)
    lay = c["raw"].get("layout") or {}
    name = {k: str(lay.get(k) or d).strip("/") or d for k, d in LAYOUT_KEYS.items()}
    docs, tools = name["docs"], name["tools"]
    legacy = c["raw"].get("docs_dir")
    if not legacy and (Path(root) / "docs/graph").is_dir():
        legacy = "docs/graph"           # 0.0.4 default when docs_dir was not set
    legacy = str(legacy).rstrip("/") if legacy else None
    return {
        "docs": docs, "corpus": f"{docs}/{name['corpus']}", "docs_records": f"{docs}/records",
        "tools": tools, "meta": f"{tools}/meta", "checks": f"{tools}/checks",
        "scripts": f"{tools}/scripts", "agents": f"{tools}/agents",
        "tools_records": f"{tools}/records", "work": f"{tools}/work",
        "base": c["base"], "legacy": legacy,
    }


def note_dirs(root=".", base=False):
    """The folders that hold notes, in scan order: the layout's note folders,
    the legacy corpus folder while it is set, and with base=True sebig's own
    hows in the base (when the base is not the repo itself)."""
    L = layout(root)
    out = [L[k] for k in ("corpus", "docs_records", "tools_records", "work", "meta", "checks")]
    if L["legacy"] and L["legacy"] not in out:
        out.append(L["legacy"])
    if base and L["base"] != ".":
        out += [f"{L['base']}/tools/meta", f"{L['base']}/tools/checks"]
    return out


def homes(t, L):
    """The folders a note of type t belongs in; the first is where new notes go.
    An index lives with what it indexes (DFHE): content or work."""
    if t == "check":
        return [L["checks"]]
    if t in ("guide", "protocol"):
        return [L["meta"]]
    if t in WORK_TYPES:
        return [L["work"]]
    if t == "index":
        return [L["corpus"], L["work"]]
    for b in RECORD_BASES:
        if t == f"{b}-how":
            return [L["tools_records"]]
        if t == f"{b}-corpus":
            return [L["docs_records"]]
    return [L["corpus"]]


def home_of(n, L):
    """Where note n belongs: the home of its type; an index of sessions or
    other work notes goes to the work folder."""
    h = homes(n.type, L)
    if n.type == "index":
        src = " ".join(n.list("generated_from")) + " " + " ".join(n.list("aliases"))
        if re.search(r'session|job|project|todo', src, re.I):
            return L["work"]
    return h[0]


def in_home(n, L, root="."):
    rel = os.path.relpath(n.path, root)
    return any(rel == h or rel.startswith(h + "/") for h in homes(n.type, L))


def find_note(nid, root=".", base=True):
    """Path of the note with this id, wherever it lives, or None."""
    for d in note_dirs(root, base=base):
        p = Path(root) / d
        if not p.exists():
            continue
        for dirpath, _, files in os.walk(p, followlinks=True):
            if f"{nid}.md" in files:
                return Path(dirpath) / f"{nid}.md"
    return None


# ------------------------------------------------------------- parsing

KEY_RE = re.compile(r'^([A-Za-z_][\w-]*):(.*)$')
ITEM_RE = re.compile(r'"([^"]*)"|\'([^\']*)\'|([^,\s][^,]*)')


def _unquote(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "\"'":
        return s[1:-1]
    return re.sub(r'\s+#.*$', "", s).strip()


class Entry:
    def __init__(self, key, lines):
        self.key, self.lines = key, lines

    def value(self):
        """str for a scalar, list for a list, None for anything else (maps, comments)."""
        if self.key is None:
            return None
        rest = KEY_RE.match(self.lines[0]).group(2).strip()
        if rest.startswith("["):
            inner = rest[1:rest.rfind("]")] if "]" in rest else rest[1:]
            return [a or b or c.strip() for a, b, c in ITEM_RE.findall(inner)]
        if rest == "":
            items = [l for l in self.lines[1:] if l.strip()]
            if items and all(l.lstrip().startswith("- ") or l.strip() == "-" for l in items):
                return [_unquote(l.strip()[1:]) for l in items]
            return None if items else ""
        return _unquote(rest)

    def inline(self):
        return KEY_RE.match(self.lines[0]).group(2).strip().startswith("[")


def scalar(key, v):
    return Entry(key, [f'{key}: "{v}"'])


def listing(key, items, inline=False):
    if inline or not items:
        return Entry(key, [f'{key}: [' + ", ".join(f'"{x}"' for x in items) + "]"])
    return Entry(key, [f"{key}:"] + [f'  - "{x}"' for x in items])


class Note:
    def __init__(self, path, root=".", text=None):
        self.path = Path(path)
        self.rel = os.path.relpath(self.path, root)
        self.text = self.path.read_text(errors="replace") if text is None else text
        m = re.match(r'---\n(.*?\n)?---(\n|$)', self.text, re.S)
        self.ok = bool(m)
        self.entries = []
        if not m:
            self.body = self.tail = self.text
            return
        self.tail = self.text[m.end() - len(m.group(2)):]   # from the newline after the closing ---
        self.body = self.text[m.end():]
        cur = None
        for line in (m.group(1) or "").split("\n")[:-1]:
            km = KEY_RE.match(line)
            if km:
                cur = Entry(km.group(1), [line])
                self.entries.append(cur)
            elif cur is not None and (line.startswith((" ", "\t", "-")) or line.strip() == ""):
                cur.lines.append(line)
            else:
                cur = None
                self.entries.append(Entry(None, [line]))

    def entry(self, k):
        return next((e for e in self.entries if e.key == k), None)

    def get(self, k):
        e = self.entry(k)
        return e.value() if e else None

    def has(self, k):
        return self.entry(k) is not None

    def list(self, k):
        v = self.get(k)
        if v is None or v == "":
            return []
        return v if isinstance(v, list) else [v]

    @property
    def id(self):
        return self.get("id") or self.path.stem

    @property
    def type(self):
        return self.get("type") or ""

    def first_alias(self):
        a = self.list("aliases") or self.list("alias")
        return a[0] if a else self.path.stem

    def render(self):
        lines = [l for e in self.entries for l in e.lines]
        return "---\n" + "".join(l + "\n" for l in lines) + "---" + self.tail


def set_status(n, value, drop=()):
    """Set the typed status field (R5D2) and remove status words from tags."""
    words = set(drop) | {value}
    t = n.entry("tags")
    if t is not None and any(w in words for w in n.list("tags")):
        n.entries[n.entries.index(t)] = listing("tags", [w for w in n.list("tags") if w not in words],
                                                 inline=t.inline())
        t = n.entry("tags")
    s = n.entry("status")
    if s is not None:
        n.entries[n.entries.index(s)] = scalar("status", value)
    else:
        anchor = t or n.entry("aliases") or n.entry("type")
        n.entries.insert(n.entries.index(anchor) + 1, scalar("status", value))


def ids_in(v):
    """Note ids named by a frontmatter value: bare ids, [[id]], [[path/id|label]]."""
    out = []
    for x in (v if isinstance(v, list) else [v] if v else []):
        m = re.search(r'(\d{12}-[A-Z0-9]{4})', x or "")
        if m:
            out.append(m.group(1))
    return out


# ------------------------------------------------------------- scanning

def corpus_files(root=".", follow_links=True):
    """Markdown files in the repo's note folders (note_dirs).
    follow_links=False skips anything reached through a symlink (writers, R5DK)."""
    root = Path(root)
    real_root = os.path.realpath(root)
    out = []
    for d in note_dirs(root):
        p = root / d
        if not p.exists():
            continue
        for dirpath, _, files in os.walk(p, followlinks=follow_links):
            for f in files:
                if not f.endswith(".md"):
                    continue
                fp = Path(dirpath) / f
                if not follow_links and \
                        os.path.realpath(fp) != os.path.join(real_root, os.path.relpath(fp, root)):
                    continue  # reached through a symlink, e.g. into .sebig/
                out.append(fp)
    return sorted(set(out))


def load(root=".", follow_links=True):
    return [n for n in (Note(f, root) for f in corpus_files(root, follow_links)) if n.ok]


# ---------------------------------------------------------- old shape (R5D5)

def old_shape_reasons(n):
    r = []
    if n.has("alias"):
        r.append("has alias:")
    if n.type in LEGACY_TYPES:
        r.append(f"legacy type {n.type}")
    if n.type in BARE_TYPES:
        r.append(f"bare type {n.type}")
    fields = fields_for(n.type)
    for w in n.list("tags"):
        for f, (vals, _) in fields.items():
            if w in vals or (f == "authority" and w in AUTHORITY_ALIASES):
                r.append(f"{f} word in tags: {w}")
    return r


def old_shape_count(notes):
    return sum(1 for n in notes if old_shape_reasons(n))


NAG = ("sebig: {n} note(s) still in the pre-0.0.5 frontmatter shape; "
       "run tools/scripts/frontmatter-migrate (decision R5D5)")


def nag(root="."):
    """Print the nag to stderr while old-shape notes remain. Never fails."""
    try:
        c = old_shape_count(load(root, follow_links=False))
    except Exception:
        return
    if c:
        print(NAG.format(n=c), file=sys.stderr)
    try:
        if conf(root)["legacy_local_types"]:
            print(LOCAL_TYPES_NAG, file=sys.stderr)
    except Exception:
        pass


def recompile_agents(root="."):
    """Recompile AGENTS.md after a session script changed state, in a stateful
    repo that uses agents-compile (decisions R5DN, R5DA). A hand-written
    AGENTS.md is left alone (R5EK). Never fails the calling script."""
    import subprocess
    try:
        raw = conf(root)["raw"]
        agents = raw.get("agents")
        if not isinstance(agents, dict) or agents.get("state", "stateful") != "stateful":
            return
        a = Path(root) / "AGENTS.md"
        if a.exists() and "> Compiled by `agents-compile`" not in a.read_text(errors="replace"):
            return
        r = subprocess.run([str(Path(__file__).resolve().parent / "agents-compile"), "--write"],
                           cwd=root, capture_output=True, text=True)
        if r.returncode:
            print(f"agents-compile failed; AGENTS.md not updated:\n{r.stderr or r.stdout}", file=sys.stderr)
        elif "Wrote AGENTS.md" in r.stdout:
            print("Recompiled AGENTS.md")
    except Exception as e:
        print(f"agents-compile not run: {e}", file=sys.stderr)


LOCAL_TYPES_NAG = ('sebig: .sebig.conf still has the 0.0.4 local_types line; '
                   'move it to [types] local = [...] (decision R5E2)')


# ------------------------------------------------------ bare-id links (804Y)

QUALIFIED_LINK_RE = re.compile(r'\[\[[^\]|]*/(\d{12}-[A-Z0-9]{4})(\.md)?(?=[\]|])')
CODE_SPAN_RE = re.compile(r'`[^`]*`')


def bare_link_rewrite(text):
    """Rewrite [[<folder>/<id>]] and [[<folder>/<id>|label]] to [[<id>...]].
    Fenced code and inline code are left alone. Returns (new text, count)."""
    out, n, fence = [], 0, None
    for line in text.split("\n"):
        m = re.match(r'^\s*(```|~~~)', line)
        if m:
            fence = None if fence == m.group(1) else (fence or m.group(1))
        elif fence is None and "[[" in line:
            parts, last = [], 0
            for cm in CODE_SPAN_RE.finditer(line):
                parts.append((line[last:cm.start()], True))
                parts.append((cm.group(0), False))
                last = cm.end()
            parts.append((line[last:], True))
            done = []
            for seg, live in parts:
                if live:
                    seg, k = QUALIFIED_LINK_RE.subn(lambda mm: "[[" + mm.group(1), seg)
                    n += k
                done.append(seg)
            line = "".join(done)
        out.append(line)
    return "\n".join(out), n


# ------------------------------------------------------------ migration

def read_type_map(path):
    m = {}
    for line in Path(path).read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split()
        if len(parts) >= 2:
            m[parts[0]] = parts[1]
    return m


def suggest_type(n):
    b = BARE_TYPES.get(n.type)
    if not b:
        return None
    tags = n.list("tags")
    if "meta-procedure" in tags or n.rel.startswith("tools" + os.sep):
        return f"{b}-how"
    if "subject-matter" in tags:
        return f"{b}-corpus"
    return None


def migrate(n, type_map, local_types):
    """Return (changes, checks, skip_reason). Mutates n.entries only when not skipped."""
    changes, checks = [], []
    known = SEBIG_TYPES | set(local_types)

    # type
    t = n.type
    new_t = type_map.get(n.id)
    if new_t is None:
        if t in LEGACY_TYPES:
            new_t = LEGACY_TYPES[t]
        elif t in BARE_TYPES:
            return changes, checks, f'bare type "{t}" has no type-map entry'
        elif t not in known:
            return changes, checks, f'unknown type "{t}": declare it in local_types or map it'
    if new_t is not None and new_t not in known:
        return changes, checks, f'type-map gives "{new_t}", which is not a sebig or local type'
    eff_t = new_t or t
    fields = fields_for(eff_t)

    # tags
    tags_e = n.entry("tags")
    tags = n.list("tags")
    keep, typed = [], {}
    for f in fields:
        v = n.get(f)
        if isinstance(v, str) and v:
            typed[f] = v
    from_tags = {}
    echoes = echo_tags(eff_t) | echo_tags(t)
    for w in tags:
        if w in ALWAYS_DROP or w in echoes:
            changes.append(f'tags: drop "{w}"')
            continue
        hit = None
        for f, (vals, _) in fields.items():
            if w in vals:
                hit = (f, w)
            elif f == "authority" and w in AUTHORITY_ALIASES:
                hit = (f, AUTHORITY_ALIASES[w])
        if hit is None:
            keep.append(w)
            if any(w in vals for fl in FIELDS.values() for vals, _ in fl.values()) or w in AUTHORITY_ALIASES:
                checks.append(f'"{w}" kept as a subject word ({eff_t} has no field for it)')
            continue
        f, v = hit
        if f in from_tags and from_tags[f] != v:
            return [], [], f'two {f} words in tags: {from_tags[f]}, {v}'
        from_tags[f] = v
    for f, v in from_tags.items():
        if f in typed and typed[f] != v:
            return [], [], f'{f}: "{typed[f]}" in the field but "{v}" in tags'

    # decision status
    drop_keys = []
    if base_type(eff_t) == "decision" and n.has("status"):
        s = n.get("status")
        if isinstance(s, str) and s.lower() in DECISION_STATUS_IN_FORCE:
            drop_keys.append("status")
            changes.append(f'drop status: "{s}" (decisions carry no status, R5D2)')
        else:
            return [], [], f'decision has status "{s}": express it with superseded_by or remove it by hand'
    if n.has("status") and "status" in fields and isinstance(n.get("status"), str):
        sv = n.get("status")
        if sv and sv not in fields["status"][0] and sv not in from_tags.values():
            return [], [], f'status "{sv}" is not in the {base_type(eff_t)} list'

    # required fields
    for f, (vals, req) in fields.items():
        if req and f not in typed and f not in from_tags:
            return [], [], f"no {f} in the field or in tags; set {f} by hand"

    # empty superseding lists
    for k in ("supersedes", "superseded_by"):
        if n.has(k) and n.list(k) == [] and n.get(k) is not None:
            drop_keys.append(k)
            changes.append(f"drop empty {k}")

    # --- apply
    if new_t and new_t != t:
        i = n.entries.index(n.entry("type"))
        n.entries[i] = scalar("type", new_t)
        changes.insert(0, f"type: {t} -> {new_t}")
    a, aa = n.entry("alias"), n.entry("aliases")
    if a is not None:
        if aa is not None:
            merged = n.list("aliases") + [x for x in n.list("alias") if x not in n.list("aliases")]
            n.entries[n.entries.index(aa)] = listing("aliases", merged)
            n.entries.remove(a)
            changes.append("alias merged into aliases")
        else:
            n.entries[n.entries.index(a)] = listing("aliases", n.list("alias"), inline=a.inline())
            changes.append("alias -> aliases")
    n.entries = [e for e in n.entries if e.key not in drop_keys]
    if tags_e is not None and keep != tags:
        idx = n.entries.index(tags_e)
        n.entries[idx] = listing("tags", keep, inline=tags_e.inline())
        tags_e = n.entries[idx]
    anchor = tags_e if tags_e is not None else (n.entry("aliases") or n.entry("type"))
    pos = n.entries.index(anchor) + 1
    for f in TYPED_ORDER:
        if f in from_tags and f not in typed:
            n.entries.insert(pos, scalar(f, from_tags[f]))
            pos += 1
            changes.append(f'{f}: "{from_tags[f]}" (from tags)')
        elif f in from_tags:
            changes.append(f'tags: drop "{from_tags[f]}" (already in {f})')
    return changes, checks, None


# ------------------------------------------------------------ validation

def _strip_body(b):
    b = re.sub(r'<!-- GENERATED:START:.*?<!-- GENERATED:END:[^>]*-->', "", b, flags=re.S)
    b = re.sub(r'<!-- DEAD:.*?<!-- /DEAD -->', "", b, flags=re.S)
    b = re.sub(r'```.*?```', "", b, flags=re.S)
    return re.sub(r'`[^`\n]*`', "", b)


RECORD_BASES = {"decision", "alternative", "trigger", "finding", "session"}


def validate(root="."):
    """Yield (level, file, message). Covers R5D1, R5D2, R5D4/R5DJ, R5D6, R5D7, R5D9."""
    cfg = conf(root)
    known = SEBIG_TYPES | set(cfg["local_types"])
    notes = load(root, follow_links=True)
    by_id = {n.id: n for n in notes}
    sebig_ids = set()
    inst = Path(root) / ".sebig"
    if inst.is_dir():
        for p in inst.rglob("*.md"):
            m = re.match(r'(\d{12}-[A-Z0-9]{4})\.md$', p.name)
            if m:
                sebig_ids.add(m.group(1))

    for n in notes:
        f = n.rel
        old = old_shape_reasons(n)
        # required keys (R5D1)
        for k in ("id", "type"):
            if not n.get(k):
                yield "FAIL", f, f"Missing {k}"
        if n.has("alias") and n.has("aliases"):
            yield "FAIL", f, "has both alias and aliases (R5D1)"
        if not (n.list("aliases") or n.list("alias")):
            yield "FAIL", f, "Missing aliases"
        if not n.list("tags") and not n.has("tags"):
            yield "FAIL", f, "Missing tags"
        # types (R5D6)
        t = n.type
        if t and t not in known and t not in LEGACY_TYPES and t not in BARE_TYPES:
            yield "FAIL", f, f"Invalid type: {t} (not a sebig type or in local_types)"
        if old:
            continue  # old-shape notes are covered by the nag
        # typed fields (R5D2)
        for fld, (vals, req) in fields_for(t).items():
            v = n.get(fld)
            if v is None or v == "":
                if req:
                    yield "FAIL", f, f"Missing {fld} ({base_type(t)})"
            elif not isinstance(v, str) or v not in vals:
                yield "FAIL", f, f"{fld}: {v!r} not in {'|'.join(vals)}"
        if base_type(t) == "decision" and n.has("status"):
            yield "FAIL", f, "decisions carry no status (R5D2)"
        # echo tags (R5D9)
        for w in n.list("tags"):
            if w in ALWAYS_DROP or w in echo_tags(t):
                yield "WARN", f, f'tag "{w}" repeats the type or is a dropped tag (R5D9)'

    # superseding, two-way (R5D4) and stale references (R5DJ)
    superseded = set()
    for n in notes:
        for k, rk in (("supersedes", "superseded_by"), ("superseded_by", "supersedes")):
            for tid in ids_in(n.list(k)):
                if k == "superseded_by":
                    superseded.add(n.id)
                tgt = by_id.get(tid)
                if tgt is None and tid in sebig_ids:
                    continue  # sebig's note in the base cannot point back (R5F5)
                if tgt is None:
                    yield "FAIL", n.rel, f"{k}: {tid} does not exist"
                elif n.id not in ids_in(tgt.list(rk)):
                    yield "FAIL", n.rel, f"{k}: {tid}, but {tid} has no {rk}: {n.id}"
    if superseded:
        for n in notes:
            b, t = base_type(n.type), n.type
            if b in RECORD_BASES:
                continue
            if b in ("job", "todo") and (n.get("status") == "done" or "done" in n.list("tags")):
                continue
            chain = set(ids_in(n.list("supersedes"))) | set(ids_in(n.list("superseded_by")))
            for tid in sorted(set(re.findall(r'\[\[[^\]|]*?(\d{12}-[A-Z0-9]{4})', _strip_body(n.body)))):
                if tid in superseded and tid not in chain and tid != n.id:
                    yield "WARN", n.rel, f"links {tid}, which is superseded (R5DJ)"

    # decisions: on hows (R5EG). An id found in this repo must be a decision;
    # an id not found refers to sebig's history and is not checked.
    for n in notes:
        for tid in ids_in(n.list("decisions")):
            tgt = by_id.get(tid)
            if tgt is not None and base_type(tgt.type) != "decision":
                yield "FAIL", n.rel, f"decisions: {tid} is a {tgt.type}, not a decision (R5EG)"

    # derived_from (R5D7)
    for n in notes:
        df, dv = n.get("derived_from"), n.get("derived_from_version")
        if dv and not df:
            yield "FAIL", n.rel, "derived_from_version without derived_from (R5D7)"
        if not df:
            continue
        for tid in ids_in(df) or [None]:
            if tid is None:
                yield "FAIL", n.rel, f"derived_from: {df!r} names no note id (R5D7)"
            elif tid in sebig_ids:
                if not (isinstance(dv, str) and re.fullmatch(r'\d+\.\d+\.\d+', dv)):
                    yield "FAIL", n.rel, f"derived_from a sebig note ({tid}) needs derived_from_version (R5D7)"
            elif tid not in by_id:
                yield "FAIL", n.rel, f"derived_from: {tid} does not exist (R5D7)"

    # the folder follows the type (12O9, DFHE)
    yield from validate_layout(notes, root)


def validate_layout(notes, root="."):
    """WARN per note outside its type's home; one WARN for the notes still in
    the legacy corpus folder, which layout-migrate moves."""
    L = layout(root)
    legacy = 0
    for n in notes:
        if not n.type or in_home(n, L, root):
            continue
        rel = os.path.relpath(n.path, root)
        if L["legacy"] and (rel + "/").startswith(L["legacy"] + "/"):
            legacy += 1
            continue
        yield "WARN", n.rel, f"{n.type} note belongs in {' or '.join(homes(n.type, L))} (12O9)"
    if legacy:
        yield "WARN", L["legacy"], (f"{legacy} note(s) still in the 0.0.5 corpus folder: "
                                    "run layout-migrate (DFHE)")


def main(argv):
    if len(argv) >= 2 and argv[1] == "validate":
        for level, f, msg in validate("."):
            print(f"{level}|{f}|{msg}")
        return 0
    if len(argv) >= 2 and argv[1] == "counts":
        import json
        counts = {f: {} for f in TYPED_ORDER}
        for n in load(".", follow_links=True):
            for f in TYPED_ORDER:
                v = n.get(f)
                if isinstance(v, str) and v:
                    counts[f][v] = counts[f].get(v, 0) + 1
        print(json.dumps(counts))
        return 0
    if len(argv) >= 2 and argv[1] == "nag":
        nag(".")
        return 0
    print("Usage: sebig_frontmatter.py validate|counts|nag", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
