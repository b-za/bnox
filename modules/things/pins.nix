# Pinned things (v0.3.2; bnox-bg D630, D631, D632).
#
# A host repo keeps one pins file per host (`bnox.pins.file`, JSON): each
# thing's repo url, tag, commit (rev), content hash (narHash) and the folder
# holding its `.bnox/` (dir). At rebuild bnox reads each pinned thing's
# manifest from exactly that commit — no flake input per thing. At deploy the
# person working in the host repo runs `bnox-deploy` (see ../deployment/
# pinned.nix): it pushes the host repo's commit and each thing's pinned commit
# to the host over SSH, and the host builds each changed thing from that
# commit's git objects. No sudo, no rebuild, no GitHub access on the host.
#
# pins.json:
#   { "things": { "<name>": { "url": "git+ssh://git@github.com/o/r.git",
#       "tag": "v0.1.0", "rev": "<40 hex>", "narHash": "sha256-…",
#       "dir": "<folder holding .bnox, '.' for the repo root>" } } }
{ lib, config, ... }:
let
  cfg = config.bnox.pins;

  pinType = lib.types.submodule {
    options = {
      url = lib.mkOption {
        type = lib.types.str;
        description = "The thing repo's git url, as `git` and Nix's git fetcher take it.";
      };
      tag = lib.mkOption {
        type = lib.types.str;
        description = "The release tag (vX.Y.Z).";
      };
      rev = lib.mkOption {
        type = lib.types.strMatching "[0-9a-f]{40}";
        description = "The tag's commit.";
      };
      # v0.11.2 (D146; bghub QWNT): exactly an SRI sha256. Nix reads a
      # correct hash with junk after it and ignores the junk; the form is
      # checked here instead
      narHash = lib.mkOption {
        type = lib.types.strMatching "sha256-[A-Za-z0-9+/]{43}=";
        description = "The commit's content hash (SRI sha256, `sha256-` and 44 base64 characters), as `nix flake prefetch` reports it.";
      };
      dir = lib.mkOption {
        type = lib.types.str;
        default = ".";
        description = "The folder in the repo holding the thing's `.bnox/`.";
      };
    };
  };

  pinSource =
    pin:
    let
      tree = builtins.fetchTree {
        type = "git";
        url = pin.url;
        rev = pin.rev;
        narHash = pin.narHash;
      };
    in
    if pin.dir == "." then "${tree}" else "${tree}/${pin.dir}";
  pinsJson = if cfg.file == null then { things = { }; } else lib.importJSON cfg.file;
in
{
  options.bnox.pins = {
    file = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "This host's pins file (JSON). Things named in it are pinned: their manifest is read from the pinned commit and their code deploys with bnox-deploy.";
    };
    repoPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "hosts/myhost/pins.json";
      description = "The pins file's path inside the host repo, where the host reads it at deploy.";
    };
    deployers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Users who may deploy pinned things (members of the bnox-deploy group): they push over SSH, no sudo.";
    };
  };

  options.bnox.things = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          options.pin = lib.mkOption {
            type = lib.types.nullOr pinType;
            default = null;
            description = "Set from the pins file: the thing's pinned release.";
          };
          # a pinned thing's manifest comes from its pinned commit
          config.source = lib.mkIf (config.pin != null) (lib.mkDefault (pinSource config.pin));
        }
      )
    );
  };

  config = {
    bnox.things = lib.mapAttrs (_: pin: { pin = lib.mkDefault pin; }) (pinsJson.things or { });
    # v0.6.0 (D023): every thing is pinned; its source comes from the pin
    assertions = lib.concatLists (
      lib.mapAttrsToList (
        n: t:
        lib.optional (t.enable && t.pin == null && !t.fixture) {
          assertion = false;
          message = "bnox: thing \"${n}\" is not pinned: every thing comes from a pinned release (bnox D023); add it to the pins file";
        }
        ++ lib.optional (t.enable && t.pin != null && t.fixture) {
          assertion = false;
          message = "bnox: thing \"${n}\" is pinned and marked as a fixture";
        }
        ++ lib.optional (t.enable && t.pin != null && t.source != pinSource t.pin) {
          assertion = false;
          message = "bnox: thing \"${n}\" sets source; it comes from the pin (bnox D023)";
        }
      ) config.bnox.things
    ) ++ [
      {
        assertion = cfg.file == null || cfg.repoPath != null;
        message = "bnox: bnox.pins.file is set but bnox.pins.repoPath is not (the host reads the pins file from the host repo at deploy).";
      }
    ];
  };
}
