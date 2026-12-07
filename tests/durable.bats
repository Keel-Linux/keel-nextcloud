#!/usr/bin/env bats
# The app keel_durable (keel-nextcloud#17): an upload that Nextcloud
# acknowledged must be on the disk. In case C7 of the failure campaign of
# 2026-12-07 the files of the last 27 s before a dead root file system were
# empty after the restart: Nextcloud answered 201 before ext4 wrote the
# data. The app calls fsync() on the file and on its directory when the
# file was written, before the answer, on local storage only.
#
# The runner host has no php: the PHP tests skip with no php binary.
# PHP_TEST_BIN names another binary.

bats_require_minimum_version 1.5.0

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    APP="$REPO/overlay/usr/share/keel-nextcloud/apps/keel_durable"
    PHP_BIN="${PHP_TEST_BIN:-$(command -v php || true)}"
}

_need_php() {
    [[ -n "$PHP_BIN" && -x "$PHP_BIN" ]] || skip "no php binary (set PHP_TEST_BIN)"
}

@test "the app has its info, its bootstrap, its listener and its sync" {
    [ -f "$APP/appinfo/info.xml" ]
    [ -f "$APP/lib/AppInfo/Application.php" ]
    [ -f "$APP/lib/Listener/SyncListener.php" ]
    [ -f "$APP/lib/Durable.php" ]
    grep -q '<id>keel_durable</id>' "$APP/appinfo/info.xml"
    grep -q '<namespace>KeelDurable</namespace>' "$APP/appinfo/info.xml"
}

@test "the app accepts the major version of the Nextcloud that conf.d/main pins" {
    local major
    major=$(sed -n 's/^NC_VERSION=\([0-9]*\)\..*/\1/p' "$REPO/conf.d/main")
    [ -n "$major" ]
    grep -q "<nextcloud min-version=\"$major\" max-version=\"$major\"/>" "$APP/appinfo/info.xml"
}

@test "the bootstrap registers the listener for NodeWrittenEvent" {
    grep -q 'registerEventListener(NodeWrittenEvent::class, SyncListener::class)' \
        "$APP/lib/AppInfo/Application.php"
    grep -q '^use OCP\\Files\\Events\\Node\\NodeWrittenEvent;' "$APP/lib/AppInfo/Application.php"
}

@test "the listener asks for local storage before it asks for a local path" {
    local file="$APP/lib/Listener/SyncListener.php" local_line path_line
    local_line=$(grep -n -- "->instanceOfStorage(self::LOCAL_STORAGE)" "$file" | head -1 | cut -d: -f1)
    path_line=$(grep -n -- "->getLocalFile(" "$file" | head -1 | cut -d: -f1)
    [ -n "$local_line" ] && [ -n "$path_line" ]
    [ "$local_line" -lt "$path_line" ]
    grep -qF "LOCAL_STORAGE = 'OC\\Files\\Storage\\Local';" "$file"
}

@test "php -l accepts each file of the app" {
    _need_php
    local file
    while IFS= read -r file; do
        run "$PHP_BIN" -n -l "$file"
        [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    done < <(find "$APP" -name '*.php')
}

@test "Durable::sync makes a file and its directory durable, and fails for a missing file" {
    _need_php
    local dir="$BATS_TEST_TMPDIR/data/admin/files"
    mkdir -p "$dir"
    echo content > "$dir/upload.bin"
    run "$PHP_BIN" -n -r 'require $argv[1]; var_dump(\OCA\KeelDurable\Durable::sync($argv[2]));' \
        "$APP/lib/Durable.php" "$dir/upload.bin"
    [ "$status" -eq 0 ]
    [ "$output" = "bool(true)" ]
    run "$PHP_BIN" -n -r 'require $argv[1]; var_dump(\OCA\KeelDurable\Durable::sync($argv[2]));' \
        "$APP/lib/Durable.php" "$dir/none.bin"
    [ "$status" -eq 0 ]
    [ "$output" = "bool(false)" ]
}

@test "conf.d/main puts the app into the apps of the code tree" {
    grep -q 'mv /usr/share/keel-nextcloud/apps/keel_durable "$NCROOT/apps/keel_durable"' "$REPO/conf.d/main"
}
