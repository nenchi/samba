#!/bin/bash
# Release gate: runs the image like the NAS (Gitea smbuser/samba compose.yml + the NAS smb.conf): own smb.conf +
# users.conf mounted, SMB3 only, shares with "force user = smbuser" + "force group = data|root" on host folders.
# Checks
#   1. smbd starts with the mounted config, the image healthcheck command passes
#   2. the users.conf user logs in over SMB3, writes and reads back a file byte for byte
#   3. on the host the file belongs to smbuser:data (force user/group), on the "opt" share to smbuser:root
#   4. wrong password, anonymous and an SMB2 client are refused
set -u
IMG=$1
T=$(mktemp -d); C=samba-smoke; PW='Sm0ke-pw!'
fail() { echo "FAIL: $*"; docker logs "$C" 2>&1 | tail -30; cleanup; exit 1; }
as_root() { docker run --rm -v "$T:/t" alpine:3.25 "$@"; }   # share files belong to other UIDs than the runner
cleanup() { docker rm -f "$C" >/dev/null 2>&1; as_root rm -rf /t/disk1 /t/opt /t/home >/dev/null 2>&1; rm -rf "$T"; }
# client in its own container: upstream removes the default smb.conf, so give it an empty one
smb() { docker run --rm --network "container:$C" --entrypoint smbclient -v "$T:/t" "$IMG" -s /t/client.conf "$@"; }

mkdir -p "$T/disk1" "$T/opt" "$T/home"; : > "$T/client.conf"
as_root sh -c 'chown 2001:2002 /t/disk1 && chmod 775 /t/disk1 && chown 2001:0 /t/opt && chown 2001:2002 /t/home'   # like the NAS disks
cat > "$T/users.conf" <<U
#username:UID:groupname:GID:password:homedir
smbuser:2001:data:2002:$PW:/home
U
cat > "$T/smb.conf" <<'S'
[global]
        netbios name = smoketest
        workgroup = WORKGROUP
        server string = samba
        idmap config * : range = 3000-7999
        security = user
        server min protocol = SMB3
        server max protocol = SMB3
        host msdfs = no
        load printers = no
        printing = bsd
        printcap name = /dev/null
        disable spoolss = yes
        name resolve order = bcast host lmhosts wins
        wins support = yes
        local master = yes
        preferred master = yes
        os level = 65
[home]
        path = /home
        valid users = smbuser
        browseable = yes
        writable = yes
        read only = no
        force user = smbuser
[opt]
        path = /opt
        valid users = smbuser
        browseable = yes
        writable = yes
        read only = no
        force user = smbuser
        force group = root
[disk1]
        path = /mnt/disk1
        valid users = smbuser
        browseable = yes
        writable = yes
        read only = no
        force user = smbuser
        force group = data
S

docker run -d --name "$C" -e PUID=2001 -e PGID=2002 \
  -v "$T/smb.conf:/etc/samba/smb.conf" -v "$T/users.conf:/etc/samba/users.conf" \
  -v "$T/disk1:/mnt/disk1" -v "$T/opt:/opt" -v "$T/home:/home" "$IMG" >/dev/null || fail "container did not start"
for _ in $(seq 1 30); do docker exec "$C" smbclient --configfile=/etc/samba.conf -L '\\localhost' -U % -m SMB3 >/dev/null 2>&1 && break; sleep 1; done
docker exec "$C" smbclient --configfile=/etc/samba.conf -L '\\localhost' -U % -m SMB3 >/dev/null 2>&1 \
  || fail "healthcheck command (smbclient -L) fails"
docker logs "$C" 2>&1 | grep -q "Using provided configuration file" || fail "mounted smb.conf not used"
echo "OK: smbd $(docker exec "$C" smbd --version | cut -d' ' -f2) runs with the mounted smb.conf, healthcheck command passes"

head -c 300000 /dev/urandom > "$T/in.bin"; chmod 644 "$T/in.bin"
for share in disk1 opt home; do
  smb "//127.0.0.1/$share" -U "smbuser%$PW" -m SMB3 -c "put /t/in.bin t.bin; get t.bin /t/out-$share.bin" >"$T/err" 2>&1 \
    || { cat "$T/err"; fail "[$share]: SMB3 login / put / get"; }
  as_root cmp -s /t/in.bin "/t/out-$share.bin" || fail "[$share]: file read back differs"
done
echo "OK: smbuser logs in over SMB3, writes + reads back byte for byte on [disk1], [opt] and [home]"

[ "$(as_root stat -c %u:%g /t/disk1/t.bin)" = 2001:2002 ] || fail "[disk1] file not smbuser:data (2001:2002): $(as_root stat -c %u:%g /t/disk1/t.bin)"
[ "$(as_root stat -c %u:%g /t/opt/t.bin)" = 2001:0 ] || fail "[opt] file not smbuser:root (2001:0): $(as_root stat -c %u:%g /t/opt/t.bin)"
[ "$(as_root stat -c %u:%g /t/home/t.bin)" = 2001:2002 ] || fail "[home] file not smbuser + its primary group (2001:2002): $(as_root stat -c %u:%g /t/home/t.bin)"
echo "OK: force user/group: [disk1] files smbuser:data, [opt] files smbuser:root, [home] (force user only) smbuser + primary group"

smb //127.0.0.1/disk1 -U "smbuser%wrong" -m SMB3 -c ls >/dev/null 2>&1 && fail "wrong password accepted"
smb //127.0.0.1/disk1 -U % -N -m SMB3 -c ls >/dev/null 2>&1 && fail "anonymous login accepted"
smb //127.0.0.1/disk1 -U "smbuser%$PW" -m SMB2 -c ls >/dev/null 2>&1 && fail "SMB2 client accepted (config says SMB3 only)"
echo "OK: wrong password, anonymous and SMB2 refused"

cleanup
echo "All smoke tests passed"
