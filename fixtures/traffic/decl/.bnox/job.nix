{ shape = "daemon"; runtime = "host-install"; execStart = "{home}/bin/job"; state.cache = { mount = "/unused"; }; shared.archive = { access = "ro"; mount = "/archive"; }; }
