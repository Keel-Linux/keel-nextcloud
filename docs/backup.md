# Back up and restore Keel Nextcloud

This page is for the local data directory (`/var/lib/nextcloud/data`):
standalone, and the cloud modes as they are now. The cloud modes will move
the files to an object store (handbook decision 0103). The last part says
what changes then.

Keel Backup (handbook decision 0037) is not built. `keel database dump`
runs only on the replica of a pair, and dumps the databases only. So the
layer has a backup of its own: `keel-nextcloud-backup`.

## The backup set

`keel-nextcloud-backup.timer` starts `keel-nextcloud-backup.service` each
day (a random delay of up to 1 hour; a missed day runs at the next boot).
The service runs only on the node that serves: the open mark of the gate
(`/run/keel-nextcloud/open`) is its condition. On a pair that is the
primary. The files of the replica can lag its database (keel#383), so the
replica makes no set.

Each set is a directory `/var/backups/keel-nextcloud/<time>` (UTC, for
example `20261207T031512Z`):

| Path | What |
| --- | --- |
| `database.sql.zst` | `mariadb-dump --single-transaction --add-drop-database --databases nextcloud`, packed with zstd. It holds `keel_settings`, so the secret, the salt and the instanceid of the site. |
| `data/` | the data directory |
| `custom_apps/` | the apps from the app store |
| `config/config.php`, `config/keel-pair.config.php` | the config of the node, mode 0600 |
| `backup.info` | the time, the Nextcloud version, the database name |

Only root can read a set: `/var/backups/keel-nextcloud` has mode 0700.
The config files hold the secret of the site and the Redis password.

### The order

1. The dump, in one transaction. This is the point of the set.
2. The data directory and `custom_apps`, with `rsync`, after the dump.

Each row of the dump then has its file, because the files were copied
after the point of the dump. A file that a user added or removed during
the copy can be in the set with no row, or can be gone with its row
still there. `occ files:scan --all` at the restore fixes both. The site
stays open during the backup: there is no maintenance mode.

### Space

`rsync --link-dest` makes an unchanged file a hard link to the same file
of the last set. A set costs only the files that changed since the last
set, and the dump.

Before each set the program checks the free space of the file system of
the backups. Below 20 percent free it makes no set, logs an error and
the unit fails. The 7 newest complete sets stay. A set has its name only
when it is complete: a partial set (`.partial-<time>`) is removed at the
next run.

### Settings

Put the values in `/etc/default/keel-nextcloud-backup`:

```sh
NEXTCLOUD_BACKUP_DIR=/var/backups/keel-nextcloud
NEXTCLOUD_BACKUP_KEEP=7
NEXTCLOUD_BACKUP_MIN_FREE_PERCENT=20
```

A set on another disk is better: mount the disk at
`/var/backups/keel-nextcloud`, or set `NEXTCLOUD_BACKUP_DIR`. Do not put
the sets in the data directory or in `custom_apps`: Syncthing replicates
both on a pair.

### Copy the sets off the node

A set on the disk of the node does not survive the loss of that disk (case
C7 of the failure campaign of 2026-12-07). Copy the sets to another
machine, for example each day after the backup:

```sh
rsync -aH --delete /var/backups/keel-nextcloud/ backup-host:/srv/keel-nextcloud/NODE/
```

`-H` keeps the hard links, so the copy is as small as the sets.

### Make a set now

```sh
systemctl start keel-nextcloud-backup.service
journalctl -u keel-nextcloud-backup.service -n 5
```

## Restore

You restore a set onto a Keel Nextcloud node of the same image or of a
newer one, standalone, after its first boot. The database name of the
node must be the one in `backup.info` (`app.options.db_name`).

1. Copy the set to the node, for example to `/root/restore/SET`.
2. Stop the gate, the cron and the backup, and close the site:

   ```sh
   systemctl stop keel-nextcloud-gate.timer keel-nextcloud-gate-watch.service \
       keel-nextcloud-cron.timer keel-nextcloud-backup.timer
   rm -f /run/keel-nextcloud/open
   keel-occ maintenance:mode --on
   ```

3. Load the dump. It drops the database and makes it again. The grant of
   `www-data` stays, because it is not in the dump:

   ```sh
   zstd -dc /root/restore/SET/database.sql.zst | mysql --default-character-set=utf8mb4
   ```

4. Put back the data directory and the apps:

   ```sh
   rsync -a --delete /root/restore/SET/data/ /var/lib/nextcloud/data/
   rsync -a --delete /root/restore/SET/custom_apps/ /var/www/nextcloud/custom_apps/
   chown -R www-data:www-data /var/lib/nextcloud/data /var/www/nextcloud/custom_apps
   ```

5. Keep the `config.php` of the node. Compare it with
   `SET/config/config.php` and set by hand the values that the site had
   and the node does not (for example `trusted_domains`,
   `overwrite.cli.url`, the mail settings), with
   `keel-occ config:system:set`. The gate writes `keel-pair.config.php`
   from the rows of `keel_settings` that came with the dump, so the
   secret, the salt and the instanceid of the site come back.
6. If the image is newer than the version in `backup.info`, set that
   version first, so that Nextcloud sees that the database needs the
   upgrade: `keel-occ config:system:set version --value=VERSION`, then
   `keel-occ upgrade`.
7. Open the site, find the files and start the units again:

   ```sh
   keel-occ maintenance:mode --off
   keel-occ files:scan --all
   keel-occ files:scan-app-data
   keel-occ maintenance:data-fingerprint
   systemctl start keel-nextcloud-gate.timer keel-nextcloud-gate-watch.service \
       keel-nextcloud-cron.timer keel-nextcloud-backup.timer
   ```

   The gate writes the pair file, reloads PHP-FPM, empties Redis and
   opens the site. `maintenance:data-fingerprint` tells the sync clients
   that the server came back from a backup, so they do not delete the
   files that are newer on the clients.

8. Check: `keel-occ status` shows `needsDbUpgrade: false`, a user logs in
   with the password of the site, and an app password works over WebDAV.

On a pair, restore onto one standalone node first, then make the pair
from it.

The restore of a dump and of a copy of the data directory of a replica
was done by hand in case C13 of the failure campaign of 2026-12-07 (part
4 of `docs/migrate-from-turnkey.md`). The program and the steps above did
not run on a real node yet.

## The cloud modes with the object store (decision 0103)

When the files of the cloud modes are in the Garage object store, the
data directory holds no files of the users. The backup set will then be:

1. the dump of the database, first;
2. a copy of the bucket, after the dump, with `rclone sync` (rclone 1.60
   of Debian 13) to a place that is not the object store;
3. `custom_apps` and the config, as now.

The order is the same: the dump first, then the objects. At the restore
`occ files:scan` does not apply to an object store: an object with no row
is not seen, and a row with no object is an error at the next read. That
part is not built: it comes with the pull request of the object store.
