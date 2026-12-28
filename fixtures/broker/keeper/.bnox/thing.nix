# v0.12.0 (D152): a thing with state folders and a secret slot, for the
# backup read helper's grants
{ nats = true; components = [ "main" ]; space = { }; state = { db = { mount = "/db"; }; files = { mount = "/files"; }; }; secrets = [ "api_key" ]; }
