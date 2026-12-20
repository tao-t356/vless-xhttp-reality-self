# Source recovery and maintenance

## Provenance

| Evidence | What it restored |
| --- | --- |
| Original source commit `5a6cbacecc1cadf2a795ad98096286440728a7ef` (2026-06-20), retained by public forks | 105 commits of earlier source history, plus the original changelog, roadmap, Xray example, and historical workflow. The fork's subsequent changes are not on the `maintenance` branch. |
| Public assets-only tip `18a516dd3ec0469513174e677401b3f4fdd56c02` (2026-10-15) | The original bootstrap, 73 public commits, and the `0.23.36` archive. The source snapshot at `bc00b88` contains the byte-exact Bash and Python payloads and the original `VERSION` and `LICENSE`. |
| `tools/recover_history.py` and the public `main` ref | 69 verified archive snapshots across 64 version identifiers (`0.19.24` to `0.23.36`). Rebuilt or rolled-back versions are separate snapshots; the ZIP manifest records the archive Git blob, commit, and SHA-256 for each script. |

The snapshot ZIP contains 69 Bash application entries, 69 Python egress-pool
entries, and 11 older no-domain `install-ip.sh` entries. By content these are
68, 10, and 5 unique scripts, respectively. The removed `bin/facker668` appears
in some original archives; it remains available there as an opaque executable.
No source for that legacy binary was recovered. Old snapshots are for comparison,
not substitutes for the current app or its current upstream no-domain installer.

The old `docs/CHANGELOG.md`, `docs/ROADMAP.md`, and `examples/client-xray.json`
are historical source files, not authoritative docs for the current features.
The public archive does not establish which original private build files, CI
definitions, tests, or uncommitted edits may have existed.

## Build and test

1. Work on `maintenance`; preserve `main` as a reference for the public assets.
2. Update `VERSION` and `APP_VERSION` in `scripts/install.sh` together when
   changing release bytes. A different archive must never reuse an installed
   version's ID, especially the original `0.23.36`.
3. Run `python3 -m unittest discover -s tests -v`, `python3 tools/package_release.py`,
   then `bash tests/bootstrap_smoke.sh`. `dist/` contains the installer archive,
   standalone egress helper, and their two SHA-256 sidecars.
4. Before publishing, test installation, upgrade, service health, and rollback
   on a disposable Debian/Ubuntu VM. The offline smoke test covers archive
   acceptance, entrypoint switch, same-version reinstall, file repair, and invalid
   checksum/layout rejection; it does not start real services or validate live traffic.

The replacement builder uses an explicit source allowlist and normalizes the
tar/gzip metadata. The same source under the same Python/zlib toolchain yields
the same bytes. The package does not rebuild the original ELF wrappers; the
bootstrap consumes the same archive member paths and executable permissions.
The main entrypoint still sets the maintenance path for its legacy self-install
wrapper. Public publication remains a separate step. The new script assets are
readable as text; keep a source backup separate from any public distribution.
Never put service state, credentials, generated configs, or subscriptions in Git.

To regenerate the historical source archive from the local Git object store:

```bash
python3 tools/recover_history.py /path/to/new-history.zip --ref main
```

## Release workflow (`v0.24.0+`)

Starting with `v0.24.0`, full source lives on `main` and release artifacts (`amd64`, `arm64`, `armv7` archives, standalone egress pool scripts, `.sha256` sidecars, and `SHA256SUMS`) are published automatically to GitHub Releases via `.github/workflows/release.yml` when pushing a `vX.Y.Z` tag. Legacy PPTP and Alpine NAT (`tools/alpine_nat_config.py`) have been removed.
