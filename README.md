# samba

[dockurr/samba](https://github.com/dockur/samba) with `apk upgrade`, rebuilt every Sunday. Upstream builds on
`alpine:edge` and publishes rarely, so its image carries months-old openssl / samba / brotli fixes.
Image: `ghcr.io/nenchi/samba:YYYY.M.N` (+ `latest`), e.g. `2026.12.0`. Usage, env and config files: as upstream.

Because the base is `alpine:edge`, `apk upgrade` also brings new samba versions as soon as edge has them;
the release notes list every package version change.

## Tests (`tests/smoke.sh`, a failure blocks the release)

Runs the image like the NAS (deploy repo compose + smb.conf): own `smb.conf` + `users.conf` mounted, SMB3 only,
shares with `force user` / `force group` on host folders.

- smbd starts with the mounted config; the image healthcheck command passes
- the `users.conf` user logs in over SMB3, writes and reads back a file byte for byte; on the host it belongs to
  the forced user and group (e.g. `user:data`, `user:root`)
- wrong password, anonymous login and SMB2 clients are refused

## Releases

`.github/workflows/build.yml` builds without cache, runs the tests, then compares `apk info -v` with
`packages.txt` of the last release:

- changed (fixes, or a merged Renovate bump of the base image) → release `YYYY.M.N` (N counts the month's
  releases from 0): commit `VERSION` + `packages.txt`, tag, GitHub Release listing the changes, push the tested image
- first run in a new month → `YYYY.M.0` even without changes: the tag shows the month of the last rebuild
- unchanged, same month → nothing

Pull requests only build and test. Use "Run workflow" or "Re-run": both build the current main.
