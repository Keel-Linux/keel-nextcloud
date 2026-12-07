#!/bin/bash
# nc_check.sh: Nextcloud checks through nginx on the loopback, run inside the
# node: the login page, a Coraza probe, and as the administrator (the app
# secret, read from /etc/keel/secrets/app_password into a netrc file of
# mode 0600 that is removed at the end; never printed): WebDAV PROPFIND,
# an upload (PUT, 5 MiB), the read back (GET, same sha256), a folder
# (MKCOL), and the delete. Each line: pass|fail, check, detail.
u=https://127.0.0.1; n=/root/ut/nc.netrc; f=/root/ut/nc-up.bin; g=/root/ut/nc-down.bin
umask 077; printf 'machine 127.0.0.1 login admin password %s\n' "$(cat /etc/keel/secrets/app_password)" > $n
r() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
want() { [ "$2" = "$3" ] && r pass "$1" "$2" || r fail "$1" "answers $2, wants $3"; }
c() { curl -sk --netrc-file $n -o /dev/null -w '%{http_code}' -m 120 "$@"; }
want login-page "$(curl -sk -o /dev/null -w '%{http_code}' $u/login)" 200
want coraza-probe "$(curl -sk -o /dev/null -w '%{http_code}' "$u/login?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E")" 403
want dav-propfind "$(c -X PROPFIND -H 'Depth: 0' $u/remote.php/dav/files/admin/)" 207
name="ut-$(date +%s).bin"; head -c 5242880 /dev/urandom > $f
want dav-put-5MiB "$(c -T $f $u/remote.php/dav/files/admin/$name)" 201
code=$(curl -sk --netrc-file $n -o $g -w '%{http_code}' -m 120 $u/remote.php/dav/files/admin/$name)
[ "$code" = 200 ] && [ "$(sha256sum < $f)" = "$(sha256sum < $g)" ] && r pass dav-get-same-sha256 "$code $(stat -c %s $g) bytes" || r fail dav-get-same-sha256 "$code"
want dav-mkcol "$(c -X MKCOL $u/remote.php/dav/files/admin/ut-dir-$name)" 201
want dav-delete-file "$(c -X DELETE $u/remote.php/dav/files/admin/$name)" 204
want dav-delete-dir "$(c -X DELETE $u/remote.php/dav/files/admin/ut-dir-$name)" 204
want dav-wrong-password "$(curl -sk -u admin:wrong-password-x -o /dev/null -w '%{http_code}' -X PROPFIND -H 'Depth: 0' $u/remote.php/dav/files/admin/)" 401
rm -f $n $f $g
