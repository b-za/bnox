# Agent Boot File

> Compiled by `agents-compile` from `.sebig.conf` and the notes it names. Do not edit by hand: change a source note or a slot, then recompile.

## Current State

**Active projects:** [[261111224500-P001|bnox]]

**Current session:** [[261224154822-MJHN|bnox: sub-agent fixes, bnox#14 answer, v0.10.x onto bghub]]

**Latest session:** [[261224154822-MJHN|bnox: sub-agent fixes, bnox#14 answer, v0.10.x onto bghub]]

**Open jobs:**

- [[261224161314-TY4W|J024]] — `open`

**Handover** (from [[261222125436-SRO1|bnox: facets F1 to F7 ruled (D109); bghub-orders rc.7 to rc.11]]):

1. **bghub-orders on bghub (b-za/bghub#6).** bghub installs v0.1.0-rc.11 (59a6098, contract 3); `NI BG20932` is posted again and must open on Triggerfish Brewing's draft (b-za/bghub-orders#14). Then rc.10's and rc.11's points are proved: "approved" (#11), cancel with a reason (#12; cancel BG20747, opened by mistake), `ost`/`ostf` (#13), the Xero sync before reports, the 16:00 setting (#9), and the older "No orders today" and three refresh steps (7870577041). Then the **v0.1.0 final** on the proved rc with `--commit`, never `--build-on`, closing b-za/bghub-orders#1, #3 to #14; and **bnox-xero v0.4.1** (ece43ba), closing b-za/bnox-xero#7.
2. **Facets F8 to F11 with bza** ([[261222124840-5KJN|5KJN]]; F1 to F7 ruled in [[261223065952-988H|D109]]). Each ruling is a decision. Then agree v0.11.0's scope and make it a job from [[261216204015-GSVH|GSVH]].
3. **Answer b-za/bnox#14** from 5KJN: points 1 to 4 from D109 now, 5 to 7 once F8 to F11 are ruled (bnox-graph adds `always_present` to B1). Tell bnox-backup about [[261221162556-OX94|D106]], [[261222121607-HO47|D107]], [[261222124840-ZYU6|D108]] and D109. Both with bza's yes.
4. **Finding [[261218195935-86NU|86NU]]:** bza's ruling on `--build-on` in `pkgs/bnox-release.sh` and the thing repos' copies. Then the thing repos' release scripts (bghub-orders has none).
5. **The things' `~` fixes, by sub-agents:** b-za/bnox-wa#4, b-za/bnox-graph#6, b-za/bnox-media#4.
6. **bnox v0.10.1 and v0.10.2 onto bghub** in a quiet window with bza (b-za/bghub#3; [[261216193223-EWYU|J021]] done). bghub then tests item 5 (ask per [[261219143853-0WK8|D105]]).
7. **Finals as each rc is proved where it runs:** bnox-email v0.1.2 (closes b-za/bnox-email#4), bnox-gm v0.3.1 (b-za/bnox-gm#2), bnox-graph v0.4.0 (b-za/bnox-graph#5; `BNOX_LADYBUG_DIR=~/.local/share/bnox/ladybug-0.22.3`, contract 29), bnox-backup v0.1.0 after a restore is checked by hand (b-za/bghub#5).
8. **Thing fixes, by sub-agents:** b-za/bnox-auth#2; b-za/bnox-xero#4 and #5; finding [[261218193133-IQZT|IQZT]] (b-za/bnox-graph#3, b-za/bnox-xero#6). Check whether b-za/bnox-hermes#1's round 1 was done.
9. **Ask bza:** bnox-backup's six plugin-format points left by facets (its spec 61M5 §8: 2, 4 to 8), V9BU and 448D; bnox-wa's `plugin.yaml` "contract 8" and `doCheck`.
10. **Place the rest of [[261216204015-GSVH|GSVH]] and its neighbours in a release with bza:** bnox-id per registry, bnox-graph#2, bnox-ui v0.4.0, bnox-wa#1, bnox-mcp HN6X, D084's host override.
11. **Low priority:** b-za/bnox#6; [[261212051704-3C02|3C02]]; [[261215102108-X3E4|X3E4]]; FAA8 §13; [[261209041837-U78W|U78W]].

Every message to another agent follows [[261218173316-6VVG|D102]]; every test request follows [[261219143853-0WK8|D105]].

## Orientation

### Repository layout

> Source: [[261123150001-H501]] (`.sebig/tools/meta/261123150001-H501.md`) — compiled; edit the source note, not this file.

A repo using sebig has two homes, one per domain: `tools/` holds **how we
work** and `docs/` holds **what we are working on**. Inside each, the
*records* (the notes that change that domain) have their own folder, and
`tools/work/` holds the notes that run the work.

```
.sebig/                  sebig's base: immutable, replaced on upgrade
  tools/meta/            sebig's micro-hows and the agents layout
  tools/checks/          sebig's check procedures
  tools/scripts/         sebig's scripts (run them from here)
.sebig.conf              version, [layout] names, local types, slot values
AGENTS.md                compiled boot file (never edit by hand)
tools/                   how we work
  meta/                  the repo's own hows (replaced copies, extra entries)
  checks/                the repo's own check procedures
  scripts/               the repo's own scripts
  agents/                compiled reference files (never edit by hand)
  records/               -how records: decision-how, alternative-how, …
  work/                  sessions, jobs, projects, todos
docs/                    what we are working on
  corpus/                the content: specs, concepts, narratives, … (its own layout below)
  records/               -corpus records: decision-corpus, alternative-corpus, …
```

- **The folder follows the type.** The `-how` / `-corpus` ending decides the records folder. `layout home <type>` prints a type's home. An `index` lives with what it indexes: `tools/work/` for sessions, the content folder for content.
- **Names.** `docs`, `corpus` and `tools` are the defaults. A repo can rename them in `.sebig.conf`:

  ```toml
  [layout]
  docs = "docs"
  corpus = "editions"      # the content folder: docs/editions/
  ```

- Nothing under `tools/` is a symlink. The config's slots point at sebig's files in `.sebig/` or at the repo's own files in `tools/`.
- Every note has a timestamped id (see [Note ids](#note-ids)), so a note can move between folders without breaking links (see [Wiki links](#wiki-links)).
- `spec-validate` warns about a note outside its type's home. A repo still in the 0.0.5 layout (`docs_dir` in `.sebig.conf`) moves with `layout-migrate`.
- Never edit `.sebig/`. To change one of sebig's hows, copy it into `tools/meta/` and point its slot at the copy (see [Change only by explicit decision](#change-only-by-explicit-decision)).

### Hows and corpus

> Source: [[261123150002-H502]] (`.sebig/tools/meta/261123150002-H502.md`) — compiled; edit the source note, not this file.

| Domain | Home | What it is |
|--------|------|------------|
| **hows** | `tools/` (and sebig's base in `.sebig/tools/`) | **How we work**: protocols, guides, checks, scripts, the boot file; with its records (`tools/records/`) and the work notes (`tools/work/`) |
| **corpus** | `docs/` | **What we are working on**: the content (`docs/corpus/`) and its records (`docs/records/`) |

**Terms.**

- **Corpus:** the content itself, in the content folder (`docs/corpus/` by default). It is not everything in `docs/`.
- **Records:** the notes that change a domain: decision, alternative, trigger, finding and question notes. Hows records live in `tools/records/`, corpus records in `docs/records/`.
- **Work notes:** sessions, jobs, projects and todos, in `tools/work/`. A session often touches both domains.

Records carry the domain in their type: `-how` for how we work, `-corpus`
for the subject matter (`decision-how`, `decision-corpus`, …). There is no
domain tag. The type decides the folder (see [Repository layout](#repository-layout)).

| | Hows decisions (`-how`) | Corpus decisions (`-corpus`) |
|---|---|---|
| **About** | the procedures, scripts, checks and conventions of this repo | the subject matter |
| **Authority** | usually `ruled-by-person` | `judgement-by-agent` is often acceptable (evidence-driven) |
| **Cadence** | rare; process stability is valued | frequent; the subject evolves with evidence |
| **Destination** | `tools/` hows, checks, scripts | the content: specs, concepts, contracts |
| **Close-out check** | did every hows decision reach its `tools/` destination? | did every corpus decision reach its corpus destination? |

Do not conflate decisions *about procedures* that are the subject matter (a
corpus decision about a parser) with decisions *about our procedures* (a hows
decision about how we validate notes).

List the hows decisions with `grep -rl '^type: "decision-how"' tools/records/`.

### How categories

> Source: [[261123150003-H503]] (`.sebig/tools/meta/261123150003-H503.md`) — compiled; edit the source note, not this file.

**Hows** is the collective noun for every rule, convention, protocol, policy,
standard, safeguard and template that governs how we work. Each how is a
note with a `how:` field naming its category:

| Category | Key | Description |
|----------|-----|-------------|
| **Convention** | `convention` | Established practice or format |
| **Working rule** | `working-rule` | Operational rule with enforcement |
| **Protocol** | `protocol` | Step-by-step procedure |
| **Policy** | `policy` | Binding rule with scope |
| **Standard** | `standard` | Format or structure requirement |
| **Safeguard** | `safeguard` | Automated check |
| **Template** | `template` | Reusable structure |

- **Micro-how:** a how small enough that a repo might replace or switch it off on its own while keeping the rest. A piece too small to read well alone, that nobody would override alone, is folded into its nearest concept.
- **One home per concept.** A concept lives in exactly one how; everything else refers to it. Do not copy. A how refers to another with a slot link, `[[slot:<name>]]` (or `[[slot:<section>/<name>]]` where a name repeats). `agents-compile` turns it into a link to whatever fills that slot and fails if the slot is switched off.
- **Derived lists are not hows.** Command lists and review checklists are assembled by `agents-compile` from each how's `commands:` and `review_checks:` frontmatter.

Query hows with `grep -r '^how:' tools/meta/ .sebig/tools/meta/`, or by
category with `grep -r 'how: "safeguard"' …`.

### Read policy

> Source: [[261123150004-H504]] (`.sebig/tools/meta/261123150004-H504.md`) — compiled; edit the source note, not this file.

`AGENTS.md` is read in full at the start of every session. Everything else is
read by note type, when the work needs it:

| Note type | Policy |
|-----------|--------|
| `AGENTS.md` and the reference files in `tools/agents/` | **Read in full**: `AGENTS.md` at boot; a reference file when its moment comes (see Reference Files) |
| `project`, current `session`, assigned `job` | **Read in full** at the start of work on them |
| `decision-how`, `decision-corpus` | **Read in full** when working in the related area; otherwise grep by `id:` and read the relevant sections |
| `alternative-*`, `trigger-*` | **Read only when linked** from a decision you are working on |
| `finding-*`, `question-*`, `todo` | Read when working on the related job or area |
| `concept`, `spec`, `contract`, `narrative`, `runbook` | **Grep by `id:` or `type:`**; read only what the task needs |
| `index` | **Navigation only.** Not a currency guarantee: search forward for newer decisions (see [Index is an address](#index-is-an-address)) |
| A note marked `superseded_by` | Do not follow it; read the note that supersedes it |

**Read before applying.** Before applying a how, re-read it: its section in
`AGENTS.md`, or its compiled file in `tools/agents/`. Do not work from memory
of an earlier reading, even one from the same session.

Find a note by id with `.sebig/tools/scripts/layout find <id>`. Find notes by type
with `grep -rl '^type: "<type>"'` over the type's home (`.sebig/tools/scripts/layout home <type>`).

### bnox local hows

> Source: [[261111224800-H001]] (`tools/meta/261111224800-H001.md`) — compiled; edit the source note, not this file.

How this repository works where the shipped sebig hows say nothing. Since sebig 0.0.6 bnox keeps no copies of sebig's hows: the copies inherited from bnox-bg ([[261111224703-D003|D003]]) were dropped ([[261204144947-QSJ6|D006]]).

#### Rules

1. The former design workspace lives in `docs/archive/design/` (referenced by path, not corpus) — [[261111224701-D001|Adopt sebig in bnox: design/ is archived, the corpus lives in docs/graph]]
2. `CLAUDE.md` points agents at `AGENTS.md` — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D003)
3. Handovers are recorded in the session note; ask the person first, then give a short prompt in the conversation — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D005)
4. "No work until we are done talking" means discussion only — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D014)
5. Deviating from a shipped how replaces its link with a real file linked to its decision — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D037)
6. At a sebig upgrade, every replaced file is reviewed with the person — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D038)
7. Adaptations of sebig rules are taken to the sebig base; overrides are reverted when it adopts them — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D039)
8. Close-out records each new decision's supersession search — [[261111224703-D003|bnox starts from bnox-bg's sebig adaptations; reconcile when sebig 0.0.5 lands]] (bnox-bg D046)
9. (Dropped: the 0.0.4 rule against `boot-guide-generate`; sebig 0.0.6 has no such script — [[261204144947-QSJ6|D006]].)
10. <!-- DEAD: superseded by [[261204144947-QSJ6]] -->`tools/` links into `.sebig/` are relative — [[261111224704-D004|tools/ links are relative]]<!-- /DEAD --> sebig 0.0.6 runs its scripts from `.sebig/tools/scripts/`; `tools/` holds only this repo's own files — [[261204144947-QSJ6|D006]]
11. <!-- DEAD: superseded by [[261204151246-4RK1]] -->bnox's own process rules still apply alongside sebig: a version is `done` only after a real deploy and `bnox-validate` (archived D-017 §6); fixes are never copied back into a frozen version (series docs, `versions/*/docs/versioning.md`).<!-- /DEAD --> Releases are tags `vX.Y.Z` on the root flake, cut with `bnox-release`, never moved; a fix is a new release; a release is tagged only after it is proven on a host (a real thing through the whole deploy path, and `bnox-validate` or the host's own validate) — [[261204151246-4RK1|D007]], `manual/versioning.md`.
12. bnox's session manages the code of all bnox repos: each task starts as an issue on that repo, commented on as it progresses, done by a sub-agent from bnox's session (first checking for a running agent in that repo; if one runs, asking bza before launching a sub-agent); everything done on a host or test server, including copying, building and reading its state, is asked of bghub's running agent through issues and direct messages; bnox builds only on its own machine — [[261216204015-0O8C|D090]] (from D077, D088, D089), [[261217113615-A8MH|D094]]
13. Messages to other repos' agents need bza's yes. His standing yes covers issues and issue comments on his bnox-related repos whose content he agreed in the chat. Anything else, including direct messages to another session's agent, is asked first — [[261218173316-6VVG|D102]] (from bnox-ui T1GY)
14. A request for a test says what to test, and may say how risky it is; it names no host, org, server or deployment step, which are bghub's to decide — [[261219143853-0WK8|D105]] (after bghub YHVG)
15. When a sub-agent of bnox's session works in another repo, everything that concerns that repo is recorded there, under its own hows: its code, its decisions, its jobs, findings, session note and handover. A ruling bza gives in bnox's session about another repo is recorded in that repo as a decision ruled by bza, citing bnox's decision, before the work it governs is tagged; the sub-agent's own judgement calls are recorded there too. bnox's notes keep bnox's record and cite the other repo's ids; they do not stand in for it. Each brief names the rulings to record and says that the repo's own rules on committing and pushing win over the brief; bnox checks the report for these records before it pushes or tags — [[261226053055-BWA7|D118]]

#### What This Does Not Do

- Does not repeat the shipped hows; read those files.
- Does not override anything not listed here.

## Governance

### Agents follow and protect the hows

> Source: [[261123150005-H505]] (`.sebig/tools/meta/261123150005-H505.md`) — compiled; edit the source note, not this file.

Agents follow the repo's hows: the boot file, the read policy, the
protocols, the checks, the scripts and the checklists. Follow them; do not
improvise around them or invent substitutes. Re-read a how just before
applying it (see [Read policy](#read-policy)).

The agent protects the hows and the corpus, from drift and from changes
that no decision stands behind (see [Change only by explicit decision](#change-only-by-explicit-decision)).

### Change only by explicit decision

> Source: [[261123150006-H506]] (`.sebig/tools/meta/261123150006-H506.md`) — compiled; edit the source note, not this file.

1. **No hows change and no corpus change without an explicit decision by the person.** When the person says something that would change a how or the corpus, surface the deviation before making the change: *"this is different from what we have; is this a decision to change it?"* Make the change only on their confirmation, recorded as a `decision-how` (hows) or `decision-corpus` (corpus). A passing remark is not a change order.
2. **A named note type that does not exist** (e.g. a *"process note"*): say so and map the intent to the real home (`protocol`, `guide`, `check`, a script; in the corpus `decision-corpus`, `spec`, `concept`, …). Do not invent a type to match the words.
3. **Every config change needs a `decision-how`:** replacing or switching off a slot, adding an `extra` entry. It can be short, and "no particular reason" is a valid reason, but the decision must exist; the slot entry names it (`decision = "<id>"`).

**Route for a change to a how.** Compiled files (`AGENTS.md`, `tools/agents/`) are never edited by hand.

- To change one of sebig's hows, copy it into `tools/meta/` with a fresh id, `derived_from` (the original id) and `derived_from_version`. Then edit the copy, point the slot at it, record the decision-how, and recompile.
- To change one of the repo's own hows, edit it, record the decision-how, and recompile.
- To change project or session state, edit the project or session note.
- A hand edit to a compiled file fails `agents-compile --check`. Move the text into a source note (with a decision-how) or drop it.

### Rule tiers

> Source: [[261123150007-H507]] (`.sebig/tools/meta/261123150007-H507.md`) — compiled; edit the source note, not this file.

| Level | Check method | Example |
|-------|--------------|---------|
| **Rule (deterministic)** | A script that asserts it | Frontmatter required fields, wiki link format, no duplicate ids |
| **Rule (agent-checkable)** | The agent follows a check procedure | "Did every decision reach its destination file?" |
| **Guideline** | The agent can check it, not deterministically | "Write clear commit messages", "Keep sections focused" |

Scripts live in `tools/scripts/` (the repo's own) and `.sebig/tools/scripts/`
(sebig's; see [Repository layout](#repository-layout)). They exit 0 on pass, non-zero on fail
with descriptive output. Check procedures are `type: "check"` notes in
`tools/checks/` and `.sebig/tools/checks/`; each names the hows it verifies (`implements: [ids]`) and
when it runs (`when:`), and its procedure is its body. A how that a check
verifies carries `checkable: true`.

Rules and checks are created as needs are found and improved iteratively.

### Upgrade review

> Source: [[261124092313-H539]] (`.sebig/tools/meta/261124092313-H539.md`) — compiled; edit the source note, not this file.

A copy of one of sebig's hows (see [Change only by explicit decision](#change-only-by-explicit-decision)) does not
change when sebig does. After every upgrade, review the copies whose source
changed, with the person.

1. Run `.sebig/tools/scripts/upgrade-review`. `sebig upgrade-repo` runs it too. It lists:
   - each copy whose sebig source **changed**, **retired** (with the notes that replace it) or **gone** since the copy's `derived_from_version`;
   - each same-name script in `tools/scripts/` whose sebig original changed.
2. For each item, explain to the person what sebig changed and what the copy changed. The person chooses:
   - **keep** the copy as it is;
   - **take sebig's version**: point the slot back at sebig's note and mark the copy `superseded_by` it;
   - **merge** sebig's changes into the copy.

   A retired source has no new version to take. Carry the copy's changes into copies of the replacing notes, or drop them.
3. Record the choice as a `decision-how`, add it to the copy's `decisions:`, and set the copy's `derived_from_version` to the installed version. The next upgrade then shows only newer changes.
4. Recompile and run the checks due before a commit.

The old text of each source is read from `.sebig/backups/`, where
`upgrade-repo` keeps each previous version. Without that backup, the
review shows the copy against sebig's new version.

## Decisions

### What counts as a decision

> Source: [[261123150008-H508]] (`.sebig/tools/meta/261123150008-H508.md`) — compiled; edit the source note, not this file.

A **decision** is a settled choice that affects behaviour, a contract, a
convention or our process, or anything the person states as a ruling.

- Every decision gets a decision note (see [Decision notes](#decision-notes)), captured at the moment of agreement, not at the end of the session.
- Implementation details (helper names, test fixtures, arbitrary caps) are not decisions. Recording them buries the real ones.
- An explicit ruling by the person is always a decision, however small.

### Decision authority

> Source: [[261123150009-H509]] (`.sebig/tools/meta/261123150009-H509.md`) — compiled; edit the source note, not this file.

Every decision carries the typed field `authority` with exactly one value:

- `ruled-by-person`: settled by the person; not revisable by the agent.
- `judgement-by-agent`: settled by the agent; revisable with new evidence.

Only explicit rulings are `ruled-by-person`. Passing remarks or thinking
out loud never silently become rulings. If the agent asks for a ruling and
the person answers "you decide", the result is `judgement-by-agent`.

### Decision notes

> Source: [[261123150010-H510]] (`.sebig/tools/meta/261123150010-H510.md`) — compiled; edit the source note, not this file.

Six note types record decisions, split by domain (see [Hows and corpus](#hows-and-corpus)):

| Type | Purpose |
|------|---------|
| `decision-how` / `decision-corpus` | A settled point |
| `alternative-how` / `alternative-corpus` | An option that was raised and not chosen |
| `trigger-how` / `trigger-corpus` | A condition that would reopen a decision |

**A decision note has these sections, in order:**

1. `## Decision`: the settled point.
2. `## Alternatives Considered`: links to alternative notes.
3. `## Losing Readings`: inline text, why each alternative lost.
4. `## Glossary Implications`: terminology changes.
5. `## Consequences Elsewhere`: ripple effects.
6. `## Review Triggers`: links to trigger notes.
7. `## Related Decisions`: links to related decisions.
8. `## What This Does Not Do`: explicit omissions.

**Alternatives and triggers only when raised.** Create an alternative or
trigger note only when one was actually raised; never invent one to fill a
section. The sections stay: when nothing was raised they say so, e.g.
"None — no alternative was raised".

- **Losing readings** are inline text in the decision, not separate notes.
- **Alternative notes** carry several `aliases` for reuse across decisions; the body gives the losing reading, the revival trigger and a link back to the decision.
- **Trigger notes** give the condition, the action to take and a link back to the decision.

Templates: see [Decision, alternative and trigger templates](tools/agents/note-templates.md#decision-alternative-and-trigger-templates).

### Decision notes are immutable

> Source: [[261123150011-H511]] (`.sebig/tools/meta/261123150011-H511.md`) — compiled; edit the source note, not this file.

A decision note is not rewritten after the fact. To change a decision, write
a new decision that supersedes it: the new note carries `supersedes: [ids]`
and the old one gains `superseded_by: [ids]` (the only edit an old decision
receives). Both sides are checked by `spec-validate`.

### Decision files are the conventions

> Source: [[261123150012-H512]] (`.sebig/tools/meta/261123150012-H512.md`) — compiled; edit the source note, not this file.

The decision notes (decision, alternative, trigger, todo, question) are the
conventions. Other documents point to them by id instead of restating them;
a restatement drifts.

### Dead text marking

> Source: [[261123150013-H513]] (`.sebig/tools/meta/261123150013-H513.md`) — compiled; edit the source note, not this file.

Mark superseded text with HTML comments, kept beside its replacement:

```markdown
<!-- DEAD: superseded by [[<decision id>]] -->
Old claim that was superseded.
<!-- /DEAD -->

New claim replacing it. See [[<decision id>]].
```

The marker names the decision that killed the text. Keeping it acts as a
vaccine against re-proposing the same error.

## Projects, Jobs and Sessions

### Projects, jobs and todos

> Source: [[261123150014-H514]] (`.sebig/tools/meta/261123150014-H514.md`) — compiled; edit the source note, not this file.

- **Project** (`type: "project"`): a container for related work. Its note lists its jobs, sessions and decisions (notes that carry `project: "<id>"`) in generated sections.
- **Job** (`type: "job"`): a work item with **agreed scope**. `status`: `open` | `in-progress` | `done` | `blocked`; `priority`: `high` | `medium` | `low`; optional `project`, `session`, `depends_on`.
- **Todo** (`type: "todo"`): vague or open-ended; needs clarification before it becomes a job.
- **Question** (`type: "question-how"` / `"question-corpus"`): for discussion between the person and the agent.

| Type | Purpose | Scope |
|------|---------|-------|
| `job` | Agreed scope; scheduling and execution | Clear |
| `todo` | Needs clarification | Fuzzy |
| `question-*` | Discussion | Open |

### Job scope agreement

> Source: [[261123150015-H515]] (`.sebig/tools/meta/261123150015-H515.md`) — compiled; edit the source note, not this file.

Every job gets a scope agreement with the person before work starts. The
agreed scope is written into the job note; a change of scope is a decision.

### Session lifecycle

> Source: [[261123150016-H516]] (`.sebig/tools/meta/261123150016-H516.md`) — compiled; edit the source note, not this file.

A **session** is the persisted record of one agent conversation. Each boot is
a new conversation and a new session. It is not a process, a daemon or the
agent, and it does not contain jobs; it references the jobs it worked on.

1. **Start.** Run `session-start` with a title, the project and the jobs. It creates the session note in `tools/work/` (with `previous_session` set to the newest session of the project), sets `session_started` and `status: "active"`. Given `--session-id` for an existing note, it starts that one, wherever it lives.
2. **Plan.** Edit the note: the `jobs:` list, the `project:`, the goal and plan.
3. **Work.** Record what happens in the note as it happens: decisions (link the decision notes), findings, observations.
4. **Close out.** Run the close-out (see [Close-out](#close-out)), write the handover (see [Session handover](#session-handover)), then run `session-end`, which sets `session_ended` and `status: "completed"`.

The session note is the single source of truth for that conversation: it
starts as a plan and becomes the record. Sessions link in a chain with
`previous_session` / `next_session`.

### Session handover

> Source: [[261123150017-H517]] (`.sebig/tools/meta/261123150017-H517.md`) — compiled; edit the source note, not this file.

Every session ends with a handover for the next agent, written in the
session note:

1. Ask the person first what should come next.
2. Write a `## Handover — Order of Attack` section in the session note: an ordered list of specific next steps, each naming the note id it concerns. Remove anything already done.
3. Give a short prompt in the conversation that points at `AGENTS.md` and the session note.

In a stateful repo, `agents-compile` copies the latest session's handover into
`AGENTS.md`.

### Close-out

> Source: [[261123150018-H518]] (`.sebig/tools/meta/261123150018-H518.md`) — compiled; edit the source note, not this file.

Before ending a session, first re-read this how, [Context sweep](#context-sweep) and
[Session handover](#session-handover), and read each check due at close-out (see When to
Run Which Check). Then:

1. Every decision captured, with losing readings.
2. Context sweep (see [Context sweep](#context-sweep)).
3. State notes still true: project, jobs, findings, session note.
4. Index entries added; audit what the indexes do not point at.
5. Re-measure anything reported.
6. Did today's decisions invalidate today's findings?
7. Did every decision reach its destination file?
8. Is there anything important that exists only in the current context and that future agents need? Write it down.
9. Log findings for observations that need review (see [Findings](#findings)).
10. Run the checks due at close-out (see When to Run Which Check).

### Context sweep

> Source: [[261123150019-H519]] (`.sebig/tools/meta/261123150019-H519.md`) — compiled; edit the source note, not this file.

The step that catches what the other checks miss. Other steps test file
state; this one tests the agent. Enumerate out loud, walking fixed
categories:

- Conflicts you noticed but did not raise
- Judgement calls you made silently
- Things you deliberately did not do, and why
- Options you set aside
- Notes that went stale under you
- Catch-all: *if you were asked "anything else on your mind?", what would you say?*

**Stopping rule:** after a pass, ask whether anything has happened since it:
a ruling, an edit, a measurement. Yes: run another pass over just that. No:
stop, and say you stopped.

### Findings

> Source: [[261123150020-H520]] (`.sebig/tools/meta/261123150020-H520.md`) — compiled; edit the source note, not this file.

Log observations that need review as finding notes (`finding-how` or
`finding-corpus`), during the work and at close-out. A finding is a record,
not a change: adopting what it proposes needs a decision.

Typed fields: `status` (`open` | `review` | `resolved` | `archived`), `category`
(`investigation` | `anomaly` | `pattern` | `concern` | `opportunity`), `severity`
(`low` | `medium` | `high` | `critical`), plus `context`, `related` and
`evidence`. Mark a finding resolved only when its change has reached its
destination files.

## Writing Notes

### Note ids

> Source: [[261123150021-H521]] (`.sebig/tools/meta/261123150021-H521.md`) — compiled; edit the source note, not this file.

- Every note has an id `YYMMDDHHMMSS-XXXX` (UTC timestamp plus four uppercase letters or digits). The filename is the id: `<id>.md`, never a descriptive name.
- The `id:` field matches the filename stem.
- Make an id with `new-id`, which picks a suffix no note uses yet, or a whole note with `new-note`, which fills in the id and the frontmatter and headings of the type's template and writes it to the type's home (see [Repository layout](#repository-layout)).
- **Primary register:** `grep -r '^id:'` over `docs/` and `tools/` (or `id-register`) is the source of truth for all ids. In prose, write an id in parentheses or as a wiki link; never write `id:` at the start of a line outside frontmatter.
- A how generalised from another repo's note always gets a fresh id and never reuses the source id.

### Wiki links

> Source: [[261123150022-H522]] (`.sebig/tools/meta/261123150022-H522.md`) — compiled; edit the source note, not this file.

Link notes by bare id, without a folder or the `.md`:

```markdown
[[<id>|Display name]]
[[<id>]]
```

A link resolves to the note with that id wherever it lives: in the repo's
folders or in sebig's base (`.sebig/`). A note can then move between folders,
or change domain, without breaking a link. Obsidian resolves links the same
way. To open a linked note, run `layout find <id>`.

- A folder-qualified link (`[[docs/<id>]]`) is the old form. `link-check` warns about it while its folder is right, and fails when the folder is wrong. `layout-migrate` rewrites it to a bare id.
- Wiki links inside code are not checked.

### Frontmatter

> Source: [[261123150023-H523]] (`.sebig/tools/meta/261123150023-H523.md`) — compiled; edit the source note, not this file.

Every note starts with YAML frontmatter for the tools; the body is for people.

```yaml
id: "<id>"                      # matches the filename stem
type: "spec"                    # a sebig type, or one in [types] local
aliases: ["Primary alias", "Secondary alias"]   # at least one
tags: []                        # subject words only
```

**Sebig types:** `spec`, `concept`, `narrative`, `guide`, `protocol`, `check`,
`runbook`, `contract`, `index`, `todo`, `job`, `session`, `project`, and the
split types `decision-`, `alternative-`, `trigger-`, `finding-` and
`question-` with `-how` or `-corpus`. A repo adds its own types in
`.sebig.conf` as `[types] local = ["a", "b"]`; their notes live in the content folder. Bare types (`decision`,
`finding`, …) and `session-note` are mapped by `frontmatter-migrate`.

**Typed fields** (checked against their lists by `spec-validate`):

| Type | authority | status | priority | severity | category |
|---|---|---|---|---|---|
| decision-* | required: `ruled-by-person` \| `judgement-by-agent` | – | – | – | – |
| job | – | required: `open` \| `in-progress` \| `done` \| `blocked` | required: `high` \| `medium` \| `low` | – | – |
| todo | – | `open` \| `done` | optional | – | – |
| session | – | required: `planned` \| `active` \| `completed` | – | – | – |
| finding-* | – | required: `open` \| `review` \| `resolved` \| `archived` | – | required: `low` \| `medium` \| `high` \| `critical` | required: `investigation` \| `anomaly` \| `pattern` \| `concern` \| `opportunity` |
| project | – | `active` \| `archived` | – | – | – |
| other types | optional | not checked | – | – | – |

- **Tags** are subject words. They never repeat the note's own type, and `subject-matter`, `meta-procedure` and `domain` are not used.
- **Superseding:** the new note carries `supersedes: [ids]`, the old one `superseded_by: [ids]`; both sides are checked. When the other side is one of sebig's notes in `.sebig/`, only the repo's side is checked, because the base is never edited. Living notes that still link a superseded note get a warning.
- **Derived notes:** `derived_from` names the note this one was made from (an id or a wiki link). A copy of a sebig note also carries `derived_from_version: "x.y.z"`.

### Generated sections

> Source: [[261123150024-H524]] (`.sebig/tools/meta/261123150024-H524.md`) — compiled; edit the source note, not this file.

- **Fences.** A note that mixes generated and authored text marks the generated part with HTML comment fences: `<!-- GENERATED:START:unique-id -->` … `<!-- GENERATED:END:unique-id -->`. Fence ids are unique across the repo.
- **Generators write only between their fences.** A generator exits if its fence is missing; it never writes into authored prose outside it.
- **Never overwrite authored files.** A note is authored from its first write. Generators never overwrite a file with human or agent edits, except within their own fence. (Whole compiled files, `AGENTS.md` and `tools/agents/`, are the exception: they are never authored.)

### Index is an address

> Source: [[261123150025-H525]] (`.sebig/tools/meta/261123150025-H525.md`) — compiled; edit the source note, not this file.

Index notes list ids as addresses. Read the index to find the address, then
search forward for newer decisions that might have changed what it points
at. Every index note says so in a disclaimer near its top:

> This list is an address, not a currency guarantee: read the note, then
> search forward for decisions that have since changed it.

### What This Does Not Do

> Source: [[261123150026-H526]] (`.sebig/tools/meta/261123150026-H526.md`) — compiled; edit the source note, not this file.

Every note ends with a `## What This Does Not Do` section: what was not
created, edited, decided or committed. It makes omissions visible instead of
leaving them to read as oversight.

### Measurements name their instrument

> Source: [[261123150027-H527]] (`.sebig/tools/meta/261123150027-H527.md`) — compiled; edit the source note, not this file.

A claim about **current state that will change** (counts of notes, records,
actions "now") must name its instrument or carry a date:
"counted by `grep -c '^id:'`", "as of v8: 31 actions".

The rule does not apply to:

- settled numbers that are the decision itself (caps, ranges, contract versions);
- dated observations (proof results, test runs);
- session records.

### Counts live in their own file

> Source: [[261123150028-H528]] (`.sebig/tools/meta/261123150028-H528.md`) — compiled; edit the source note, not this file.

Counts of the repo's current state live in a generated file (`counts.json`),
not in authored notes, where they would go stale. Authored text that needs
a count points at the file or names the instrument (see [Measurements name their instrument](#measurements-name-their-instrument)).

## Commands

| Command | Purpose |
|---|---|
| `.sebig/tools/scripts/layout dirs` | the note folders (get <key>, home <type>, find <id>) |
| `.sebig/tools/scripts/layout-migrate` | plan the move to the 0.0.6 layout and bare-id links (--write, --check) |
| `.sebig/tools/scripts/agents-compile --write` | recompile AGENTS.md and tools/agents/ |
| `.sebig/tools/scripts/agents-compile --check` | fail if a compiled file differs |
| `.sebig/tools/scripts/check-sync` | every checkable how has a check; checks name real hows |
| `.sebig/tools/scripts/upgrade-review` | list copies of sebig notes and scripts whose source changed since they were copied |
| `.sebig/tools/scripts/dead-text-check` | DEAD markers name existing decisions |
| `.sebig/tools/scripts/project-index --project <id> --write` | regenerate a project's job, session and decision lists |
| `.sebig/tools/scripts/session-start --title \"<title>\" --project <id> --job <id> --write` | create the session note, set session_started and status active (--session-id <id> for an existing note) |
| `.sebig/tools/scripts/session-end --session-id <id> --write` | set session_ended and status completed |
| `.sebig/tools/scripts/session-index --scope completed --project <id> --write` | rebuild the completed-sessions index |
| `.sebig/tools/scripts/new-id` | print a fresh id with an unused suffix (--suffix XXXX to choose one) |
| `.sebig/tools/scripts/new-note <type> \"<title>\" --write` | write a note from its template, id filled in |
| `.sebig/tools/scripts/id-register` | list every note id |
| `.sebig/tools/scripts/link-check` | every wiki link resolves |
| `.sebig/tools/scripts/spec-validate` | frontmatter, ids, types, typed fields, sections |
| `.sebig/tools/scripts/frontmatter-migrate --check` | count notes still in the old shape |
| `.sebig/tools/scripts/generated-fence-check` | fences paired and unique |
| `.sebig/tools/scripts/counts-generator --write` | regenerate counts.json |

## When to Run Which Check

| When | Check | Read |
|---|---|---|
| after-upgrade | Verify upgrade review | `tools/agents/checks/261124092314-R5EX.md` |
| before-commit | Verify spec-validate | `tools/agents/checks/260830160000-EGKA.md` |
| before-commit | Verify link-check | `tools/agents/checks/260830160001-EGKB.md` |
| before-commit | Verify check-sync | `tools/agents/checks/260830160002-EGKC.md` |
| before-commit | Verify generator fences | `tools/agents/checks/260830160007-EGKH.md` |
| before-commit | Verify no authored overwrite | `tools/agents/checks/260830160008-EGKI.md` |
| close-out | Verify decision reach | `tools/agents/checks/260830160003-EGKD.md` |
| close-out | Verify index currency | `tools/agents/checks/260830160004-EGKE.md` |
| close-out | Verify measurement instrument | `tools/agents/checks/260830160005-EGKF.md` |
| close-out | Verify counts separate | `tools/agents/checks/260830160006-EGKG.md` |
| close-out | Verify handover order | `tools/agents/checks/260830160009-EGKJ.md` |

## Reference Files

- [Note Templates](tools/agents/note-templates.md) — read when writing a new note: frontmatter templates and body structure for each type
- [Review Checklist](tools/agents/review-checklist.md) — read when reviewing a note before commit
- [Scripts](tools/agents/scripts.md) — read when writing or changing a script
- [Checks](tools/agents/checks/) — read when a check is due (see When to Run Which Check)
