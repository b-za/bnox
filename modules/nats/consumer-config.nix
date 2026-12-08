# A bnox-made durable's declared config (the space unit sends it; v0.7.2,
# D060: bnox-validate compares the live one with it).
{ lib, pkgs }:
k:
let
  ns = sec: sec * 1000 * 1000 * 1000;
in
pkgs.writeText "${k.stream}-${k.durable}.json" (
  builtins.toJSON (
    {
      durable_name = k.durable;
      deliver_policy = k.deliver;
      ack_policy = "explicit";
      ack_wait = ns k.ackWaitSec;
      max_deliver = k.maxDeliver;
      max_ack_pending = k.maxAckPending;
      replay_policy = "instant";
    }
    // lib.optionalAttrs (builtins.length k.filters == 1) { filter_subject = builtins.head k.filters; }
    // lib.optionalAttrs (builtins.length k.filters > 1) { filter_subjects = k.filters; }
  )
)
