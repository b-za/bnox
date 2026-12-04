# Scripts

> Compiled by `agents-compile` from `.sebig.conf` and the notes it names. Do not edit by hand: change a source note or a slot, then recompile.

## Generator CLI pattern

> Source: [[261123150036-H536]] (`.sebig/tools/meta/261123150036-H536.md`) — compiled; edit the source note, not this file.

Every script, the repo's own in `tools/scripts/` and sebig's in
`.sebig/tools/scripts/`, follows this interface:

```bash
script-name [--write] [--output-path <path>] [--help]
```

- **Default:** print results to stdout; change nothing.
- **`--write`:** write results to the script's default target.
- **`--output-path <path>`:** write to a custom path (implies `--write`).
- **Exit codes:** 0 = pass, non-zero = fail, with descriptive output.
- **Generated content** goes only between the script's fences (see [Generated sections](../../AGENTS.md#generated-sections)).
- A script with a shebang is executable.
