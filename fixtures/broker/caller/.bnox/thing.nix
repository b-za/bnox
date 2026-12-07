# v0.6.0 (bnox D016, D035): a thing that calls shop at contract 3;
# v0.7.0 (D056, D057): with the offer it needs, and its name fixed
{ nats = true; components = [ "main" ]; deps = { shop = { range = ">=3 <4"; offers = [ "buyer" ]; }; }; fixedName = "caller"; space = { }; }
