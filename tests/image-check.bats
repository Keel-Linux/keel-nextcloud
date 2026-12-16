#!/usr/bin/env bats
# Unit tests of bin/keel-nextcloud-image-check against a scratch tree
# (ROOT), with the owner of each path as stat reports it for the user who
# runs the tests.

bats_require_minimum_version 1.5.0

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    CHECK="$REPO/bin/keel-nextcloud-image-check"
    ROOT="$BATS_TEST_TMPDIR/root"
    me="$(id -un):$(id -gn)"
    mkdir -p "$ROOT/var/www/nextcloud/config" "$ROOT/var/www/nextcloud/custom_apps" \
        "$ROOT/var/lib/nextcloud/data" "$ROOT/var/log/nextcloud"
    : > "$ROOT/var/www/nextcloud/version.php"
    mkdir -p "$ROOT/var/www/nextcloud/apps/keel_durable/appinfo"
    : > "$ROOT/var/www/nextcloud/apps/keel_durable/appinfo/info.xml"
    local file
    for file in /etc/nginx/keel-default.d/60-keel-nextcloud.conf \
            /etc/nginx/keel-front.d/60-keel-nextcloud.conf \
            /etc/nginx/keel-static.d/60-keel-nextcloud.conf \
            /etc/coreruleset/plugins/keel-nextcloud-before.conf \
            /etc/redis/redis.conf.d/20-keel-nextcloud.conf \
            /etc/systemd/system/keel-nextcloud-gate.timer \
            /etc/systemd/system/keel-nextcloud-cron.timer \
            /etc/systemd/system/keel-nextcloud-gate-watch.service \
            /etc/systemd/system/keel-nextcloud-cron.service \
            /etc/systemd/system/keel-nextcloud-backup.service \
            /etc/systemd/system/keel-nextcloud-backup.timer \
            /usr/lib/keel-nextcloud/keel-nextcloud-gate \
            /usr/lib/keel-nextcloud/keel-nextcloud-cron \
            /usr/lib/keel-nextcloud/keel-nextcloud-backup \
            /usr/lib/inithooks/firstboot.d/40nextcloud \
            /usr/share/keel/appliances/nextcloud.yaml; do
        mkdir -p "$ROOT$(dirname "$file")"
        : > "$ROOT$file"
    done
    echo 'include /etc/redis/redis.conf.d/*.conf' > "$ROOT/etc/redis/redis.conf"
    # the dpkg database of the tree: the server and mariadb-backup of one
    # version (decision 0104)
    status_db mariadb-server 1:11.8.9+ds-0+deb13u1 mariadb-backup 1:11.8.9+ds-0+deb13u1
    # stat answers root:root for version.php and the web user for the rest
    STUBS="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$STUBS"
    cat > "$STUBS/stat" <<SH
#!/bin/bash
case "\$3" in
    *version.php) echo "\${NC_TEST_CODE_OWNER:-root:root}" ;;
    *) /usr/bin/stat "\$@" ;;
esac
SH
    chmod +x "$STUBS/stat"
    export PATH="$STUBS:$PATH" ROOT WEB_OWNER="$me"
}

# status_db NAME VERSION...: a dpkg status file in ROOT with these packages
# installed
status_db() {
    mkdir -p "$ROOT/var/lib/dpkg"
    : > "$ROOT/var/lib/dpkg/status"
    while [ "$#" -ge 2 ]; do
        printf 'Package: %s\nStatus: install ok installed\nArchitecture: amd64\nVersion: %s\n\n' "$1" "$2" \
            >> "$ROOT/var/lib/dpkg/status"
        shift 2
    done
}

@test "a good tree passes" {
    run "$CHECK"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "code that is not root's fails" {
    NC_TEST_CODE_OWNER=www-data:www-data run "$CHECK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"is not root's"* ]]
}

@test "a config.php, a pair file, CAN_INSTALL, an ACL, a pool or an open gate in the image fail" {
    : > "$ROOT/var/www/nextcloud/config/config.php"
    : > "$ROOT/var/www/nextcloud/config/keel-pair.config.php"
    : > "$ROOT/var/www/nextcloud/config/CAN_INSTALL"
    : > "$ROOT/etc/redis/redis.conf.d/50-keel-nextcloud-acl.conf"
    mkdir -p "$ROOT/etc/php/8.4/fpm/pool.d" "$ROOT/run/keel-nextcloud"
    : > "$ROOT/etc/php/8.4/fpm/pool.d/zz-keel-nextcloud.conf"
    : > "$ROOT/run/keel-nextcloud/open"
    run "$CHECK"
    [ "$status" -eq 6 ]
}

@test "a missing directory, file or include fails, one line each" {
    rmdir "$ROOT/var/log/nextcloud"
    rm "$ROOT/usr/share/keel/appliances/nextcloud.yaml" "$ROOT/var/www/nextcloud/version.php"
    : > "$ROOT/etc/redis/redis.conf"
    run "$CHECK"
    [ "$status" -eq 4 ]
    [[ "$output" == *"no Nextcloud code"* ]]
    [[ "$output" == *"no directory $ROOT/var/log/nextcloud"* ]]
    [[ "$output" == *"nextcloud.yaml is not in the image"* ]]
    [[ "$output" == *"does not include redis.conf.d"* ]]
}

@test "a directory of the wrong owner and the check page of lnmp fail" {
    WEB_OWNER=nobody:nogroup run "$CHECK"
    [ "$status" -eq 4 ]
    mkdir -p "$ROOT/usr/lib/inithooks/firstboot.d"
    : > "$ROOT/usr/lib/inithooks/firstboot.d/40lnmp-check"
    run "$CHECK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"40lnmp-check of lnmp is still there"* ]]
}

@test "a missing cron unit or cron program fails" {
    rm "$ROOT/etc/systemd/system/keel-nextcloud-cron.service" \
        "$ROOT/usr/lib/keel-nextcloud/keel-nextcloud-cron"
    run "$CHECK"
    [ "$status" -eq 2 ]
    [[ "$output" == *"keel-nextcloud-cron.service is not in the image"* ]]
    [[ "$output" == *"keel-nextcloud-cron is not in the image"* ]]
}

@test "a tree with no app keel_durable fails" {
    rm -r "$ROOT/var/www/nextcloud/apps/keel_durable"
    run "$CHECK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"keel_durable"* ]]
}

@test "no mariadb-backup fails: a replica would be seeded by the dump (0104)" {
    status_db mariadb-server 1:11.8.9+ds-0+deb13u1
    run "$CHECK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"mariadb-backup is not installed"* ]]
}

@test "a mariadb-backup of another version than the server fails (0104)" {
    status_db mariadb-server 1:11.8.9+ds-0+deb13u1 mariadb-backup 1:11.8.6-0+deb13u1
    run "$CHECK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"mariadb-backup 1:11.8.6-0+deb13u1 is not the version of mariadb-server 1:11.8.9+ds-0+deb13u1"* ]]
}
