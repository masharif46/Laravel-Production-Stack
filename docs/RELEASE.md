# Release and repository setup

This bundle prepares v1.2.4. It does not create tags, publish releases, modify GitHub settings or push commits on your behalf.

## Before merging

1. Check that you own or have permission to license all project files. The MIT license uses `masharif46` as the copyright-holder identifier; replace it with your preferred legal/project name if appropriate. Third-party components retain their own licenses.
2. Clone or update your existing repository. Review the exact diff against the current `main` and keep any changes you made independently. Copy the files from this bundle (including hidden `.github` and `.gitignore`) into the checkout, **without replacing `.git`**. Do not add server credentials, backups or release archives to the source tree.
3. Run `bash tests/smoke.sh`, `python3 -B -m unittest discover -s tests -p 'test_*.py' -v`, `python3 -B tests/validate_embedded.py` (requires PHP CLI), and `python3 -B tools/checksums.py --check`. If you deliberately edit any shipped files, regenerate the manifest with `python3 tools/checksums.py`.
4. Review and commit to a branch, then open a pull request. Wait for CI and secret scan to succeed; inspect advisory ShellCheck warnings. Run the separate full VM integration test before declaring production readiness. Never run it on a production host.

Example, from the existing checkout after copying and reviewing the files:

```bash
git switch -c release/v1.2.4
git status --short
git add .github tools tests docs LICENSE VERSION preflight.sh install.sh uninstall.sh backup.sh restore.sh check-updates.sh README.md SECURITY.md CONTRIBUTING.md CHANGELOG.md TESTING.md SHA256SUMS .gitignore
git diff --cached --stat
# Review the staged diff and scan it for secrets before committing.
git diff --cached
git commit -m "Release v1.2.4: foreground Nginx supervision and guarded recovery"
git push -u origin release/v1.2.4
```

Open a pull request into `main`. After review and successful tests, merge. To publish the tag from the reviewed merged commit:

```bash
git switch main
git pull --ff-only origin main
git tag -a v1.2.4 -m "Laravel Production Stack v1.2.4"
git push origin v1.2.4
```

Then open [Releases / New release](https://github.com/masharif46/Laravel-Production-Stack/releases/new), select `v1.2.4`, use the release title `Laravel Production Stack v1.2.4`, and copy the v1.2.4 entry from CHANGELOG.md. Attach the ZIP or TAR.GZ if desired. Only mark the release production-validated after actual staging tests. Do not reuse a tag if it already exists or move a published tag.

If you still want a historical `v1.0.0` release, first identify the exact original v1.0.0 commit and verify its files and checksums. Tag that historical commit, not the v1.2.4 changes. Do not guess the commit SHA or tag a moving branch without review.

## GitHub settings (manual administrator actions)

- Enable Actions in repository settings and review the CI workflow. Use GitHub-hosted runners and read-only workflow permissions. Never register a production server as a runner for pull-request code.
- Under repository Settings > Advanced Security (or the current Security and analysis settings), review Secret Protection, secret-scanning alerts and push protection. Public repositories have free secret scanning, but settings and capabilities depend on the repository/account. Enable dependency graph and Dependabot alerts/security updates where available. GitHub's own secret scanning complements, rather than replaces, Gitleaks.
- Enable private vulnerability reporting if available; provide a secure contact method in SECURITY.md.
- Protect `main` with a ruleset requiring pull requests and successful `CI` status checks once they have run. Require review for changes to scripts and workflows. Keep administrative emergency access separately.
- Dependabot proposes GitHub Actions version updates weekly. It does **not** automatically maintain shell-script RPMs, source archives, container-image tags, Composer installs or system dependencies. Review upstream advisories and the report-only update checker separately.
- A Dependabot workflow update changes a checksummed file, so regenerate `SHA256SUMS` on the dependency branch after reviewing its diff. Never auto-merge simply because a new version exists.

Official documentation: https://docs.github.com/en/code-security/how-tos/secure-your-secrets/detect-secret-leaks/enable-secret-scanning and https://docs.github.com/en/code-security/reference/supply-chain-security/supported-ecosystems-and-repositories .

## Local update report

```bash
bash check-updates.sh
bash check-updates.sh --json
bash install.sh --check-updates
```

The checker needs Python 3 and outbound HTTPS to `api.github.com`. It reads the installer pins and VERSION without sourcing or executing the installer. It queries the latest published project release plus stable numeric tags in the selected Nginx, Valkey, PHP, MySQL, Laravel, Composer and optional Prometheus branches. A branch-candidate is not proof that the package exists in the AlmaLinux vendor repository or is installed locally. No major/branch upgrade is proposed automatically; monitor branch end-of-life separately. The checker exits 2 when an upstream query is unavailable, including an unpublished/inaccessible project release. Exit 0 means queries completed, not that there are no updates. There is no automatic installation, restart, repository update or issue creation. The scheduled workflow runs on Mondays (03:17 UTC, subject to GitHub scheduling) on the repository default branch; manual runs are available under Actions.

Review any candidates against official vendor release notes, signatures and available RPMs. Update version pins, source checksums and tests together. A newer Valkey source version requires a newly verified checksum; never remove checksum validation. Patch installed servers using an independently reviewed maintenance plan, backup and staging test. Do not rerun the fresh-host installer to update a live server.
