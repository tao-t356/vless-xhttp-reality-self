# vless-xhttp-reality-self

This is the recovered source maintenance branch. `main` remains the original
public, assets-only history; see `git show main:README.md` for that checkout's
installation instructions.

- [`scripts/install.sh`](scripts/install.sh): Bash application and service installer.
- [`scripts/vpngate_top20.py`](scripts/vpngate_top20.py): Python egress pool helper.
- [`install.sh`](install.sh): unchanged public bootstrap and update logic.
- [Recovery and maintenance notes](docs/RECOVERY.md): source provenance, known gaps, and release steps.

## Local checks and package

With Python 3.12 and Bash (Git Bash on Windows):

```bash
python3 -m unittest discover -s tests -v
python3 tools/package_release.py
bash tests/bootstrap_smoke.sh
```

On Windows use `python` if `python3` is unavailable, and set `BASH_UNDER_TEST`
to the full path to Git Bash to include the Bash entrypoint in the Python suite.
The smoke test works in a temporary directory, substitutes local download
fixtures, and does not start services. `dist/` is ignored build output.

The `0.23.36-recovery.1` package retains the Linux amd64 archive layout and SHA-256
sidecars, but uses executable scripts rather than the original ELF wrappers.
It needs Bash and Python 3 on the target. No release or source has been pushed.
