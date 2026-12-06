# v0.6.0: options removed with the legacy path and the unpinned pipeline
# (bnox D012 items 6 and 12; bnox-bg D652, D659). Setting one fails
# evaluation with the reason.
{ lib, ... }:
let
  gone = path: why: lib.mkRemovedOptionModule path "bnox v0.6.0 removed it: ${why}";
in
{
  imports = [
    (gone [ "bnox" "nats" "legacy" ] "every owner is on the grammar; declare a space in the thing's .bnox (D012 item 6)")
    (gone [ "bnox" "nats" "validate" "storedSubjects" ] "it went with the legacy path; streams are declared in a space (D012 item 6)")
    (gone [ "bnox" "deployment" "webhook" ] "the unpinned pipeline is gone; deploy pinned things with bnox-deploy (D012 item 12)")
    (gone [ "bnox" "platform" "staticSites" ] "a static site is a component with routes granted in bnox.inbound.grants (D020)")
  ];
}
