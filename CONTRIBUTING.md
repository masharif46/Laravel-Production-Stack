# Contributing

Changes to this root-level provisioning toolkit should be reviewed carefully. Open a discussion or issue for non-sensitive bugs and proposed changes; report vulnerabilities privately as described in SECURITY.md.

1. Work on a branch and keep commits focused. Use a disposable staging host, not a production machine.
2. Preserve secure defaults, data protection, fresh-host guards and least-privilege principles. Changes to paths, service names, version markers, or backup tags must be consistent across all scripts and documentation.
3. If modifying `backup.sh` or `restore.sh`, also update the matching embedded helper in `install.sh`. These must remain byte-identical.
4. Run local non-destructive checks:

   ```bash
   for script in install.sh uninstall.sh backup.sh restore.sh; do
       bash -n "$script" || exit 1
       bash "$script" --help >/dev/null || exit 1
       bash "$script" --version || exit 1
   done
   ```

5. Test relevant generated configuration and failure paths. For functional changes, run an actual isolated installation, backup, restore and uninstall as appropriate. Clearly distinguish real integration tests from mocks and static checks in TESTING.md.
6. Update README.md, CHANGELOG.md and TESTING.md to match behavior. Regenerate the checksum manifest after editing release files:

   ```bash
   python3 tools/checksums.py
   sha256sum -c SHA256SUMS
   ```

Never add production credentials, backups, logs, private user data or private test fixtures to the repository. Contribute only code and documentation you have the right to license under the project's MIT license. Run `bash tests/smoke.sh`, the Python unit tests and embedded lint checks before submission. See docs/INTEGRATION.md for disposable VM tests and docs/RELEASE.md for GitHub workflows and release instructions.
