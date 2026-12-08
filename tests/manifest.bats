#!/usr/bin/env bats
# The checks of the manifest as Monit runs them. Debian's monit.service
# keeps only CAP_DAC_READ_SEARCH, CAP_NET_RAW and CAP_SYS_PTRACE, so a
# command check runs as root without CAP_DAC_OVERRIDE: it cannot connect
# to the Redis socket (redis:redis 0770). With keel 0.23.138 (keel#389)
# Monit restarted a healthy Redis every 2 cycles, then stopped watching
# it. The probe asks Redis on the loopback port, where the default user
# may run INFO.

MANIFEST="$BATS_TEST_DIRNAME/../overlay/usr/share/keel/appliances/nextcloud.yaml"

command_of() {
    python3 - "$MANIFEST" "$1" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
for check in doc.get("checks") or []:
    if check["name"] == sys.argv[2]:
        print(" ".join(check.get("command") or []))
PY
}

@test "the redis probe asks the loopback port, not the socket" {
    run command_of redis
    [ "$status" -eq 0 ]
    [ "$output" = "/usr/bin/redis-cli -h ::1 -p 6379 INFO server" ]
}

@test "no command check reads a socket under /run" {
    run python3 - "$MANIFEST" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
bad = [c["name"] for c in doc.get("checks") or []
       if c.get("type") == "command"
       and any(part.startswith("/run/") for part in c.get("command") or [])]
print(" ".join(bad))
PY
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "the port of the probe is the port the redis process listens on" {
    run python3 - "$MANIFEST" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
ports = [l["port"] for p in doc["processes"] if p["name"] == "redis"
         for l in p.get("listen") or []]
print(ports)
PY
    [ "$output" = "[6379]" ]
}
