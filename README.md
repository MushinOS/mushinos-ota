# MushinOS OTA

Public over-the-air update feed for **MushinOS** on the R36S (RK3326).

The built-in updater (**Settings → System & diagnostics → OTA update**)
reads the GitHub Releases of this repository, downloads a signed update
package, verifies it on the device and installs it to the inactive A/B slot
(or to the single rootfs on dedicated eMMC images). **No GitHub token is
required to use this feed.**

- Releases API feed: `https://api.github.com/repos/MushinOS/mushinos-ota/releases`
- Signing key: [`upos.pub`](upos.pub) (Ed25519)
- Packages: `*.upos` (SD card, A/B slots) and `*.upos-emmc` (eMMC single-slot builds)

## How the device updates

1. **Check** — the menu requests up to 30 releases from the feed, ignores
   drafts, filters by the selected update channel and picks the highest
   version that has an asset for the running image.
2. **Download** — the asset is saved to `~/.local/share/mushinos/ota` on
   `/persist` (with free-space check, progress and cancel). The byte count
   must match the asset size and the SHA-256 must match the release asset
   digest (`sha256:...`) reported by GitHub.
3. **Verify** — the package manifest is checked against the Ed25519 key
   installed at `/etc/mushinos/upos.pub`; the manifest `release` and
   `channel` must match the selected release and channel. Dedicated eMMC
   images (`/boot/dedicated-emmc.txt`) pick `*.upos-emmc`; all others pick
   `*.upos`.
4. **Install** — the update overlay asks for the inactive slot and hands the
   package to the privileged `mushinos-upos` (A/B) or `mushinos-upos-emmc`
   helper, which re-verifies the signature and every SHA-256 before writing.
5. **Reboot** — the new slot starts as a trial. If it does not reach the
   menu, U-Boot falls back to the previous slot and the initramfs discards
   the trial. `/persist` (settings, saves, downloads) is never written.

The installed version comes from `/boot/mushinos-slot-<slot>.meta` (written
by the installer) with `/etc/mushinos-release` as fallback.

## Update channels

Channels are chosen in **OTA update → Update channel**. A release's channel
is derived from its tag and prerelease flag:

| Channel | How a release is classified | Accepted by the device |
|---|---|---|
| `stable` | tag has no `nightly`/`beta`/`rc`/`alpha`/`dev` marker and is **not** marked prerelease | `stable` |
| `beta` | marked **prerelease** *or* tag contains `-beta`, `-rc`, `-alpha`, `-dev` | `stable`, `beta` |
| `nightly` | tag contains `nightly` | `stable`, `beta`, `nightly` |

Recommended tag conventions:

| Channel | Tag | GitHub prerelease flag |
|---|---|---|
| Stable | `v0.9.12` | off |
| Beta | `v0.9.13-beta.1` | on |
| Nightly | `v0.9.13-nightly.20261230` | on |

The tag (without the leading `v`) **must equal** the `release=` value inside
the package manifest; the updater rejects a package whose manifest release
does not match the release.

Versions are compared by dotted numeric components first (`0.9.10` is newer
than `0.9.9`), then by the part after `-`. A version without a suffix sorts
**before** the same base with a suffix, so bump the base version for the next
release instead of reusing a prerelease base (after `v0.9.13-beta.1`,
publish `v0.9.14` rather than `v0.9.13`).

## Release assets

Every release should contain one or both signed packages:

| Asset | Image | Installer |
|---|---|---|
| `mushinos-<version>-r36s.upos` | SD card image (A/B slots) | `mushinos-upos` |
| `mushinos-<version>-r36s.upos-emmc` | Dedicated eMMC image (single rootfs) | `mushinos-upos-emmc` |
| `SHA256SUMS` | optional checksum list | manual use only |

Asset names must be plain file names ending in `.upos` or `.upos-emmc`.
Release drafts are ignored; assets larger than 2 GiB are ignored by the
client.

## Package signing

Packages are uncompressed tar archives whose first members are `manifest`
and `manifest.sig` (raw Ed25519 signature over the exact manifest bytes),
followed by the compressed rootfs and the boot payload. Both the menu and the
privileged installer verify the signature and hashes; unsigned or modified
packages are rejected.

Public verification key ([`upos.pub`](upos.pub), installed at
`/etc/mushinos/upos.pub`):

```
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAtaHpHtxKAT5dzSMFfGIZ+080i384886X9O9oCvVtqYI=
-----END PUBLIC KEY-----
```

- Key type: Ed25519 (SubjectPublicKeyInfo PEM)
- SHA-256 fingerprint of the DER public key:
  `7e42f252f7891911e2507eaa71478c2db44e9138d7a5a5d891c62976ecc0ea06`

The private key is kept offline by the maintainers and is never stored in
this repository or in any image.

### Verify a package by hand

```sh
scripts/verify-upos.sh mushinos-0.9.12-r36s.upos 0.9.12 stable
```

The script checks the Ed25519 signature against `upos.pub` and prints the
manifest `name`, `release`, `channel`, `format` and the package SHA-256.

## Publishing a release

Requirements: signed packages built from the MushinOS tree (`make-upos.sh` /
`make-upos-emmc.sh` with `MUSHINOS_UPOS_KEY` and `MUSHINOS_UPOS_CHANNEL` set to
the intended channel), the `gh` CLI authenticated with write access to this
repository, `tar`, `sha256sum` and OpenSSL.

```sh
scripts/publish-release.sh 0.9.12 stable \
  out/r36s/images/mushinos-0.9.12-r36s.upos \
  out/r36s/images/mushinos-0.9.12-r36s.upos-emmc \
  --notes notes-0.9.12.md
```

The script:

- validates version, channel and tag rules (tag is always `v<version>`);
- verifies every package with `verify-upos.sh` (signature, manifest release
  and channel, package suffix);
- writes a `SHA256SUMS` file for the uploaded assets;
- creates the release (`gh release create`) or uploads/replaces assets if the
  release already exists (`gh release upload --clobber`).

A release is flagged **prerelease** for `beta` and `nightly`; nightly tags must
contain `nightly`.

Environment options: `REPO` (default `MushinOS/mushinos-ota`), `TITLE`
(default `MushinOS <version>`), `DRY_RUN=1` (validate and print actions
without publishing).

Equivalent manual command, for reference:

```sh
gh release create "v0.9.12" \
  --repo MushinOS/mushinos-ota \
  --title "MushinOS 0.9.12" \
  --notes-file notes-0.9.12.md \
  mushinos-0.9.12-r36s.upos \
  mushinos-0.9.12-r36s.upos-emmc \
  SHA256SUMS
```

## Device requirements and troubleshooting

| Symptom | Cause / fix |
|---|---|
| TLS errors, `certificate is not yet valid` | System clock is wrong. Enable automatic NTP or set **Settings → Date & time → Manual**, then retry. |
| `lookup ... [::1]:53` / DNS errors | No IPv4 nameserver in `/etc/resolv.conf`; wait for DHCP/Wi-Fi to finish (the DHCP hook rewrites it) or check the connection. |
| GitHub HTTP 403 / rate limit | 60 unauthenticated API requests per hour per IP. Wait, or set an optional GitHub token in **OTA update → GitHub token**. |
| `No compatible release` | The selected channel has no release with a matching `.upos` (or `.upos-emmc`) asset. Check the channel and asset suffix. |
| `OTA feed not found` | No internet/DNS, or a custom private `feed` is configured in `~/.config/r36s-menu/ota.json` without a valid token. |
| Download incomplete / hash mismatch | Network drop or truncated file; retry. Partial `.part` files are deleted automatically. |
| Insufficient space on `/persist` | Free space must cover the asset size plus 64 MB. |

The token field is optional for this public feed; when set it is stored with
mode `0600` in `~/.config/r36s-menu/ota.json` and is never logged or shown on
screen.

## Repository layout

| Path | Purpose |
|---|---|
| `upos.pub` | Ed25519 public key used to verify update packages |
| `scripts/verify-upos.sh` | Verify a `.upos`/`.upos-emmc` signature and manifest |
| `scripts/publish-release.sh` | Validate packages and publish a release to this repository |
| `README.md` | This document |

## Related

Source code, build system and release notes are maintained in the other
`MushinOS` organization repositories. This repository only hosts the OTA feed.
