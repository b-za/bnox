# v0.12.0 (D148 item 1): hosts the backup facet (description and schema
# copied from bnox-backup at e56c09d)
{ nats = true; components = [ "main" ]; space = { }; artifacts."facet-backup" = { path = "facets/backup.json"; }; }
