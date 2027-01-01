# Changelog

Releases are tags `vX.Y.Z` on this repo's root flake (before v1.0.0: patch = fixes, minor = a feature batch that may break, marked **Breaking**; from v1.0.0 strict semver, major = breaking; bnox D085). Earlier versions are the folders under `versions/`.

## v0.13.0 (2027-01-01)

From findings J5KW and 2Y6V (bghub 246K, 44Q1). Proven on bghub through v0.13.0-rc.1, b-za/bghub#11 (bghub PK7R). The switch to rc.1 restarted none of bghub's things: all 13 proxies kept their ports (all from the register) and their processes, as did the broker, the gateways and the containers; only dbus-broker reloaded and linger-users ran once. validate gained 13 passes, one per proxy (1231/1/21). A deploy that restarted bnox_gm's container ran linger-users zero times, where it used to run once per restart (one container only, so the start limit itself wasn't approached). The final was tagged with `--commit` on rc.1's commit (8562558).

- **Outbound proxy ports stay put** (D160, finding J5KW). **Breaking** for a host with a proxied actor bnox's register doesn't list: its build is refused until the actor asks for a port in its own file or the host sets `bnox.outbound.ports.<actor>`. A proxy's port is the host's override, else the one the thing (or separate part) asks for as `outboundPort`, else bnox's register (`modules/things/outbound-register.nix`, started from bghub's ports at v0.12.0, so nothing there moves). Ports were numbered from `bnox.egress.proxyPortBase` in actor-name order, so adding a thing with outbound moved every later port and restarted those proxies and everything using them; that option is gone. A clash, a missing port and a proxy on an `ingressPort` are refused; a port the register doesn't give the actor is warned. validate checks each proxy holds its port. Manual: [traffic.md](./manual/traffic.md#outbound).
- **A deploy restarting many containers no longer leaves the host degraded** (D163, finding 2Y6V). nixpkgs makes each lingering user's podman unit want `linger-users`, a oneshot that ran again at every container restart and hit its start limit (5 in 10 s). It now stays active after its run; it still runs at boot and when the lingering users change.

## v0.12.0 (2026-12-30)

Job J027, D148: backup and restore's bnox pieces (no run-time swaps, D154, D155). Proven on bghub through v0.12.0-rc.1, b-za/bghub#10 (bghub 32Z5), with bnox-backup v0.2.0-rc.1 and bnox-restore v0.1.0-rc.1. The switch to rc.1 kept the broker's process (D158); it restarted the outbound proxies and the units using them, because adding bnox_restore's outbound grant moved their ports (bghub finding 246K). The restore switch went on, off and ended by itself, each a reload. bnox_restore restored a real backup into the scratch broker, and replaced the live `host-event-deploy` by D155's three steps: deleted under the switch, a live restore refused by the broker with the switch off, restored and checked with it on. A write-back was refused with the switch off and while the thing ran, and written, keeping the old copy, with it stopped. The backup facet's coverage, the read helper and pauses rest on bnox's own tests (D159): no thing declares a backup facet yet and bnox_backup is still Phase 1. The final was tagged with `--commit` on rc.1's commit (40155f1).

- **Validate flags backup facet items the build doesn't cover** (D148 item 1, 5KJN). For each published backup facet (hosted by bnox_backup, bnox-backup `facets/backup.json`), an item that isn't secret and names a stream, bucket or state folder that `bnox.nats.backup` doesn't cover is a skip naming it. The backup facet is checked and published like any facet (v0.11.0).
- **The backup read helper** (D152; D070 point 4, D081, D143). The host grants the backup actor's reader state folders, shared folders, secret slots and units to stop (`bnox.nats.backup.state`, `.shared`, `.slots`, `.stop`). `bnox-backup-read`, run as root per connection on a socket only the reader may open, streams a granted folder or slot as tar and stops and starts granted units under a lease. The reader gets no mounts, groups or rights on other things' files. Tested in a NixOS VM.
- **The restore actor, its switch and the scratch broker** (D140, D073, D074). `bnox.nats.restore.reader` gets `bnox-restore`'s key; on the live broker it reads stream info only. `bnox-restore-switch on [minutes]` (root) adds, until it ends by itself, the rights to restore, retire or replace a stream and copy messages in; never the contracts bucket's stream. `bnox-restore-write` writes granted folders and slots back under the switch, keeping the old copy, and refuses a state folder while its thing runs. `bnox.nats.scratch.enable` runs a second broker on loopback for `bnox-restore` alone. Run-time swaps are not built; swaps stay with host config at a switch (D154). Manual: [broker.md](./manual/broker.md#the-restore-actor-and-the-scratch-broker-v0120-d140-d073-d074).
- Manual: a section on a thing or a library and pinning a library (D069, [things.md](./manual/things.md#a-thing-or-a-library-d069)); spec FAA8 §13's H2 brought up to date (restore is `bnox-restore`'s, D073, D140).
- **Pause requests** (D153, D071). With a backup actor on the host, every thing on the broker may hear `request.bnox-backup.<org>.<owner>.backup.{pause,resume}`, and `bnox-backup` may send them. Manual: [broker.md](./manual/broker.md#the-backup-actor-v080-d062).
- **A switch that changes only users or permissions no longer restarts the broker** (D158, finding 3XMZ; D022's promise, which held only outside a switch). `bnox-nats-keygen` and `bnox-nats-auth` are reloaded at a switch, not restarted (a restart carried over to nats, which requires them; so it was since v0.4.0, measured at v0.11.2). A change to the broker's settings still restarts it once. Tested in NixOS VMs: a permissions-only switch, a settings switch, and the switch from v0.11.2.

## v0.11.2 (2026-12-28)

Job J026, from bghub's findings DYOK, MC5O, QWNT and bnox's CHHA. Proven on bghub through v0.11.2-rc.1, b-za/bghub#9 (bghub GQ2A). The switch restarted every container and gateway once, as expected; validate 1214/1/21. A space unit's re-run kept its thing running. A refused deploy and the deploy back left the host `running`. All pins passed the hash form. A space unit that isn't active refusing its thing's start was proved in a NixOS VM, not on bghub. One deploy try failed on a connection reset from the host's end, which keep-alives can't prevent. The final was tagged with `--commit` on rc.1's commit (61c3c43).

- **A re-run of a thing's space unit no longer restarts its containers and gateways** (D145; bghub DYOK, MC5O). A NATS thing's units now want and follow `bnox-nats-space-<thing>` instead of requiring it, and check before starting that it is active (a unit whose setup unit failed still refuses to start, saying so). A switch that changes a thing's contract, playbooks or stream settings, or catches up after a code-only deploy, restarts none of its units, so a dry run's list is the truth. Tested on real systemd in a NixOS VM. **The switch to v0.11.2 itself** changes every NATS thing's units, so it restarts every container and gateway once.
- **A pin's narHash must be exactly an SRI sha256** (D146; bghub QWNT). Nix reads a correct hash with junk after it and ignores the junk; such a pin is now refused at evaluation. A wrong hash was always refused.
- **`bnox-deploy` sends keep-alives on every SSH connection** (D147): the pushes and the copy of flake inputs, not only the deploy request.
- **A refused deploy no longer leaves the host degraded** (finding CHHA): when the pins go back to the release already deployed, `bnox-pins` clears the thing's failed build unit. A schema's pattern in `bnox-facet`'s message reads as written (no doubled backslashes).

## v0.11.1 (2026-12-28)

Job J025. Proven on bghub through v0.11.1-rc.1, b-za/bghub#8 (bghub YHOB). The switch restarted nothing of bnox's; only bnox_xero's container, from bghub's own lag. validate's new section flagged three stray keys left by v0.11.0's further-install deploys; they were deleted by hand, and it then passed (validate 1214/1/21). A further install's deploy wrote its org key, and a refused facet's deploy printed its reason. The final was tagged with `--commit` on rc.1's commit (05faa63). Found on the way: finding CHHA (after a refused deploy, a deploy back to the same release leaves the build unit failed).

- **A further install's deploy publishes its version where readers look** (finding LQ3I, D135). A deploy wrote the deployed tag and commit as `<entry>.version` (e.g. `bnox_graph_scratch.version`), which nothing reads, so `<thing>.org.<org>.version` kept the build's tag until the next switch. It now writes `<thing>.org.<org>.version` for each org the install serves, as a rebuild does. A default install's build unit is unchanged. Uniform keys for every install are planned separately (todo B2OF).
- **A refused facet's reason reaches the deployer** (finding DPA4). The refusal now names the first problem (all of them stay in the build's journal), and the status `bnox-deploy` prints shows the build's own last five lines from that run, not systemd's.
- **`bnox-validate` checks the contracts bucket** (D134, D136). Each facet the build plans has its key published; every published facet passes `bnox-facet check`; every key bnox writes nowhere is a FAIL naming it, for a person to check and delete by hand. bnox never deletes one. Manual: [validate.md](./manual/validate.md).

## v0.11.0 (2026-12-27)

Proven on bghub through v0.11.0-rc.2, with bnox-graph v0.4.1-rc.1 (hosting the graph facet) and bnox-xero v0.4.3-rc.1 and rc.2 (using it), b-za/bghub#7 (bghub 9N1K). The switch restarted only the three things whose space units changed. `bnox-nats-facets` published bnox_xero's facet. A facet-only release deployed without a rebuild; a refused facet stopped its deploy before building. A later run of `bnox-nats-facets` published the deployed copy. validate 1211/1/21, unchanged. The final was tagged with `--commit` on rc.2's commit (1a44e75).

- **Facets** (D106, D108, D109, D121; spec 5KJN; job J024). A thing uses another thing's facet with `facets.<name> = { manifest = "<path>"; optional = bool; }` in `.bnox/thing.nix`. A hosting thing ships the facet's description as the artifact `facet-<name>`, with its JSON Schema beside it. bnox publishes each facet file as `<thing>.facet.<name>`, or `<thing>.org.<org>.facet.<name>` for a further install. `bnox-facet` (new, Go, `santhosh-tekuri/jsonschema/v6`) checks shape, references to the thing itself, references to other things per org, and the dependents' side. Checked at a rebuild (the build, then `bnox-nats-facets` after the space units, which publishes all or none) and at a deploy (before building; published after the restart). A facet file is the one file a deploy may change without a rebuild. A facet whose hosting thing isn't on the host is refused, or skipped with a warning when optional. Manual: [things.md](./manual/things.md#facets-v0110).
- The space units' cleanup of a thing's org keys leaves facet keys alone, only for a thing that uses a facet. Every other thing's space unit keeps its script, so the switch to v0.11.0 restarts no unit that requires it (rc.2; on rc.1, bghub's dry run showed every container and two gateways restarting, b-za/bghub#7).

## v0.10.2 (2026-12-19)

Proven on bghubtest through v0.10.2-rc.3 (bghub VO2U, b-za/bghub#3): J021's routing proof (D103) with further installs of bnox_id, bnox_media, bnox_graph and bnox_wa serving scratch: routing by org both ways, `-` to the default (D093), each install's folders, contract keys per org, and a reboot. validate 717/5/36; the failures are in the things' own code (b-za/bnox-wa#4, b-za/bnox-graph#6) and gm's disk on bghubtest. The final was tagged with `--commit` on rc.3's commit (6834998).

- **A further install's cells name its thing** (b-za/bnox#11, b-za/bghub#3, 7853759704: bghub's routing proof on bghubtest stopped before building). `{thing}` in a manifest's `space` (its cells and offers) and in a component's `own` was expanded with the host entry's name. So `bnox_media_scratch` subscribed to `….bnox_media_scratch.main.>`, received no commands, and its writes landed in no stream. A further install now expands `{thing}` there with its default install's name, and its own actor takes the actor slot. Outbound, routes, env and state keep the entry's name. The test fixture `shop` now spells its cells with `{thing}`, as real things do, so the install tests cover this.
- **A further install can start, call and be probed** (b-za/bnox#12, b-za/bghub#3, J021's routing proof on v0.10.2-rc.1):
  - Its units required `bnox-nats-space-<entry>`, which doesn't exist. They now require its thing's space unit.
  - **Grants (D104):** a thing's grants may name its further installs' orgs (D025 counts them, and `own`/`*` include them). Each install gets its orgs, plus `-` when the thing's grant has it; its `-` calls go to the callee's install with its suffix. Before, an install in a suffixed registry's org could call nothing.
  - **Start checks (gap 4, b-za/bnox#13):** a further install's units acted as the entry name, so its start check read `<entry>.seed` and `<root>.inbox.<entry>`, found no callee version, and stopped the unit. They now act as `<thing>~<suffix>`.
  - Once a thing had a further install, routing denied its default install the probe org `validate-none`, so its own probes failed. The default now keeps it. validate's subscribe probes also honour the deny lists.

## v0.10.1 (2026-12-18)

Proven on bghubtest through v0.10.1-rc.1 (bghub WW60, b-za/bghub#3): switch rc 0; the move a no-op (`0 retired now, 48 retired before, 1 absent`); validate 644/4/31, unchanged. The fixed wait itself was tested against a live nats-server on bnox's machine, because bghubtest had no unmoved streams left. The final was tagged with `--commit` on the rc's commit (358aa03).

- **The move waits until each copy holds the old stream's messages** (b-za/bnox#10, b-za/bghub#3 7850863933: on bghub, `bnox-move-prepare` returned while bnox_graph's bg record copy still lagged by 147 964). nats-server reports a source's lag as 0 until its first message is copied, so a fresh copy looked caught up. A copy has now caught up when its lag is 0 and it holds a message, or when the old stream has none on its subjects. The cut-over waits again after retiring each old stream and before the copy takes its subjects and drops its source. A copy that isn't caught up within `waitSec` stays on its moving subject, and the move fails instead of cutting it off. bghub was not affected: bghub checked the copies by hand before the switch.
- **The manual says what to expect after the move:** readers rebuilding, re-seeds writing their stream again, and copied messages carrying the copy time.

## v0.10.0 (2026-12-18)

- **Breaking: every thing stream is renamed** (D083, spec 2737). Each thing's data now belongs to it and an org: streams are `<owner>-<org>-<kind>-<split>` (`none` for `-`), one per org, capturing only that org. Every thing on a host must first run a release that reads `BNOX_STREAMS` (round 1, D087). The switch moves the old streams (`bnox-move-prepare`, then `bnox-nats-move`; D086, D091), and the old ones are kept `keepDays`. Each org stream gets its split's full caps, so the declared storage grows with the orgs (D092). Job J021.
- **Further installs of a thing** (D082, D083): `installOf`, `suffix`, `orgs`; acting as `<thing>~<suffix>`; grants per install; routing by deny lists, with org `-` going by the caller's suffix (D084, D093); contract keys per org.
- **Registries:** `bnox.identity.packets`, with a packet per bnox-id install.
- **Swaps:** `bnox.nats.map.<common>.<org>.generation` and `keepDays`, with a daily retire timer (D078).
- **Units are told** `BNOX_STREAMS`, `BNOX_BUCKETS`, `BNOX_STATE`, `BNOX_INSTALL`, `BNOX_SUFFIX`; `BNOX_ORGS` now includes `-` for the default install (D080).
- **`bnox-validate`** checks each org stream's subjects and that retired streams go after `keepDays`, lists thing-wide buckets, and accepts durables the move made at a stream's end.
- **The move stops loudly instead of doing nothing** (rc.1 on bghubtest, b-za/bghub#3 7816658755: at the switch every request got no answer, so the move treated every old stream as gone, cut nothing over and exited 0; the space units then failed on overlapping subjects). The move and `bnox-move-prepare` first wait for JetStream to answer (`bnox.nats.move.readySec`, 600 by default). A request with no answer, or any error but "stream not found", stops the script (exit 3). An org stream still on its moving subject after the cut-over is an error, and the move ends with a line saying how many old streams it retired now, how many were retired before and how many are absent.
- **The move survives a slow broker** (rc.2 on bghubtest, b-za/bghub#3 7819077533: a 53 s update of a large stream held the JetStream API, the requests behind it timed out after 5 s, and the move reported 6 streams not cut over and 72 durables not made, though most had been done). Its requests now wait `bnox.nats.move.requestSec` (300 by default), and each update or durable whose answer is lost is checked by reading it back. **The space units require the move:** after a failed move they no longer make a missing durable from the first message of an org stream that holds the copied history.
- **A separate part is told its thing's streams** (rc.2 on bghubtest): `BNOX_STREAMS` and `BNOX_BUCKETS` took a part's own streams from the part's actor (`<thing>-<part>`), so a part was told none of them and fell back to the old common name, which the new permissions refuse (bnox_auth's xero, google and microsoft parts, bnox_gs, bnox_render).
- **Probe streams keep their split's age and their newest 1000 messages** (D097, D098, superseding D096's 1 MiB and 1 day): each `<thing>-validate-none-<kind>-<split>` stream keeps messages as long as its split (forever for records and events), has no byte cap (a record stream is never capped in bytes, D015) and drops its oldest when full, so the things' own stream checks pass (rc.2 and rc.3 on bghubtest).
- **The pending check skips ephemeral readers** (rc.3 on bghubtest: graph's ephemeral reader with 226 197 pending held the prepare's list): D091 is about durables.
- **`bnox-deploy`** keeps its ssh session to `bnox-deploy-request` alive (keep-alives, and a progress line a minute from the host), so a quiet build no longer leaves the Mac hanging after the host has finished (b-za/bnox#9, from bghub's round 1 finals).

## v0.9.2 (2026-12-17)

Proven on bghubtest through v0.9.2-rc.1 (bghub SP26): with `reader = "host"` over bnox_media, only the broker key units restarted. A `stream backup` by hand as `bnox-backup` worked. Create, delete and an unlisted read were refused and changed nothing. Validate gave 129/1/1 (37 new backup checks; the known `as/bh_mcp`). The final was tagged with `--commit` on the rc's commit (c0c9efa).

- **`bnox.nats.backup.reader = "host"`** (D087, for bghub's Phase 0 by hand): makes the `bnox-backup` actor with the same permissions, but gives no thing its key. The seed stays root-only in `/var/lib/bnox/nats`; the manual (`broker.md`) shows a snapshot by hand with natscli. Job J023.

## v0.9.1 (2026-12-16)

Proven on bghubtest through v0.9.1-rc.1 (bghub SP26): identical toplevel, validate 92/1/1 (the known D051). The final was tagged with `--commit` on the rc's commit.

- **`bnox-release --commit <rev>`** (b-za/bnox#5, bnox-media's VG1R): tags a final on the proved rc's commit instead of HEAD. The commit must carry the newest rc tag of the same version and be on the default branch; the checks run on a worktree of it. Refused for an rc. Thing repos copy the script again (`tools/scripts/release`). Job J022.

## v0.9.0 (2026-12-15)

Proven on bghubtest through v0.9.0-rc.1 (bghub ed70015); bghub stayed on v0.8.2.
- **The breaking refusal:** it refused nothing on either host. Evaluated against the rc, 0 of bghub's 168 services and 0 of bghubtest's 112 changed (limits and whole definitions compared).
- **Switch:** with host tightens of all five keys on bnox_render's `render` part, it restarted only that part.
- **The values:** the unit showed `MemoryHigh=805306368`, `MemorySwapMax=0`, `OOMScoreAdjust=1000`, `CPUWeight=20` and `CPUQuotaPerSecUSec=2s`. The container's own process ran with `oom_score_adj` 1000, and the cgroup had `memory.high` 805306368 and `memory.swap.max` 0.
- **`bnox-validate`:** 89 passed, 1 failed and 1 skipped, unchanged (the known `as/bh_mcp`). The same after a reboot, and renders still worked.

The final release is rc.1's code (1b8c2cf).

- **More resource keys** (D068; b-za/bnox#1, bnox-render's headless browser). A component's `hardening`, and the host's `tighten`, take four more keys:
  - `memoryHighMiB` (`MemoryHigh=`, a soft limit);
  - `memorySwapMaxMiB` (`MemorySwapMax=`, 0 for no swap);
  - `oomScoreAdjust` (`OOMScoreAdjust=`, 0–1000 only, so a thing can be killed first but never protected);
  - `cpuWeight` (`CPUWeight=`, 1–10000).

  The stricter value wins: the lower one, or the higher OOM score. Job J020.
- **Resource limits mean the same on every component** (D068). Memory, tasks, CPU quota and the four new keys now reach a non-separate container component's unit, which ignored them before without a word (bnox-ui's update (b)). A container's processes stay in its unit's cgroup. A separate host-install part now gets its CPU quota too: it was dropped like the containers' was before v0.8.3. Job J020.
- **Part-only keys on a non-separate component are refused** (D068): `network` (other than its default), `loopback`, `imageUid`, `capabilities` and `writable`. Each is named in the error. **Breaking** for a manifest that sets one of them on a non-separate component. None of the repos checked on 2026-12-15 did (bnox-agent, bnox-auth, bnox-hermes, bnox-render). Job J020.

## v0.8.3 (2026-12-15)

Proven on bghubtest through v0.8.3-rc.1 (bghub 07a8c92); bghub stayed on v0.8.2.
- **The CPU quota:** bnox-render v0.2.0-rc.1's manifest declares none, so a host tighten of 200% was the only source. Its `render` part showed `CPUQuotaPerSecUSec=2s`, while a part without one shows `infinity`.
- **Switch:** restarted only that part.
- **`bnox-validate`:** 89 passed, 1 failed and 1 skipped, unchanged (the known `as/bh_mcp`). The same after a reboot, and renders still worked.

The release is rc.1's commit (c8cdd6b), tagged as it is: by then main already carried v0.9.0's work.

- **A container part's CPU quota** (b-za/bnox#1, bnox-ui's update (a)): a separate container part's `hardening.cpuQuotaPercent` and its host `tighten` were accepted but never set. The part's unit now gets `CPUQuota=` from the lower of the two, as host-install units already did. Job J019.

## v0.8.2 (2026-12-14)

Proven on bghubtest through v0.8.2-rc.1 (bghub e7d57ca); bghub stayed on v0.8.1.
- **Switch:** restarted only `podman-bnox_mcp-bnox_mcp`, which took `BNOX_GATEWAY_MODE=mcp`.
- **Deploy:** the rc's `bnox-deploy` copied each thing's inputs and deployed bnox-render v0.1.0, whose private `bnox-chromium` input had failed under v0.8.1. `bnox_render-build` succeeded, and renders worked.
- **Input copy:** that deploy found the inputs already in the store from an earlier check. That check had already used the same `nix flake archive` to copy the two missing paths into bghubtest's store as `bh`, an untrusted deployer.
- **`bnox-validate`:** 89 passed, 1 failed and 1 skipped, before and after a reboot. bnox_email's `:993` now passes, and every refusal and direct-drop check still passes. The one failure is the known `as/bh_mcp` of a mail-only install.

The final release is rc.1's code (ec80899).

- **Private flake inputs** (D067; b-za/bnox#4, bnox-render's `bnox-chromium` on bghubtest): `bnox-deploy` now also copies each pinned commit's locked flake inputs, nested and private ones included, into the host's store (`nix flake archive --to ssh-ng://<dest>`). The host's build finds them by narHash and still never fetches from GitHub. The deployer needs `nix`, but not Nix trust: flake sources are content-addressed. Job J017.
- **Per-install deps and gateway mode** (D064; bnox-mcp): the host may set `bnox.things.<name>.deps` and `.gateway.mode` per install, replacing the manifest's. Every check stays: a callee must be an enabled thing, its offers must be granted, and a key needs the packet's consent. This already worked through the loader's defaults; it is now stated and tested. Job J017.
- **`BNOX_GATEWAY_MODE`** (D065): every unit of a thing with `gateway.enable` (container units included) is told the mode in effect. Job J017.
- **`bnox-validate`'s outbound check** (bghub-ec on bghubtest: bnox_email's `outlook.office365.com:993` failed although its tunnel worked): a granted destination is now checked for the tunnel and a TLS handshake (`openssl s_client -proxy`), not with an HTTPS request, so a non-HTTP TLS port passes. Job J017.

## v0.8.1 (2026-12-12)

Proven on bghubtest through v0.8.1-rc.1, with bnox_email v0.1.0-rc.3 and bnox_mcp v0.3.0-rc.1. bghub stayed on v0.8.0. The switch had no failed units and restarted only `bnox-nats-auth` and `podman-bnox_mcp`. Both modes (`bhtest_mcp`, `js_mcp`) took `bnox_email.read` and `.draft` on their org and `"-"`, in the broker's permissions and in `BNOX_PEOPLE_GRANTS`. bnox_mcp went from 2 to 6 tools for each person. `bnox-validate` gave 85 passed, 2 failed and 1 skipped, as under v0.8.0. Both failures were already known: the :993 outbound check (J017) and a mail-only install's `as/bh_mcp`. No reboot was done. The final release is rc.1's code (252a39c).

- **Modes keep "-"** (D066; bghub-ec on bghubtest: bnox_mcp served 2 of bnox_email's 6 tools): a grant a mode names was filled for the mode's orgs only. That dropped `"-"` (no org), which the packet cannot list in a mode's orgs. It is now filled for the mode's orgs plus `"-"` whenever the person's grant covers `"-"`. This applies to the broker's permissions, `BNOX_PEOPLE_GRANTS` and checks run as a held mode. Job J018.

## v0.8.0 (2026-12-10)

Proven on bghub2 (bghub, before go-live) through v0.8.0-rc.1. The switch and a reboot left no failed units, and all 17 space units succeeded. The broker's permissions changed only by `ops`' restore subject. `bnox-validate` gave 208 passed, 0 failed and 6 skipped, both times. bghub uses neither the backup actor nor named ports yet: both are proven by the evaluation tests and, for the backup actor, against a local nats-server (below). The final release is rc.1's code (5f7396d; b6eb771 notes).

- **The backup actor** (D062, H2; bnox_backup): `bnox.nats.backup = { reader; owners; streams; buckets; }` makes a host actor `bnox-backup` that may read, list and snapshot the listed streams and buckets, all orgs, and acknowledge the snapshot's chunks. It may create, change, delete or restore nothing. Its key reaches the reader's components as `BNOX_BACKUP_SEED`. `ops` may now publish restore chunks, so a person restores by hand. `bnox-validate` gains a backup part. Checked against a local nats-server 2.14.1 with bnox's computed permissions: `bnox-backup` backed up 60 MiB in 484 chunks, where `ops` failed with "408 No Flow Response" (G165); `bnox-backup` was refused a delete; `ops` restored all 60,000 messages and the durable. Job J016.
- **Named ports** (D063; bnox-agent's personas): a manifest names its ports (`ports = [ "front" ];`), bnox numbers them per host name from `bnox.ports.base` (19000), and the host may pin one (`portPins`). `{port:<name>}` fills `execStart`, `env` values, a part's `loopback` and a component's `ingressPort`; units are told `BNOX_PORT_<NAME>`. Each persona's sandbox then reaches only its own front. Job J016.

## v0.7.2 (2026-12-08)

Proven on bghubtest through v0.7.2-rc.1, with bnox_xero rc.4 and bnox_projects rc.2. All 17 space units ran clean, and none had a durable it could not update. bnox_graph's `tools` durable took the `import` action it had missed under v0.7.1, and the commands stranded there were not replayed. All 16 bnox-made durables matched their declared config. There were no failed units after the switch or after a reboot. `bnox-validate` gave broker 42024 passed and 0 failed, and 208 passed, 0 failed and 6 skipped, both times. The final release is rc.1's code (ee85081; 4c85ec4 notes).

- **Durables follow their declared config** (D060; bnox_graph v0.2.0-rc.4 on bghubtest: its `tools` durable never gained `import`, so `import` commands went unanswered): the space unit returned as soon as a durable existed. It now sends the declared config to an existing durable. nats-server applies a changed filter, ack wait, max deliver and max ack pending in place and keeps the durable's position. A change it refuses (the deliver policy) fails `bnox-nats-space-<owner>`, naming the durable and the broker's reason; bnox never deletes a durable. `bnox-validate` gains a durables part: each bnox-made durable's live config against its declared one. Job J015.

## v0.7.1 (2026-12-07)

Proven on bghubtest through v0.7.1-rc.1, with bnox_gm and bnox_gd added: no D056 warnings for their no-org grants (v0.7.0 gave two); `BNOX_SHARED` names each single folder's org; no failed units after the switch and after a reboot; `bnox-validate` broker 33954 passed and 0 failed, and 188 passed, 0 failed and 6 skipped, both times. The final release is rc.1's code (1dabfb2).

- **`BNOX_SHARED`** (D059; bnox-gd): every unit with shared folders is told each name's folders by org, as it sees them (`{"<name>": {"<org>": "<path>"}}`), so a single folder at `<mount>` names its org. Two folders of one org under one name are refused. Job J014.
- **D056's warning skips a grant of no org** (bnox-gm's G2): a `["-"]` grant (an offer without an org slot) no longer warns that it leaves out the caller's orgs.

## v0.7.0 (2026-12-07)

Proven on bghubtest through v0.7.0-rc.1 to rc.3: shares live with bnox_media v0.2.0 lending libraries to che, speirsnix and bnox_wa (every leaf readable by its reader only); rc.3 through a switch, a second switch with no tmpfiles change, and a reboot, each with no failed units, the share owner's home staying 0710 in its shares group, and `bnox-validate` broker 28270 passed and 0 failed, and 169 passed, 0 failed and 6 skipped (a stopped agent's checks; a sources-listed route). The final release is rc.3's code (11fe450).

- **Shares** (D055, H1; bnox-media's libraries): a thing offers read-only sub-folders of one of its state folders (`shares.<name> = { state; path; }`, path with `{reader}` and `{org}`), and the host grants them per reader (`bnox.shares.grants`); removing a grant unshares. Each leaf is the owner's, 2750 in the reader's group; the folders above are 0710 in `<owner>-shares`. Containers get read-only mounts per org, host-install units `ReadOnlyPaths`. Units are told `BNOX_SHARES` (owner) and `BNOX_SHARED_IN` (reader). `bnox-validate` checks the leaves. Job J012.
- **Opened homes stay open across switches** (rc.2 on bghubtest): NixOS's user activation chowns a `createHome` home to its user's group and chmods it to `homeMode` at every switch, undoing the 0710 that tmpfiles sets for a share owner (and for a separate part's `reads` target, since v0.5.1) until the next boot. Those homes are now tmpfiles' alone (`createHome = false`).
- **Offers in `deps`** (D056, bnox-stock): `deps.<callee> = { range; offers = [ … ]; }`; each offer must be granted to the calling actor (a separate part names its `depOffers`), or evaluation fails; a grant covering fewer orgs than the caller's is warned. A plain range string still works. Job J013.
- **`fixedName`** (D057): a manifest may fix the only host name its thing may have. A `deps` key is the callee's host name (already checked).
- **Whole tokens only** (D058): the manual states that grants scope subjects by whole tokens.

## v0.6.4 (2026-12-07)

Proven on bghubtest through v0.6.4-rc.1 with bnox-hermes as che, brix (stopped) and speirsnix: the home fix-up gave back the agents' `.cache` and removed the build's `images` folders; brix stayed stopped after the switch and after a reboot; che and speirsnix installed hermes and ran. `bnox-validate` broker 22406 passed and 0 failed; the things' only failures were bnox-hermes' own (bnox-bg G98), fixed there. The final release is rc.1's code (429d3f9; 44e4ed1 notes).

Fixes from installing bnox-hermes v0.1.0-rc.1 as che, brix and speirsnix on bghubtest (job J011). Not yet proven on a host.

- **A thing kept `stopped` stays stopped** (brix on bghubtest was running and restart-looping after the switch): the broker's key generation writes a new thing's `nats_seed` slot at the switch, and the slot's path unit ran `systemctl restart` on its consumers, which starts a stopped unit. A stopped thing's units are now only `try-restart`ed by a slot change (restarted if someone started them by hand). Also: `wantedBy` was cleared only for a stopped thing's own components, not its separate parts; it is now cleared for every unit of it (`bnox.computed.stoppedUnits`); and a caller no longer `Wants=` a stopped callee's units (it stays ordered after them). `PartOf=nats.service` stays: a broker restart propagates as a try-restart. A deploy already did not restart a stopped thing.
- **Root's build stays out of a thing's home** (che on bghubtest: `~/.cache` and `~/images` were root's, and hermes' installer could not create `~/.cache/uv`): `<thing>-build` kept nix's cache in `/var/lib/<thing>/.cache` (`XDG_CACHE_HOME`) and made `/var/lib/<thing>/images` for every pinned thing. Its cache is now `/var/cache/bnox/build/<thing>` (`CacheDirectory=`; for rootless things it was `/var/lib/bnox/images/<thing>/.cache`), a rootful image's tar set goes to `/var/lib/bnox/images/<thing>/`, and the thing's home is no longer writable to the build unit.
- **Existing homes are given back** (`bnox-pins-home-fixup`, at the switch and at boot): in each pinned thing's home, root's `.cache/nix` is removed and a root-owned `.cache` is re-owned by the thing; a root-owned `images` holding only `*.tar` files has them moved to `/var/lib/bnox/images/<thing>/` and is removed (one holding anything else is left, with a message); the old `/var/lib/bnox/images/<thing>/.cache` is removed.

## v0.6.3 (2026-12-07)

Proven on bghubtest through v0.6.3-rc.2 with bnox_auth, bnox_id, bnox_graph, bnox_gs, bnox_stock and bnox_mcp: no failed units after the switch and after a reboot; `bnox-validate` broker 6529 passed and 0 failed, and 71 passed, 0 failed and 1 skipped (a sources-listed route), both times; bnox_mcp's `as/bh_mcp` check passes as its mode. The final release is rc.2's code (72ebaee).

Fixes from the things' installs on bghubtest (job J010). v0.6.3-rc.1 (c4fa008) fixed the key's path only; not yet proven on a host.

- **A check under a held mode's key finds its key** (D051; bnox_mcp on bghubtest): `bnox-validate` passed `--setenv=BNOX_CHECK_KEY=%d/person-<actor>` to `systemd-run`, which does not expand specifiers in `--setenv`, so an `as/<actor>/` check was told the literal `%d/person-<actor>` and could not open its key. The check now runs through `bnox-check-as`, which sets `BNOX_CHECK_KEY` to `$CREDENTIALS_DIRECTORY/person-<actor>` inside the unit (and fails, naming the credential, when it is missing). No other `--setenv` carried a specifier.
- **A check under a held mode's key acts as that mode** (bnox_mcp on bghubtest, v0.6.3-rc.1: "graph-status as bnox_mcp: bg: refused"): the thing's `EnvironmentFile=` wins over `systemd-run --setenv`, so the check used the mode's key with the thing's `BNOX_NATS_ACTOR` and inbox. `bnox-check-as` now sets `BNOX_NATS_ACTOR` and `BNOX_NATS_INBOX` too, inside the unit; the `--setenv`s are gone.
- **A key-holding thing's checks are told `BNOX_PEOPLE_GRANTS`** (D054, extending D051): the same JSON its units get. An `as/<actor>/` check finds its mode's orgs and grants as `BNOX_PEOPLE_GRANTS[BNOX_NATS_ACTOR]`; its `BNOX_ORGS` and `BNOX_GRANTS` stay the thing's. What every check is told is in `manual/validate.md`.

## v0.6.2 (2026-12-07)

Proven on bghubtest through v0.6.2-rc.1 with bnox_auth, bnox_id, bnox_graph and bnox_gs: no failed units after the switch and after a reboot; `bnox-validate` broker 4641 passed and 0 failed, and 59 passed, 0 failed and 1 skipped (a sources-listed route), both times; bnox_auth's streams check passes as the thing. The final release is rc.1's code (2d58693).

- **An all-parts thing's actor reads its streams' info** (D053, superseding D040): stream info and its durables' info, names and list, so its checks can inspect them; still no consume, pull, ack or message reads.

## v0.6.1 (2026-12-07)

Fixes from the things' installs on bghubtest (job J008). Proven there through v0.6.1-rc.1 and rc.2 with bnox_auth, bnox_id, bnox_graph and bnox_gs: no failed units after the switch and after a reboot; `bnox-validate` broker 4641 passed and 0 failed, and 58 passed, 2 failed (the things' own check dispatchers) and 2 skipped (a sources-listed route; bnox_auth's streams check, for v0.6.2's D053), before and after the reboot. The final release is rc.2's code (abd10aa).

- **State folders are made** (bnox_auth v0.2.0-rc.1): v0.6.0 wrote a tmpfiles line for `<home>/state/<name>` only, so systemd-tmpfiles made `<home>/state` as root and then refused the home → state transition; `state/<name>` was never made and a thing with `state` could not start. The parent is now made too, owned by the unit's user (0700), and an existing root-owned one is corrected. The state folders are `systemd.tmpfiles.settings.bnox-state`, one entry per path.
- **`bnox-validate` checks state folders**: each declared one and its parent exist with the unit's user and mode 700.
- **Inbound to a slirp container** (bnox_auth's routes; G114, D036 point 5): podman's port forwarder reaches the container at `10.0.2.100`, which the unit's IP filter dropped, so requests hung. A slirp container with a route now allows that address.
- **Big contracts publish** (bnox_gs's contract 21): the space unit passed a contract or playbook to `nats kv put` as an argument, which Linux caps at 128 KiB; it now goes through stdin.
- **Checks of a thing made only of separate parts** (bnox_auth): `bnox-validate` gave them an empty environment; they are now told the thing's identity (`BNOX_THING`, `BNOX_NATS_*`, `BNOX_ORGS`, …), without `BNOX_PART` or state paths.

## v0.6.0 (2026-12-07)

Proven on bghubtest (bgtest's server, wiped and reinstalled with nixos-anywhere; bnox-bg) through v0.6.0-rc.1 to rc.9. The final release is rc.9's code (83f44c3).

- **Fixtures**: echo, egress-probe and sandbox-probe, rootless podman included.
- **A real thing**: bnox_id v0.2.0. Its pinned deploy built its image and checks through the Nix daemon. It runs rootless as its own user, reads its orgs and bnox_id's packet, and its contract check and consumer work. Two code-only redeploys passed the deploy guard without a host rebuild, each republishing `bnox_id.version`.
- **A person's shell**: bh's NATS identity, plain `nats`, and `bnox-as`.
- **Validation**: `bnox-validate` had broker 286 passed and 0 failed, and 20 passed, 0 failed and 1 skipped (a route answering only its listed sources), before and after reboots (rc.5–rc.8).
- **Builds**: both evaluation test systems were built on the host before each rc tag.
- **Fixed during the proof**: bnox-validate's shellcheck failure (the loopback probe); a person's seed group (`bnox-person-<p>`); the echo probe judging by the reply; setup units on the JetStream API (natscli would not update a KV stream without a terminal); pinned builds through the Nix daemon; `<thing>.version` republished on deploy; D038's person shell and `bnox-as`; natscli contexts (`NATS_CONTEXT`).

The first release for bghub (bnox D012–D052; bnox-bg D643–D664). Based on v0.5.1. Spec: `docs/corpus/261206115859-FAA8.md`. **Breaking**: no legacy path, no unpinned pipeline, no component `domain`, no host-set `source`, `deps` as an attrset, one identity packet per machine.

- **Also since the first draft** (from the things' preparations and the proof):
  - D045: a packet per machine. D046: the deploy guard covers path artifacts and `manifestInputs`. D047: no accept probes on stored cells. D048: scratch orgs are packet orgs. D049: no deny cells. D050: `BNOX_GRANTS`. D051: `BNOX_PEOPLE_GRANTS` and checks under a held mode's key (`as/<actor>/`). D052: the Nix builders' outbound open.
  - An owner gets single messages from its own streams. A container gateway's people reach inside the container. `testSystems.<linux>.{broker,traffic}` let an x86_64 builder build both test hosts before a tag.
- **Removed**: `bnox.nats.legacy`, `validate.storedSubjects`, inbound's `legacyDomains` and the component `domain`; the unpinned pipeline (webhook receiver, dispatcher, `<thing>-sync`, `host.deploy.*`) and `branch`; the flake's `fixtures` output; the 0.x fixtures `demo-thing` and `mock-daemon`. Setting a removed option fails with the reason (`modules/removed.nix`).
- **Every thing pinned** (D023): `source` is internal, set from the pin.
- **bnox_id's packet** (D025, D028, D031, D032): `bnox.identity.packet`, read strictly; persons and modes are actors; every actor's orgs come from it (`"own"`/`"*"`: the grantee's orgs); a mode names its grants (`<owner>.<offer>`), covered by its person's; `bnox.identity.readers` hands the packet to a thing that asks (`identityPacket`).
- **Broker machinery** (D013, D014, D027, D029, D038): `space.buckets` (history, ttl, maxBytes, softBytes, memoryOnly), `space.consumers`, offers with `consume` (bnox-made durables `<grantee>-<offer>`, or filtered ephemeral consumers), key-scoped bucket access and `watch`; `space.responses` (many replies per request); one setup unit per owner (`bnox-nats-space-<owner>`) that also publishes `<thing>.contract`, `.version` and `.playbook.*` from the pinned commit.
- **Storage** (D015): `bnox.nats.storeMax` (JetStream's fixed `max_file_store`), `storeHeadroom`, `storeFit` (refuse|warn), soft caps and `bnox-store-attention`.
- **Reload, not restart** (D022): permission changes reload the broker; settings changes restart it.
- **Start order and the start check** (D016, D035): units ordered after the broker, keys, their setup and their callees; `PartOf` the broker; an `ExecStartPre` refuses to start when a callee's published contract is out of range; callee cycles refused. `deps` is `callee -> range` (`depContracts` gone).
- **What a thing declares** (D021, D024, D034, D038): `env` (host overrides declared keys only), `state`, `tmp`, shared folders (`bnox.shared.folders`/`grants`); the environment every unit is told (`BNOX_ORGS`, `BNOX_DEPS`, `BNOX_NATS_CONTRACTS`, `BNOX_BASE_URL`, `BNOX_INBOUND`, `BNOX_STATE_*`, …); `{home}` and `{package}` beside `{thing}`.
- **Agents and artifacts** (D018, D020, D033): `actorType = "agent"`; `hostInstall` switches (loginShell, nixLd, unixSockets); `cpuQuotaPercent`; `stopped`; `uses`; `hostFiles`; people's keys by consent and placement (`gateway.mode`, `heldKeys`) as credentials; `artifacts` (path or package; packages built at the pinned commit); static sites served from an artifact through inbound grants.
- **Separate parts** (D039–D042): `consumers` and `buckets` a part uses of its thing; an all-parts thing's actor has no consumer rights; thing-level slots stay out of parts.
- **bnox-validate** (D019, D026, D037): the broker (publish and subscribe probes, streamed replies), the echo fixture, outbound, loopback, inbound, each thing's checks (`checks = { package; }`) and `bnox.validate.checks`. Fixtures from bnox's own source: `bnox.fixtures.echo`, `.egress-probe`, `.sandbox-probe`.
- **Small fixes** (D036): podman's folders from the first boot (G164); a rootless stop not `failed`; `{thing}` in `outbound` and `routes`; default outbound for Caddy and the Nix builders.

## v0.5.1 (2026-12-05)

Proven on bgtest (bnox-bg S079) as v0.5.1-rc.1: the fixture `sandbox_probe`'s container part reaches only its listed loopback port, runs as image uid 1000 = its own user, and its files land in the reading group, read by the front; the unpinned build runs end to end; a rootless unit without an image is skipped; bnox_id moved to the new storage; `agenthub-validate` PASS and `bnox-validate` 14,911 checks passed, before and after a reboot. `{thing}` is proved by evaluation only.

A container part's sandbox and per-name things (bnox D010, D011; bza's ruling in bnox-agent 4A5G, approved in bnox-bg S079). Based on v0.5.0. See `manual/traffic.md`.

- **`hardening.loopback`**: a separate part's list of loopback ports (`"nats"` for the broker); its user reaches only those (and its own proxy) on loopback, per user in `bnox_egress`. Default null: every loopback port, as v0.5.0.
- **`hardening.imageUid`**: a container part's image user mapped to the part's user (`--userns=keep-id:uid=<n>,gid=<n>`).
- **`reads` paths setgid** (`2750`): what the target writes lands in the reading group.
- **Rootless image storage outside the home**, `/var/lib/bnox/rootless/<user>/storage` (bnox-bg G168): needed for keep-id under a home a part reads; every rootless user moves (images reload at the next start).
- **`{thing}` placeholder** (bnox D011, bnox-bg D641): in a manifest's `space` and a part's `own`, the host's name for the thing; one repo and tag pinned under several names, each its own owner (kiem: each persona its own thing).
- **Fix**: the unpinned pipeline's publishes use the thing's deploy identity (refused unauthenticated since v0.4.0).
- **Fix**: a rootless container unit is skipped, not failed, before its first image (it had looped and dragged `linger-users` into its start limit).
- Fixture `fixtures/sandbox-probe`: a front reading a per-instance container part's sessions; the part on a loopback list as image uid 1000.
- Evaluation tests: `tests/traffic.nix` (fixture `traffic/cell`).

## v0.5.0 (2026-12-05)

Proven on bgtest (bnox-bg S078) as v0.5.0-rc.1, the same system derivation as the one proved step by step: bnox_id rootless (start, restarts, redeploy, reboot), the other twelve things rootful and unchanged; bnox's egress table and lockdown in place of agenthub's; the probe's outbound through its own proxy (granted domains reached, others refused, its user, bnox_id and bh blocked direct); inbound local and public routes, sources refused; `agenthub-validate` PASS and `bnox-validate` 14,457 checks passed, before and after a reboot. Separate container parts and the tailnet level are proved by evaluation only.

Traffic (bnox D009; bnox-bg D639). Based on v0.4.0. See `manual/traffic.md`.

- **Rootless containers**: a thing's containers run as the thing's own user (`bnox.things.<name>.rootless`, default on; a host turns it off for a thing whose host config still assumes root). Slots as systemd credentials; image links built by root, loaded by the user; no private mount namespace for rootless units (bnox-bg G167).
- **Separate container parts**: a `separate` component may be a container; each instance its own user, rootless, actor, seed slot and home.
- **Outbound per actor**: `outbound` in the manifest (thing or part), the host's ceiling `bnox.outbound.grants.<actor>`, the overlap; a tinyproxy per actor (`bnox-out-<actor>`) and `HTTPS_PROXY` into its units; nftables table `bnox_egress`.
- **The lockdown**, on by default: everyone but root and `bnox.egress.allow` sends nothing off the host (DNS, DHCP, NTP excepted).
- **Inbound routes**: `routes` and `exposure` on a component; the host's `bnox.inbound.grants` (hostname, level `local`/`tailnet`/`public`, sources, tls); one Caddy site per hostname.
- Build services: one helper for pinned and unpinned builds (rootless per component; every unit of a component restarted, a unit's start limit cleared first).
- **Evaluation tests**: `tests/traffic.nix` beside `tests/broker.nix`.
- Fixture `fixtures/egress-probe`: a thing with outbound asks and a loopback responder, for proving a host.

## v0.4.0 (2026-12-05)

Proven on bgtest (bnox-bg S077) as v0.4.0-rc.1: bnox's keygen and auth took over with every seed kept; the twelve things on the legacy path, unchanged; the echo canary and the deploy events on the grammar in the host space; `agenthub-validate` PASS and `bnox-validate` 14,007 checks passed, before and after a reboot.

The broker (bnox D008; bnox-bg D634–D638). Based on v0.3.2, with `versions/0/4/0`'s NATS identity work reshaped. See `manual/broker.md`.

- **Subject grammar** `<root>.<kind>.<actor>.<org>.<owner>.<split>.<rest…>`: kinds `command`, `event`, `record`, `request`; one stream per (kind, owner, split), `<owner>-<kind>-<split>`; inboxes `<root>.inbox.<actor>.>`; the root a host setting (`bnox.nats.root`).
- **Spaces, offers, grants**: a thing's `.bnox` `space` (splits, own cells, offers) and the host's `bnox.nats.host`; cells outside an owner's space refused at evaluation; grants fill the actor and org slots.
- **Actor register** (`bnox.nats.actors`): things, agents, people, host services; one flat namespace.
- **Legacy path** (`bnox.nats.legacy`): host-written identities for owners not yet on the grammar; they may replace bnox's service identities.
- **Separate parts**: a host-install component with its own user, hardening (network localhost|none, memory and task caps, capabilities) and actor; per-instance parts; declared reads across parts.
- **Keygen and auth** are bnox's (`bnox-nats-keygen`, `bnox-nats-auth`, `bnox-nats-streams`); existing seeds kept. `ops` gets `$JS.API.>` only.
- **Deploy events** of pinned things in the host space, under each deploy unit's own identity (`bnox-deploy-<thing>`).
- **`bnox-validate`**: refusal probes for every identity, accept probes only where nothing is stored; one connection per identity (`pkgs/bnox-nats-probe`).
- **Evaluation tests**: `nix flake check` (`tests/broker.nix`).
- `bnox-release`: refuses a release with container components and no `images.x86_64-linux` output (found by bnox-agent).
- Not in v0.4.0: outbound and inbound traffic per thing (v0.5.0), separate container parts.

## v0.3.2 (2026-12-04)

Proven on bgtest (bnox-bg S076): all twelve of its things deployed from pinned releases with `bnox-deploy`; the manifest guard, a code-only release and a rollback tested; `agenthub-validate` PASS.

Based on `versions/0/3/1`. Pinned things (bnox-bg D630, D631, D632; bnox D007):

- **Pins file** (`bnox.pins.file`, JSON, one per host): each thing's repo, tag, commit, content hash and `.bnox` folder. A pinned thing's manifest is read from exactly that commit at rebuild; no flake input per thing.
- **Pinned deploys without sudo or a rebuild**: `bnox-deploy <ssh-dest> <pins path>`, run in the host repo, pushes each pinned thing's tag to `/srv/<name>` and the host repo's commit to `/srv/bnox-host.git`, then asks the host (`bnox-deploy-request`) to deploy what changed. The host builds each changed thing from its git objects (`<name>-build`), restarts it and reports. Deployers are users in `bnox.pins.deployers` (group `bnox-deploy`). The host never fetches from GitHub.
- **Guard**: a release whose `.bnox` differs from the one the host was built with is refused (rebuild first); so is a thing not yet in the host's build.
- **Versioned deps**: a manifest may name its `contract` version and `depContracts.<dep> = ">=N <M"`; checked at evaluation (and so at deploy).
- **Tools** (flake packages, Linux and macOS): `bnox-pin`, `bnox-deploy`, `bnox-release` (the release script thing repos copy as `tools/scripts/release`).
- Unpinned things deploy as in 0/3/1.
- Fixed while proving it: deployers' pushes need `safe.directory` for the root-owned shared repos; the host repo's deploy ref may move backwards (rollback); `bnox-release` handles flakes with several images and a repo's own `tools/scripts/release-test`.
