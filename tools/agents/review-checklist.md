# Review Checklist

> Compiled by `agents-compile` from `.sebig.conf` and the notes it names. Do not edit by hand: change a source note or a slot, then recompile.

## Change only by explicit decision

> Source: [[261123150006-H506]] (`.sebig/tools/meta/261123150006-H506.md`) — compiled; edit the source note, not this file.

- [ ] No how or corpus change without a decision note the person confirmed

## Upgrade review

> Source: [[261124092313-H539]] (`.sebig/tools/meta/261124092313-H539.md`) — compiled; edit the source note, not this file.

- [ ] After an upgrade, every copy whose sebig source changed has a decision and a current derived_from_version

## Decision notes

> Source: [[261123150010-H510]] (`.sebig/tools/meta/261123150010-H510.md`) — compiled; edit the source note, not this file.

- [ ] Decision notes have all 8 sections; empty ones say \"None — …\"
- [ ] Alternative and trigger notes exist only for alternatives and triggers actually raised
- [ ] Alternative notes have several aliases; trigger notes link to their decision

## Decision files are the conventions

> Source: [[261123150012-H512]] (`.sebig/tools/meta/261123150012-H512.md`) — compiled; edit the source note, not this file.

- [ ] Decisions are referenced by id, not restated

## Dead text marking

> Source: [[261123150013-H513]] (`.sebig/tools/meta/261123150013-H513.md`) — compiled; edit the source note, not this file.

- [ ] Dead text marked with a DEAD comment pair that names the superseding decision

## Findings

> Source: [[261123150020-H520]] (`.sebig/tools/meta/261123150020-H520.md`) — compiled; edit the source note, not this file.

- [ ] Finding notes have status, category, severity, context and evidence

## Note ids

> Source: [[261123150021-H521]] (`.sebig/tools/meta/261123150021-H521.md`) — compiled; edit the source note, not this file.

- [ ] ID matches the filename stem; filename is the id, not a description

## Frontmatter

> Source: [[261123150023-H523]] (`.sebig/tools/meta/261123150023-H523.md`) — compiled; edit the source note, not this file.

- [ ] Frontmatter complete and valid; type is a sebig or local type
- [ ] `aliases` present with at least one entry
- [ ] `tags` are subject words only (no `#`, no type echoes)
- [ ] Typed fields present and valid for the type
- [ ] `supersedes` / `superseded_by` present on both sides

## Generated sections

> Source: [[261123150024-H524]] (`.sebig/tools/meta/261123150024-H524.md`) — compiled; edit the source note, not this file.

- [ ] Generated sections use HTML comment fences with unique ids
- [ ] Generated content only between fences; authored content outside

## Index is an address

> Source: [[261123150025-H525]] (`.sebig/tools/meta/261123150025-H525.md`) — compiled; edit the source note, not this file.

- [ ] Index notes include the \"address, not currency guarantee\" disclaimer

## What This Does Not Do

> Source: [[261123150026-H526]] (`.sebig/tools/meta/261123150026-H526.md`) — compiled; edit the source note, not this file.

- [ ] `## What This Does Not Do` section present

## Measurements name their instrument

> Source: [[261123150027-H527]] (`.sebig/tools/meta/261123150027-H527.md`) — compiled; edit the source note, not this file.

- [ ] Claims about changing current state name their instrument or are dated

## Counts live in their own file

> Source: [[261123150028-H528]] (`.sebig/tools/meta/261123150028-H528.md`) — compiled; edit the source note, not this file.

- [ ] Counts of current state live in counts.json, not in authored prose

## Job note template

> Source: [[261123150029-H529]] (`.sebig/tools/meta/261123150029-H529.md`) — compiled; edit the source note, not this file.

- [ ] Job notes have status, priority, scope and acceptance criteria

## Session note template

> Source: [[261123150030-H530]] (`.sebig/tools/meta/261123150030-H530.md`) — compiled; edit the source note, not this file.

- [ ] Session notes have status, project, jobs, previous session, timestamps and a handover

## Project note template

> Source: [[261123150031-H531]] (`.sebig/tools/meta/261123150031-H531.md`) — compiled; edit the source note, not this file.

- [ ] Project notes keep their job, session and decision lists in GENERATED fences

## Session index template

> Source: [[261123150032-H532]] (`.sebig/tools/meta/261123150032-H532.md`) — compiled; edit the source note, not this file.

- [ ] Session index notes have project, scope and generated_from

## Body structure

> Source: [[261123150035-H535]] (`.sebig/tools/meta/261123150035-H535.md`) — compiled; edit the source note, not this file.

- [ ] Failure modes documented
- [ ] Payloads and formats have examples
- [ ] Links to related notes
