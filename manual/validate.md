# bnox-validate (v0.11.1)

```bash
sudo bnox-validate
```

Proves a host against its own config and counts pass, fail and skip; it changes nothing (bnox D019, D037; bnox-bg D651). There is no host validate script: host-specific checks use the things' format.

| Part | What it proves |
|---|---|
| broker | every identity refused where it may not publish or subscribe, accepted on its unstored granted cells (subscriptions included, watch grants too); an owner with `responses` answers one request as many times as declared; anonymous connections refused |
| echo fixture | with `bnox.fixtures.echo.enable`: a granted caller (`bnox-validate`) gets its body back, `ops` is refused |
| outbound | as each actor's user: a granted destination through its own proxy (the tunnel and a TLS handshake, so a non-HTTP port such as 993 passes; v0.8.2), an ungranted one refused by the proxy, a direct connection off the host dropped |
| loopback | as each part's user with a list: each listed port reached (answered or refused), an unlisted port dropped |
| inbound | every granted route answers through Caddy; a path outside the routes answers 404; a route below `public` refuses a request from the host's outside address (skipped without one); a route limited to listed sources is skipped |
| state folders | each declared state folder and its parent `/var/lib/<user>/state` exists, owned by the unit's user, mode 700 (v0.6.1) |
| durables | every bnox-made durable (an owner's own and the grantees') has its declared filters, policies, ack wait, max deliver and max ack pending, read as `ops` (v0.7.2, D060) |
| backup | with `bnox.nats.backup`: as `bnox-backup`, each listed stream answers its info and a snapshot request; an update of it and the info of an unlisted stream are refused (v0.8.0, D062) |
| contracts bucket | each facet the build plans has its key published (`<thing>.facet.<name>`, `<thing>.org.<org>.facet.<name>`), and every published facet passes `bnox-facet check`; every key bnox writes nowhere (not a thing's `contract`, `version`, `playbook.*`, their `.org.<org>.` forms or a facet key) is a FAIL naming it. bnox never deletes such a key: check it (a thing no longer pinned may still need its keys for a rollback), then delete it by hand as `ops`, `nats kv del <root>-contracts <key>` (v0.11.1, D134, D136); v0.12.0 (D148): each item a published backup facet names (not secret) and this build does not cover (`bnox.nats.backup`) is a skip naming it |
| things' checks | each thing's checks package, built at its pinned commit, each executable run as the thing with its environment; a thing made only of separate parts gets the thing's identity (v0.6.1) |
| host checks | each package in `bnox.validate.checks` |

## A thing's checks (D019)

```nix
checks = { package = "bnox-checks"; };    # .bnox/thing.nix: packages.<system>.bnox-checks
```

Each executable in the package's `bin/` is one check. Executables in `as/<actor>/` run under a people's mode key the thing holds ([identity.md](./identity.md)), with the key as the credential `person-<actor>` (`BNOX_CHECK_KEY` is its path) and `BNOX_NATS_ACTOR`/`BNOX_NATS_INBOX` set to that actor; a folder for a key it doesn't hold fails (D051). Its `BNOX_ORGS` and `BNOX_GRANTS` stay the thing's; its mode's orgs and grants are its own entry in `BNOX_PEOPLE_GRANTS`, `BNOX_PEOPLE_GRANTS[BNOX_NATS_ACTOR]` (D054). A check runs as the thing's user (`systemd-run`), told what the thing's units are told (`BNOX_THING`, `BNOX_NATS_*`, `BNOX_ORGS`, `BNOX_GRANTS`, …, and `BNOX_PEOPLE_GRANTS` when the thing holds people's keys) plus `BNOX_CHECK_MODE=validate` and its outbound proxy, with its `nats_seed` slot (not for an `as/<actor>/` check). Exit 0 passes, 1 fails, 77 skips (give the reason on stderr). Output lines are prefixed with the check's name.

## The evaluation tests

`nix flake check` builds `checks.<linux>.broker` and `.traffic` (`tests/*.nix`); each fails naming every expectation that does not hold.
