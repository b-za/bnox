{ shape = "webapp"; ingressPort = 18400; routes = [ "/app" ]; exposure = "public"; tmp = { sizeMiB = 512; }; env.PORT = "18400"; }
