#!/usr/bin/env bats
# Unit tests of overlay/usr/lib/keel-nextcloud/keel-nextcloud-backup
# (keel-nextcloud#18), run for real against a scratch data directory and a
# scratch backup directory, with mariadb-dump, zstd, rsync, df, php,
# runuser and logger as stubs first in PATH.

bats_require_minimum_version 1.5.0

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    BACKUP="$REPO/overlay/usr/lib/keel-nextcloud/keel-nextcloud-backup"
    SCRATCH="$BATS_TEST_TMPDIR"
    CALLS="$SCRATCH/calls"
    : > "$CALLS"
    NC="$SCRATCH/nextcloud"
    mkdir -p "$NC/config" "$NC/custom_apps/news" "$SCRATCH/data/admin/files" "$SCRATCH/run"
    echo '<?php $CONFIG = [];' > "$NC/config/config.php"
    echo '<?php $CONFIG = [];' > "$NC/config/keel-pair.config.php"
    echo hello > "$SCRATCH/data/admin/files/a.txt"
    echo app > "$NC/custom_apps/news/info.xml"
    : > "$SCRATCH/run/open"
    STUBS="$SCRATCH/bin"
    mkdir -p "$STUBS"
    cat > "$STUBS/mariadb-dump" <<STUB
#!/bin/bash
echo "mariadb-dump \$*" >> "$CALLS"
[ -n "\${NC_TEST_DUMP_FAILS:-}" ] && exit 2
echo "-- dump of \${@: -1}"
STUB
    cat > "$STUBS/zstd" <<STUB
#!/bin/bash
echo "zstd \$*" >> "$CALLS"
while [ "\$1" != -o ]; do shift; done
cat > "\$2"
STUB
    # rsync -a --delete [--link-dest=DIR] SOURCE/ TARGET/: a copy with cp;
    # NC_TEST_RSYNC is the exit code
    cat > "$STUBS/rsync" <<STUB
#!/bin/bash
echo "rsync \$*" >> "$CALLS"
source=\${@: -2:1}; target=\${@: -1}
mkdir -p "\$target" && cp -a "\$source." "\$target"
exit "\${NC_TEST_RSYNC:-0}"
STUB
    # df -P DIR: a file system of 1000 blocks with NC_TEST_FREE free
    cat > "$STUBS/df" <<STUB
#!/bin/bash
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/root 1000 \$((1000 - \${NC_TEST_FREE:-500})) \${NC_TEST_FREE:-500} 50% /"
STUB
    cat > "$STUBS/php" <<STUB
#!/bin/bash
case "\$*" in
    *dbname*) echo "\${NC_TEST_DB_NAME:-nextcloud}" ;;
    *version*) echo 35.0.2.2 ;;
esac
STUB
    cat > "$STUBS/runuser" <<STUB
#!/bin/bash
while [ "\$1" != -- ]; do shift; done
shift
exec "\$@"
STUB
    cat > "$STUBS/logger" <<STUB
#!/bin/bash
echo "logger \$*" >> "$CALLS"
STUB
    chmod +x "$STUBS/mariadb-dump" "$STUBS/zstd" "$STUBS/rsync" "$STUBS/df" \
        "$STUBS/php" "$STUBS/runuser" "$STUBS/logger"
    export PATH="$STUBS:$PATH"
    export NEXTCLOUD_LIB="$REPO/overlay/usr/lib/inithooks/lib/nextcloud.sh"
    export NEXTCLOUD_ROOT="$NC" NEXTCLOUD_CONFIG="$NC/config/config.php"
    export NEXTCLOUD_PAIR_CONFIG="$NC/config/keel-pair.config.php"
    export NEXTCLOUD_DATA="$SCRATCH/data" NEXTCLOUD_OPEN="$SCRATCH/run/open"
    export NEXTCLOUD_BACKUP_DIR="$SCRATCH/backups"
    export NEXTCLOUD_BACKUP_STAMP=20261207T030000Z
}

@test "a closed site makes no backup" {
    rm "$NEXTCLOUD_OPEN"
    run "$BACKUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"the site is closed on this node"* ]]
    [ ! -e "$NEXTCLOUD_BACKUP_DIR/20261207T030000Z" ]
}

@test "a backup holds the dump, the data, the apps and the config, root's only" {
    run "$BACKUP"
    [ "$status" -eq 0 ]
    local set="$NEXTCLOUD_BACKUP_DIR/20261207T030000Z"
    [ "$(stat -c %a "$NEXTCLOUD_BACKUP_DIR")" = 700 ]
    [ "$(cat "$set/database.sql.zst")" = "-- dump of nextcloud" ]
    [ "$(cat "$set/data/admin/files/a.txt")" = hello ]
    [ -f "$set/custom_apps/news/info.xml" ]
    [ "$(stat -c %a "$set/config/config.php")" = 600 ]
    [ "$(stat -c %a "$set/config/keel-pair.config.php")" = 600 ]
    grep -qx "version=35.0.2.2" "$set/backup.info"
    grep -qx "database=nextcloud" "$set/backup.info"
    grep -q "keel-nextcloud backup: $set" "$CALLS"
    [ -z "$(ls -A "$NEXTCLOUD_BACKUP_DIR" | grep partial)" ]
}

@test "the dump is taken first, in one transaction, then the files" {
    run "$BACKUP"
    [ "$status" -eq 0 ]
    grep -q "mariadb-dump --single-transaction --routines --events --triggers --add-drop-database --databases nextcloud" "$CALLS"
    [ "$(grep -n -m1 mariadb-dump "$CALLS" | cut -d: -f1)" -lt "$(grep -n -m1 rsync "$CALLS" | cut -d: -f1)" ]
}

@test "the next backup links the unchanged files to the last one" {
    run "$BACKUP"
    NEXTCLOUD_BACKUP_STAMP=20261208T030000Z run "$BACKUP"
    [ "$status" -eq 0 ]
    grep -q "rsync -a --delete --link-dest=$NEXTCLOUD_BACKUP_DIR/20261207T030000Z/data $NEXTCLOUD_DATA/ " "$CALLS"
    grep -q "rsync -a --delete --link-dest=$NEXTCLOUD_BACKUP_DIR/20261207T030000Z/custom_apps $NC/custom_apps/ " "$CALLS"
}

@test "only the newest backups stay" {
    local day
    for day in 01 02 03; do
        NEXTCLOUD_BACKUP_KEEP=2 NEXTCLOUD_BACKUP_STAMP=202612${day}T030000Z run "$BACKUP"
        [ "$status" -eq 0 ]
    done
    [ "$(ls "$NEXTCLOUD_BACKUP_DIR" | tr '\n' ' ')" = "20261202T030000Z 20261203T030000Z " ]
}

@test "too little free space makes no backup and fails" {
    NC_TEST_FREE=100 run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"10 percent free"* ]]
    [ ! -e "$NEXTCLOUD_BACKUP_DIR/20261207T030000Z" ]
    grep -q "logger -p user.err -t keel-nextcloud backup: " "$CALLS"
}

@test "a failed dump leaves no backup and no partial one" {
    NC_TEST_DUMP_FAILS=1 run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the dump of nextcloud failed"* ]]
    [ -z "$(ls "$NEXTCLOUD_BACKUP_DIR")" ]
    [ -z "$(ls -A "$NEXTCLOUD_BACKUP_DIR" | grep partial)" ]
}

@test "files that vanish during the copy do not fail the backup, other rsync errors do" {
    NC_TEST_RSYNC=24 run "$BACKUP"
    [ "$status" -eq 0 ]
    [ -d "$NEXTCLOUD_BACKUP_DIR/20261207T030000Z" ]
    NC_TEST_RSYNC=23 NEXTCLOUD_BACKUP_STAMP=20261208T030000Z run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the copy of"*"failed (rsync 23)"* ]]
    [ ! -e "$NEXTCLOUD_BACKUP_DIR/20261208T030000Z" ]
    [ -z "$(ls -A "$NEXTCLOUD_BACKUP_DIR" | grep partial)" ]
}

@test "a partial backup of an earlier run is removed" {
    mkdir -p "$NEXTCLOUD_BACKUP_DIR/.partial-20261206T030000Z/data"
    run "$BACKUP"
    [ "$status" -eq 0 ]
    [ ! -e "$NEXTCLOUD_BACKUP_DIR/.partial-20261206T030000Z" ]
}

@test "a backup of the same name is not replaced" {
    run "$BACKUP"
    run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"already there"* ]]
}

@test "bad settings and a bad database name are fatal" {
    NEXTCLOUD_BACKUP_KEEP=0 run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"NEXTCLOUD_BACKUP_KEEP"* ]]
    NEXTCLOUD_BACKUP_MIN_FREE_PERCENT=abc run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"NEXTCLOUD_BACKUP_MIN_FREE_PERCENT"* ]]
    NC_TEST_DB_NAME='bad name' run "$BACKUP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"no usable dbname"* ]]
}

@test "a second run while one runs does nothing" {
    mkdir -p "$NEXTCLOUD_BACKUP_DIR"
    exec 8> "$NEXTCLOUD_BACKUP_DIR/.lock"
    flock 8
    run "$BACKUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"another backup runs"* ]]
    run ! grep -q mariadb-dump "$CALLS"
}

@test "the units: daily, only on the open node, at low priority" {
    local unit="$REPO/overlay/etc/systemd/system/keel-nextcloud-backup.service"
    local timer="$REPO/overlay/etc/systemd/system/keel-nextcloud-backup.timer"
    grep -qx "ConditionPathExists=/run/keel-nextcloud/open" "$unit"
    grep -qx "ExecStart=/usr/lib/keel-nextcloud/keel-nextcloud-backup" "$unit"
    grep -qx "Type=oneshot" "$unit"
    grep -qx "IOSchedulingClass=idle" "$unit"
    grep -qx "EnvironmentFile=-/etc/default/keel-nextcloud-backup" "$unit"
    grep -qx "OnCalendar=daily" "$timer"
    grep -qx "Persistent=true" "$timer"
    grep -q "systemctl enable keel-nextcloud-cron.timer keel-nextcloud-backup.timer" "$REPO/conf.d/main"
}
