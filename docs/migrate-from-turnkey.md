# Move a TurnKey Nextcloud to Keel Nextcloud

This guide moves one TurnKey Linux Nextcloud server to one Keel Nextcloud
node in the simple mode. It moves the database, the data directory, the
apps from the app store and the values of `config.php` that must not
change. The users keep their passwords, their files, their shares, their
calendars and contacts, and their app passwords.

The guide is tested: TurnKey Nextcloud 18.1 (Nextcloud 29.0.4) to Keel
Nextcloud 19.0-6 (Nextcloud 35.0.2), on 2026-12-06. The evidence is
`evidence/2026-12-06-nextcloud-turnkey-to-keel-migration.md` of the
handbook.

## What is different on Keel

| Item | TurnKey Nextcloud 18.x | Keel Nextcloud |
| --- | --- | --- |
| Debian, PHP | 12, PHP 8.2 | 13, PHP 8.4 |
| Web server | Apache | nginx and PHP-FPM |
| Database | MariaDB 10.11, account `nextcloud` with a password | MariaDB 11.8, account `www-data` on the socket, no password |
| Code | `/var/www/nextcloud`, owned by `www-data` | `/var/www/nextcloud`, owned by root |
| Apps of the app store | `apps/` | `custom_apps/` (the one writable apps path) |
| Data directory | `/var/www/nextcloud-data` | `/var/lib/nextcloud/data` |
| Log | in the data directory | `/var/log/nextcloud/nextcloud.log` |
| Cache and locks | Redis for the local cache and the locks | APCu (local), Redis (distributed cache, locks, PHP sessions) |
| Background jobs | AJAX, or the cron file `/etc/cron.d/nextcloud` | cron, by `keel-nextcloud-cron.timer` |
| `secret`, `passwordsalt`, `instanceid` | in `config.php` | in `config/keel-pair.config.php`, which wins over `config.php` |

The last line is the important one. The first boot and the gate of Keel
write `keel-pair.config.php` from the rows `nextcloud_secret`,
`nextcloud_passwordsalt` and `nextcloud_instanceid` of the table
`keel_settings` in the Nextcloud database. The row `nextcloud_instanceid`
is optional. With the row, the site keeps the `instanceid` of the source:
the directory `appdata_<instanceid>` keeps its name, and the session
cookies of the source stay valid (part 4, step 5). With no row, Keel makes
the `instanceid` from the secret: `oc` and the first 10 hexadecimal
characters of the SHA-256 of the secret. That is what a new Keel site
does. The row needs keel-nextcloud image revision 7 or later
(keel-nextcloud issue 12). On an older image, give the directory
`appdata_<instanceid>` the name of the Keel `instanceid` instead (see
"Images before revision 7").

## Versions: one major at a time

Nextcloud upgrades only one major version at a time. Keel Nextcloud 19.0-6
has Nextcloud 35.0.2. Nextcloud 35 needs PHP 8.3 or later, and TurnKey 18
has PHP 8.2. Nextcloud 30 refuses PHP 8.4, so the old majors cannot run on
Keel. Thus:

- Upgrade the source, on its own PHP, to the newest release of Nextcloud
  34 (34.0.6 in the test).
- Move it to Keel at 34. The code of the Keel image upgrades the database
  from 34 to 35.

| From | Steps on the source | Step on Keel |
| --- | --- | --- |
| 29.0.x (TurnKey 18.1) | newest 29.0, 30.0, 31.0, 32.0, 33.0, 34.0 | 34 to 35 |
| 30.0.x to 33.0.x | the next majors up to 34.0 | 34 to 35 |
| 34.0.x | newest 34.0 | 34 to 35 |
| 35.0.x | none | none, if the source is not newer than the image |

TurnKey Nextcloud 19.1.1 (Debian 13) has Nextcloud 34.0.5 and PHP 8.4.
From it, go to the newest 34.0 and do parts 2 to 5. The test did not
include this source.

CAUTION: Do not upgrade the source to a release newer than the code of
the Keel image. Nextcloud cannot go back to an older code. Read the
version of the image with `keel-occ status` on the new node.

CAUTION: Do not use the web updater of Nextcloud for the last step. It
can go to a release newer than the image (for example 35.0.3).

On 2026-12-06 the newest release of each major was: 29.0.16, 30.0.17,
31.0.14, 32.0.15, 33.0.11, 34.0.6. Use the newest release of the
major on <https://download.nextcloud.com/server/releases/> on the day of
the move.

## Before you start

1. Make a full copy of the source and do the work on the copy first. On
   Proxmox, use `vzdump` of the container or a clone.
2. Find the size of the data directory and of the database. The Keel node
   needs at least two times this space for the move.
3. Make a list of the enabled apps: `occ app:list --shipped=false`. An app
   that has no release for Nextcloud 35 stays disabled after the move.
4. Find out if server-side encryption is on: `occ encryption:status`. See
   "Server-side encryption" below.
5. Write down the values in `config.php` that you set yourself, for example
   `mail_*`, `default_phone_region`, `default_language`,
   `trusted_proxies`. You set these again on Keel (see "What does not move").

On TurnKey there is no `sudo`. Run `occ` as the web user:

```sh
runuser -u www-data -- php /var/www/nextcloud/occ status
```

## Part 1: upgrade the source to Nextcloud 34

Do these steps for each major, one major at a time. Get the release
tarball and its signature from download.nextcloud.com. Check the signature
with the key of Nextcloud Security,
`28806A878AE423A28372792ED75899B9A724937A`.

1. Set the maintenance mode:
   `occ maintenance:mode --on`.
2. Stop Apache: `systemctl stop apache2`.
3. Move the old code tree to the side:
   `mv /var/www/nextcloud /var/www/nextcloud-old`.
4. Unpack the new tarball to `/var/www/nextcloud`.
5. Copy the configuration:
   `cp -a /var/www/nextcloud-old/config/*.php /var/www/nextcloud/config/`.
6. Copy each app of the app store: each directory in
   `/var/www/nextcloud-old/apps/` that is not in the new `apps/`.
7. Give the tree to the web user:
   `chown -R www-data:www-data /var/www/nextcloud`.
8. Run the upgrade: `occ upgrade`.
9. Remove the maintenance mode: `occ maintenance:mode --off`.
10. Update the apps of the app store: `occ app:update --all`.
11. Enable again each app of the list that the upgrade disabled:
    `occ app:enable NAME`.
12. Run the repairs: `occ db:add-missing-indices`,
    `occ db:add-missing-columns`, `occ db:add-missing-primary-keys`,
    `occ maintenance:repair --include-expensive`.
13. Start Apache: `systemctl start apache2`.
14. Make sure that the users can log in and see their files. Then remove
    `/var/www/nextcloud-old`.

## Part 2: export the source

1. Set the maintenance mode: `occ maintenance:mode --on`.
2. Stop Apache: `systemctl stop apache2`.
3. Stop the cron of Nextcloud:
   `mv /etc/cron.d/nextcloud /root/cron.d-nextcloud.off`.
4. Write down these values of `config.php`: `instanceid`, `secret`,
   `passwordsalt`, `version`, `datadirectory`. The secret and the salt are
   secrets: keep them in a file of mode 0600.
5. Dump the database:
   `mysqldump --single-transaction --default-character-set=utf8mb4 nextcloud > nextcloud.sql`.
6. Make an archive of the data directory, without the log:
   `tar -C /var/www/nextcloud-data --exclude=./nextcloud.log -cf data.tar .`
7. Make an archive of the apps of the app store: the directories of
   `apps/` that are not in the tarball of the source version. With the
   tarball of the source version in `nextcloud-VERSION.tar.bz2`:

   ```sh
   tar -tjf nextcloud-VERSION.tar.bz2 | awk -F/ '$2=="apps" && $3!="" {print $3}' | sort -u > shipped-apps.txt
   ls /var/www/nextcloud/apps | sort | comm -23 - shipped-apps.txt > store-apps.txt
   tar -C /var/www/nextcloud/apps -cf store-apps.tar $(cat store-apps.txt)
   ```
8. Make the SHA-256 of the 3 files, and copy them to the Keel node.

The source stays in maintenance mode. If the move fails, remove the
maintenance mode, put back the cron file and start Apache.

## Part 3: make the Keel node

1. Make the node from the Keel Nextcloud template or ISO, with an instance
   description in the simple mode (`keel/instance.example.yaml`). Set
   `app.domain` to the name of the source.
   On Proxmox with keel 0.23.127 or older, give the container a DNS
   domain (`pct set ID --searchdomain example.org`) when the description
   declares `instance.fqdn`. Proxmox writes its block of `/etc/hosts` at
   each start of the container, and these versions of keel write the
   name into that block. With no DNS domain, the name has no domain after
   a reboot, and `keel diff` says `instance.fqdn: unknown` (exit 13).
   keel 0.23.128 writes the name before the block (keel issue 362).
2. Let the first boot finish. The administrator of the new site is
   temporary: the database of the source replaces it.
3. Run `keel spec apply --system` 2 times. The second run must say
   `0 change(s)`. Run `keel diff`: the exit code must be 0.
4. Make sure that the version of the code (`keel-occ status`) is the major
   after the source, or the same release.

Write a certificate configuration only after the move. Keep
`tls.acme.enabled: false` until the name of the site points to the node.
Then set `tls.acme.enabled: true`, `tls.acme.domains` and
`tls.acme.agree_tos`, and run `keel spec apply --system` (keel
`docs/spec.md`, section tls).

## Part 4: import on the Keel node

`keel-occ` is `occ` as the web user. The database name is
`app.options.db_name` (default `nextcloud`).

1. Stop the gate and the cron, and close the site:

   ```sh
   systemctl stop keel-nextcloud-gate.timer keel-nextcloud-gate-watch.service keel-nextcloud-cron.timer
   rm -f /run/keel-nextcloud/open
   keel-occ maintenance:mode --on
   ```

2. Check the SHA-256 of the 3 files.
3. Check that the secret and the salt of the source have only the
   characters `A-Z a-z 0-9 . _ ~ + / = -`. The values that Nextcloud makes
   have only these characters. The gate refuses other characters.
4. Replace the database:

   ```sh
   mysql -e 'DROP DATABASE nextcloud; CREATE DATABASE nextcloud CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci'
   mysql --default-character-set=utf8mb4 nextcloud < nextcloud.sql
   mysql -e 'GRANT ALL PRIVILEGES ON nextcloud.* TO `www-data`@localhost'
   ```

5. Put the secret, the salt and the `instanceid` of the source into
   `keel_settings`. The `DROP DATABASE` removed the table of the first
   boot. The `instanceid` must have only the characters `A-Z a-z 0-9`, at
   most 32. The values that Nextcloud makes have only these characters.
   Give the statements to `mysql` on its standard input, not as an
   argument:

   ```sql
   CREATE TABLE IF NOT EXISTS keel_settings (name VARCHAR(64) NOT NULL PRIMARY KEY, value TEXT NOT NULL) CHARACTER SET ascii;
   INSERT INTO keel_settings (name, value) VALUES ('nextcloud_secret', 'SECRET'), ('nextcloud_passwordsalt', 'SALT'),
     ('nextcloud_instanceid', 'INSTANCEID') ON DUPLICATE KEY UPDATE value = VALUES(value);
   ```

6. Give the root storage the new path of the data directory:

   ```sql
   UPDATE oc_storages SET id = 'local::/var/lib/nextcloud/data/' WHERE id = 'local::/var/www/nextcloud-data/';
   ```

7. Replace the data directory with the archive of the source:

   ```sh
   find /var/lib/nextcloud/data -mindepth 1 -maxdepth 1 -exec rm -rf {} +
   tar -C /var/lib/nextcloud/data -xf data.tar
   ```

8. Give the data directory to the web user:
   `chown -R www-data:www-data /var/lib/nextcloud/data`.
9. Unpack the apps of the app store into `/var/www/nextcloud/custom_apps`
    and give them to `www-data`. Do not put them into `apps/`.
10. Set the version of the source in `config.php`, so that Nextcloud sees
    that the database needs the upgrade:
    `keel-occ config:system:set version --value=SOURCE_VERSION`.
11. Write `keel-pair.config.php` with the secret, the salt and the
    `instanceid` of the source, before the upgrade. Keep the Redis password
    that is in the file. With the variables `SECRET`, `SALT` and `OLD_ID`
    (the `instanceid` of the source):

    ```sh
    . /usr/lib/inithooks/lib/nextcloud.sh
    REDIS_PASS=$(php -r '$CONFIG=[]; include $argv[1]; echo $CONFIG["redis"]["password"];' /var/www/nextcloud/config/keel-pair.config.php)
    nextcloud_pair_config_php "$SECRET" "$SALT" "$REDIS_PASS" "$OLD_ID" \
        | nextcloud_write_file /var/www/nextcloud/config/keel-pair.config.php root:www-data 0640
    unset REDIS_PASS
    systemctl reload php8.4-fpm
    ```
12. Run the upgrade and the repairs:

    ```sh
    keel-occ upgrade
    keel-occ maintenance:mode --off
    keel-occ app:update --all
    keel-occ app:enable NAME        # each app of the list
    keel-occ app:enable keel_durable  # the app of the layer (keel-nextcloud#17)
    keel-occ db:add-missing-indices
    keel-occ db:add-missing-columns
    keel-occ db:add-missing-primary-keys
    keel-occ maintenance:repair --include-expensive
    keel-occ files:scan-app-data
    keel-occ background:cron
    keel-occ maintenance:data-fingerprint
    ```

13. Start the gate and the cron again:

    ```sh
    systemctl start keel-nextcloud-gate.timer keel-nextcloud-gate-watch.service keel-nextcloud-cron.timer
    ```

    The gate empties Redis and opens the site
    (`/run/keel-nextcloud/open`). Before it opens, it compares
    `keel-pair.config.php` with the rows of `keel_settings`. After steps 5
    and 11 they are the same, so the gate changes nothing. If they are not
    the same, the gate writes the rows into the file and logs
    `keel-pair.config.php now holds the secret, the salt and the instanceid of the database`.

## Part 5: checks

1. `keel-occ status`: the version of the image, `maintenance: false`,
   `needsDbUpgrade: false`.
2. `keel-occ integrity:check-core`: no error.
   `keel-occ db:schema:check` can show tables or columns that old apps left
   (in the test: the `oc_ex_*` tables of an old AppAPI). They do no harm.
3. A user logs in with the password of the source.
4. An app password of the source works over WebDAV. This shows that the
   secret moved: Nextcloud stores the hash of an app password with the
   secret.
5. The files have the same SHA-256 as on the source. The shares, the
   public links, the calendars and the contacts are there.
6. After 5 minutes, `keel-occ config:app:get core lastcron` shows a
   new time, and `systemctl is-failed keel-nextcloud-cron.service`
   says `inactive`.
7. `keel spec apply --system` says `0 change(s)` and `keel diff` exits 0.
8. `keel-occ app:list` shows `keel_durable` under `Enabled`. The dump of
   the source does not enable it, so step 12 does. With no `keel_durable`
   an upload that the site acknowledged can be empty after a power loss.

The administrator password of the site is now the one of the source. The
file of `secrets.app_password` is not used again after the first boot.
Change that file to the new password, or remove the reference, so that the
description says the truth.

## What does not move

- `config.php` of the source. Keel keeps its own file. Do not copy the
  keys `dbtype`, `dbhost`, `dbname`, `dbuser`, `dbpassword`, `redis`,
  `memcache.*`, `apps_paths`, `datadirectory`, `logfile`, `log_type`,
  `version` or `instanceid` (the `instanceid` moves through
  `keel_settings`, part 4, step 5). Set the other keys that you wrote down with
  `keel-occ config:system:set`.
- The Apache configuration. The nginx route of Keel serves Nextcloud.
- The cron file of TurnKey. `keel-nextcloud-cron.timer` runs `cron.php`.
- The log of Nextcloud. Keel writes a new one in `/var/log/nextcloud`.

## Images before revision 7

The first boot and the gate of an image before keel-nextcloud revision 7
do not read the row `nextcloud_instanceid`. They write the `instanceid`
that they make from the secret. On such an image, do part 4 with these
changes, as in the test of 2026-12-06:

- Step 5: do not insert the row `nextcloud_instanceid`.
- After step 7: give the directory `appdata_<instanceid of the source>`
  the name of the Keel `instanceid`. With the secret in the variable
  `SECRET` and the source `instanceid` in `OLD_ID`:

  ```sh
  NEW_ID=oc$(printf '%s' "$SECRET" | sha256sum | cut -c1-10)
  mv "/var/lib/nextcloud/data/appdata_$OLD_ID" "/var/lib/nextcloud/data/appdata_$NEW_ID"
  ```

- Step 11: call `nextcloud_pair_config_php` with no fourth argument.

The session cookies of the source are not valid after the move: each user
logs in again.

## Server-side encryption

The move was not tested with server-side encryption. If encryption is on,
the keys move with the data directory: the master key or the public and
private keys are in `files_encryption/` of the data directory and of each
user. Nextcloud uses the `secret` for the keys, so the secret of the source must
move (step 5 of part 4). Test the move on a copy first, and read a file of
each user before you remove the source.
