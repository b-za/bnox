# v0.12.0 (D148 item 1): uses the backup facet: two streams, a bucket, a
# state folder and a secret state item
{
  nats = true;
  components = [ "main" ];
  space = {
    splits.event.main = { };
    splits.record.main = { };
    buckets.notes = { };
    own.publish = [ "event.*.*.{thing}.main.>" "record.*.*.{thing}.main.>" ];
  };
  state = { db = { mount = "/db"; }; session = { mount = "/session"; }; };
  facets.backup = { manifest = "backup.json"; };
}
