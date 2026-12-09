#!/usr/bin/env bats
# The nginx routes of the overlay. In the cloud modes the front of keel-web
# (keel-front.d) answers first, with Coraza: the Core Rule Set answered 403
# for /config/config.php (rule 930130) and /data/nextcloud.log (rule
# 920440), where the route of the site answers 404 on a single node
# (commissioning, 2026-11-12). The front answers the forbidden paths of the
# site itself, with the same 404, so every mode gives one answer. The paths
# that start with a dot stay with the site: Anubis serves its challenge
# under /.within.website/ on the front.

bats_require_minimum_version 1.5.0

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    SITE="$REPO/overlay/etc/nginx/keel-default.d/60-keel-nextcloud.conf"
    SLOTMAP="$REPO/overlay/etc/nginx/conf.d/keel-nextcloud-slot.conf"
    FRONT="$REPO/overlay/etc/nginx/keel-front.d/60-keel-nextcloud.conf"
}

# _denied FILE: the locations of FILE that answer 404 and nothing else
_denied() {
    grep -E '^location .*\{ return 404; \}$' "$1"
}

@test "the route of the site has forbidden paths" {
    run _denied "$SITE"
    [ "$status" -eq 0 ]
    [[ "$output" == *'config|lib'* ]]
    [[ "$output" == *'|data)'* ]]
}

@test "the front answers every forbidden path of the site with the same 404" {
    local line missing=()
    while IFS= read -r line; do
        grep -qxF -- "$line" "$FRONT" || missing+=("$line")
    done < <(_denied "$SITE" | grep -vF '^/(?:\.|')
    grep -qxF 'location ~ ^/(?:autotest|occ|issue|indie|db_|console) { return 404; }' "$FRONT" \
        || missing+=(autotest)
    if [[ ${#missing[@]} -gt 0 ]]; then
        printf 'not in the front: %s\n' "${missing[@]}"
        return 1
    fi
}

@test "the front denies no path that starts with a dot" {
    # "^/(?:\." or "^/\." would take /.within.website/ and /.well-known/
    [ -z "$(_denied "$FRONT" | grep -F -e '^/(?:\.' -e '^/\.')" ]
}

@test "the front denies the paths before it sends the sync paths on" {
    deny=$(grep -n 'return 404' "$FRONT" | head -1 | cut -d: -f1)
    sync=$(grep -n 'remote' "$FRONT" | grep location | head -1 | cut -d: -f1)
    [ -n "$deny" ] && [ -n "$sync" ]
    [ "$deny" -lt "$sync" ]
}

# The lease (keel-nextcloud#19). A node whose root file system died keeps
# the open mark in /run (tmpfs) and nginx in memory, but the gate cannot
# run any more. Each location that reads the open mark also needs a mark of
# the present 10 s slot, which only the gate writes. The answer then has a
# body of its own: error_page 503 of keel-web reads /50x.html from the
# root file system, and on a dead file system that read gives 500.

@test "each location that reads the open mark also reads the lease, with a body of its own" {
    local opens leases bodies
    opens=$(grep -c 'if (!-f /run/keel-nextcloud/open)' "$SITE")
    leases=$(grep -c 'if (!-f /run/keel-nextcloud/lease/$keel_nextcloud_slot)' "$SITE")
    bodies=$(grep -c 'return 503 "' "$SITE")
    [ "$opens" -eq 3 ]
    [ "$leases" -eq "$opens" ]
    [ "$bodies" -eq "$opens" ]
    # the slot comes from the map of conf.d, never from an "if" with "set" in
    # a location: such an "if" drops try_files (image round 2026-12-08)
    [ "$(grep -c 'if ($msec' "$SITE")" -eq 0 ]
    grep -q '^map $msec $keel_nextcloud_slot {' "$SLOTMAP"
}

# _nginx_start: the route of the site in a server of a scratch nginx, with
# the paths of /run, of the code tree and of PHP-FPM moved into the
# scratch directory. NGINX_TEST_BIN names the binary (not NGINX, which nginx reads itself); with no nginx the test skips.
_nginx_start() {
    NGINX_BIN="${NGINX_TEST_BIN:-$(command -v nginx || true)}"
    [[ -n "$NGINX_BIN" && -x "$NGINX_BIN" ]] || skip "no nginx binary (set NGINX_TEST_BIN)"
    S="$BATS_TEST_TMPDIR"
    mkdir -p "$S/conf" "$S/run" "$S/www" "$S/default" "$S/logs" "$S/tmp"
    : > "$S/www/remote.php"
    echo "keel-web 50x page" > "$S/default/50x.html"
    : > "$S/conf/fastcgi_params"
    echo 'types { text/html html; }' > "$S/conf/mime.types"
    sed -e "s|/run/keel-nextcloud|$S/run|g" -e "s|/var/www/nextcloud|$S/www|g" \
        -e "s|unix:/run/php/php-fpm.sock|unix:$S/php.sock|" "$SITE" > "$S/conf/site.conf"
    PORT=$((20000 + RANDOM % 20000))
    cat > "$S/conf/nginx.conf" <<CONF
daemon on;
pid $S/nginx.pid;
error_log $S/logs/error.log;
events {}
http {
    access_log off;
    # keel-web 0.4.4 defines it (keel-web-scheme.conf)
    map \$https \$keel_web_https { default \$https; }
    include $SLOTMAP;
    client_body_temp_path $S/tmp/body;
    fastcgi_temp_path $S/tmp/fastcgi;
    proxy_temp_path $S/tmp/proxy;
    uwsgi_temp_path $S/tmp/uwsgi;
    scgi_temp_path $S/tmp/scgi;
    server {
        listen 127.0.0.1:$PORT;
        root $S/default;
        error_page 500 502 503 504 /50x.html;
        include $S/conf/site.conf;
        location = /50x.html { internal; }
    }
}
CONF
    "$NGINX_BIN" -p "$S" -c "$S/conf/nginx.conf" -t
    "$NGINX_BIN" -p "$S" -c "$S/conf/nginx.conf"
}

_nginx_stop() {
    [[ -f "${S-}/nginx.pid" ]] && kill "$(cat "$S/nginx.pid")" 2> /dev/null || true
}

# _lease: the marks of the present slot and the next three
_lease() {
    local now
    now=$(date +%s)
    mkdir -p "$S/run/lease"
    for i in 0 1 2 3; do : > "$S/run/lease/$((now / 10 + i))"; done
}

@test "nginx: closed with no open mark, the page of keel-web" {
    _nginx_start
    run curl -s -w ' %{http_code}' "http://127.0.0.1:$PORT/remote.php/dav/"
    _nginx_stop
    [[ "$output" == "keel-web 50x page"*" 503" ]]
}

@test "nginx: the open mark with no lease answers 503 with no file read" {
    _nginx_start
    : > "$S/run/open"
    rm "$S/default/50x.html"
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/remote.php/dav/"
    local dav=$output
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/"
    local root=$output
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/apps/files/"
    _nginx_stop
    [ "$dav" = 503 ]
    [ "$root" = 503 ]
    [ "$output" = 503 ]
}

@test "nginx: the open mark with a lease of the past answers 503" {
    _nginx_start
    : > "$S/run/open"
    mkdir -p "$S/run/lease"
    : > "$S/run/lease/$(( $(date +%s) / 10 - 1 ))"
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/remote.php/dav/"
    _nginx_stop
    [ "$output" = 503 ]
}

@test "nginx: the open mark and the lease send the request to PHP-FPM" {
    _nginx_start
    : > "$S/run/open"
    _lease
    # no PHP-FPM listens in the test: 502 shows that nginx sent it on
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/remote.php/dav/"
    _nginx_stop
    [ "$output" = 502 ]
}

@test "nginx: a route of the front controller goes to index.php, not to a file" {
    _nginx_start
    : > "$S/run/open"
    _lease
    : > "$S/www/index.php"
    # /login is no file: try_files sends it to /index.php/login, and no PHP-FPM
    # listens in the test, so 502; 404 means nginx looked for a file "login"
    run curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/login"
    _nginx_stop
    [ "$output" = 502 ]
}

# The build runs "nginx -t" on a stand-in http block in conf.d/main. That
# block must include each map the route reads: the build of image round
# 2026-12-08 stopped on 'unknown "keel_nextcloud_slot" variable', because
# the block did not include the map of conf.d. This test runs that block.
@test "nginx: the test block of conf.d/main accepts the route of the site" {
    NGINX_BIN="${NGINX_TEST_BIN:-$(command -v nginx || true)}"
    [[ -n "$NGINX_BIN" && -x "$NGINX_BIN" ]] || skip "no nginx binary (set NGINX_TEST_BIN)"
    S="$BATS_TEST_TMPDIR"
    mkdir -p "$S/conf" "$S/tmp" "$S/default.d" "$S/logs"
    echo 'types { text/html html; }' > "$S/conf/mime.types"
    : > "$S/conf/fastcgi_params"
    # keel-web 0.4.4 defines it (keel-web-scheme.conf)
    echo 'map $https $keel_web_https { default $https; }' > "$S/conf/keel-web-scheme.conf"
    cp "$SITE" "$S/default.d/"
    sed -n "/^cat > \"\$NGINX_TEST\" <<'EOF'\$/,/^EOF\$/p" "$REPO/conf.d/main" | sed '1d;$d' \
        | sed -e "s|^pid .*|pid $S/nginx.pid;|" \
              -e "s|/etc/nginx/mime.types|$S/conf/mime.types|" \
              -e "s|/etc/nginx/conf.d/keel-web-scheme.conf|$S/conf/keel-web-scheme.conf|" \
              -e "s|/etc/nginx/conf.d/keel-nextcloud-slot.conf|$SLOTMAP|" \
              -e "s|/etc/nginx/keel-default.d/|$S/default.d/|" \
              -e "s|^http {|http { access_log off; client_body_temp_path $S/tmp/b; fastcgi_temp_path $S/tmp/f; proxy_temp_path $S/tmp/p; uwsgi_temp_path $S/tmp/u; scgi_temp_path $S/tmp/s;|" \
        > "$S/conf/nginx.conf"
    grep -q "include $S/default.d/\*.conf;" "$S/conf/nginx.conf"
    run "$NGINX_BIN" -p "$S" -c "$S/conf/nginx.conf" -t
    echo "$output"
    [ "$status" -eq 0 ]
}
