# Validation record — Laravel Production Stack

## v1.2.7 Node.js runtime dependency fix (2026-12-15)

- Operator's v1.2.6 AlmaLinux 10.3 log confirmed successful MySQL 8.4.13.1/PHP/Nginx RPM transactions, all embedded PHP checks and official Node archive checksum, followed by loader failure for `libatomic.so.1`. AlmaLinux 10.3 BaseOS `libatomic` provides that shared library: https://rpmfind.net/linux/RPM/almalinux/10.3/baseos/x86_64/libatomic-14.4.1-5.el10_3.alma.3.x86_64.html .
- 75 local Python tests passed: 67 inherited and eight new Node runtime checks (successful execution with intended PATH, missing library, linkage inspection failure, execution failure, Node/npm version mismatch, npm execution failure, and provisioning order/shared-library preservation). The new tests use isolated executable and ldd fixtures; no RPMs are installed or removed by them. Bash syntax/help/version, embedded helper equality and six Bash/eight Python/three PHP embedded checks passed.
- No actual Node 26 binary execution, libatomic RPM transaction, partial clean reset on EL10, live installation, npm frontend build, hosted CI or Gitleaks run in this environment. The operator must verify on the disposable staging host. No new upstream package selections were made.

## v1.2.6 Node.js 26 runtime (2026-12-15)

- Official Node.js 26.15.0 LTS release announcement (2026-12-09) supplies the pinned SHA-256 digests for Linux x64 and arm64 archives. Bundled npm 11.21.3 is checked at installation. Source: https://nodejs.org/en/blog/release/v26.15.0/ and https://nodejs.org/en/download/archive/v26.15.0.
- 67 local Python tests passed (64 inherited plus three managed-Node uninstallation regressions). The new fixture checks clean reset of the dedicated runtime and exact links, refusal of a nested mount, and preservation in standard uninstall. Bash syntax/help/version checks, embedded script equality and six Bash/eight Python/three PHP static checks passed.
- The actual Node archive download, SELinux operation, native npm/Vite build on EL10, RPM transaction and complete installation were not performed here. PHP 8.5, MySQL 8.4 LTS and EPEL packages remain on their supported distribution tracks; upstream PHP 8.6, Restic 0.20.0 and Certbot 5.11.0 are not substituted automatically. Live staging verification and manual upstream archive security updates are required.

## v1.2.5 clean-reset regression record (2026-12-15)

- The operator's v1.2.4 full purge and separate backup cleanup reported zero preflight blockers; this is real operator evidence for the previous manual workflow, not a live test of v1.2.5.
- All 64 local Python tests passed (48 inherited tests and 16 new clean-reset tests). The new tests execute the uninstaller in a redirected temporary fixture with mocked systemd, DNF, RPM, Certbot, SELinux, mount and account commands. They cover dry-run and confirmation safety, correct cleanup without new archive, preservation of unrelated files, disk UUID mismatch/missing mount, partial state and explicit UUID, nested mount/symlink rejection, refusal of untrusted state and orphan certificates, exact certificate deletion, running database refusal, DNF failure, the original data-preserving archive path, and post-reset preflight failure reporting. No real host services or packages were removed.
- Bash syntax/help/version checks passed, six Bash/eight Python/three PHP embedded checks and exact helper equality passed; workflow YAML and release checksums verified. No live EL10 clean reset, fresh installation, hosted CI/Gitleaks or ShellCheck was run. Verify on a disposable staging host before deployment.

## v1.2.4 local regression record (2026-12-15)

- Verified Bash syntax and help/version commands, exact embedded backup/restore helper equality and all six Bash, eight top-level Python and three PHP heredoc checks. Local PHP 8.4.24 is not target PHP 8.5.
- 48 local Python tests passed, including both Nginx checkpoint signatures and configuration layouts, refusal of changed log state, foreground unit contract, offline `systemd-analyze verify` with a synthetic vendor unit, and a real isolated Nginx 1.26.3 foreground process returning HTTP 503 on a loopback high port. The latter confirms its PID is the foreground process PID, not real systemd supervision.
- Existing MySQL/Valkey/PHP permission and recovery tests retained; the new readiness probe and service checks still require a booted target VM. The integration runner now exercises Nginx restart/reload on a disposable AlmaLinux VM.
- No booted AlmaLinux 10.3 VM, real systemd Nginx startup under enforcing SELinux, certificate issuance, backup/restore drill, optional module test, remote CI, ShellCheck or Gitleaks execution in this environment. The exact reported startup cause is unconfirmed and older Gitleaks finding unresolved. Do not describe this release as fully production-validated.

## v1.1.0 (2026-12-14)

The following historical checks were recorded in the source V4 bundle on 2026-12-14. They are inherited evidence, not fresh end-to-end testing of this release.

## Passed locally

- Bash syntax checks and `--help` for all four scripts.
- Installer rejects invalid domain and missing TLS email before OS changes.
- Twenty embedded Bash/Python/PHP blocks linted or compiled (local PHP 8.4.24, not target PHP 8.5).
- Exact byte match between bundled backup/restore helper scripts and installer heredocs.
- Hardware sizing arithmetic: 16,107,940 KiB RAM, eight vCPUs, optional modules disabled -> 4096 MiB InnoDB, 1024 MiB each Valkey, 20 PHP-FPM workers; two queues, 2048 MiB redo and 100 connections.
- Representative generated Nginx app, log-buffering, static-media, rate/connection-limit configuration passed `nginx -t` on local Nginx 1.26.3. This was not a live v1.30.9 TLS/Cloudflare origin test.
- Systemd calendar syntax for daily and weekly backups and optional security advisory updates.
- Isolated backup/recovery **mock** tests: missing mount rejection, SQL dump failure, incomplete Restic snapshot not promoted, successful snapshot promotion, weekly retention/prune invocation, completed-only selection, staging and SHA-256 verification, tampered RDB rejected. The test used temporary fixtures and simulated MySQL, Valkey, Restic, mount and systemd commands; no real database or filesystem backup was run.
- Archive extraction, file integrity checksums, and Bash syntax of extracted scripts.

## Not verified

No end-to-end AlmaLinux 10.3 installation or uninstallation, actual Restic encryption/repository operation, live MySQL or Valkey backup/restore, production load test, TLS certificate issuance/renewal, live SELinux and firewall enforcement, service restart/reboot, or optional monitoring installation was performed. The installer retains code and pinned upstream checksum selections from the source bundle; these are not a new comprehensive security audit. Actual hardware, repositories, dependencies and patch availability must be validated on your staging VPS. No website code other than Laravel scaffolding is supplied. Cloudflare, SSH lockdown, off-site repository, actual application route protection, load testing and recovery drills require operator configuration. See README.md for full caveats.

## Upstream references checked

- Nginx stable releases: https://nginx.org/en/download.html
- Valkey releases: https://github.com/valkey-io/valkey/releases
- PHP releases: https://www.php.net/releases/
- MySQL InnoDB options: https://dev.mysql.com/doc/refman/8.4/en/innodb-parameters.html
- MySQL logical dump options: https://dev.mysql.com/doc/refman/8.4/en/mysqldump.html
- Valkey CLI RDB backup: https://valkey.io/topics/cli/
- Restic EPEL package: https://packages.fedoraproject.org/pkgs/restic/restic/
- Restic backup: https://restic.readthedocs.io/en/stable/040_backup.html
- Restic retention: https://restic.readthedocs.io/en/stable/060_forget.html

## v1.0.0 rebranding checks (2026-12-14)

- Original V4 source checksums verified before changes.
- All four renamed Bash scripts passed syntax validation and `--help` / `--version` execution. `--version` returns `Laravel Production Stack v1.0.0` without installation.
- Embedded code checks passed: six Bash, ten Python and three PHP blocks (some nested blocks are also covered by their parent scripts).
- Bundled backup and restore helpers exactly match the installer heredocs, including the new namespace and version.
- Installer version marker, backup/uninstaller marker checks, backup snapshot tags, Cloudflare IPv4/IPv6 URL selection, TLS protocol versions and third-party API paths checked for consistency.
- Invalid domain and missing TLS email rejected before OS changes.
- The previous private-bundle path names remain only in a deliberate legacy installation guard; they are not used for new installations.

No live AlmaLinux deployment, real database/Restic recovery, upstream release refresh or performance retest was performed for v1.0.0. Inherited local and mock checks above were not rerun in full. Existing deployments are not automatically migrated. At v1.0.0, no project license was assigned. v1.1.0 adds MIT; verify copyright ownership before publishing.

## v1.1.0 local checks

- Verified original v1.0.0 checksums and carried forward the later README update.
- All shipped Bash files passed syntax checks; four main scripts passed safe help/version checks.
- Exact embedded backup and restore helper equality passed. Embedded syntax validation passed for six Bash heredocs, eight top-level Python heredocs (plus independently checked nested Python blocks), and three PHP heredocs.
- Seven offline mocked update-checker tests passed: numeric ordering including four-component versions, stable branch filtering, missing tags, pin extraction, network failure, missing project release and successful project release.
- New workflows/dependency configuration parsed as YAML; manifest verified after generation; final archives extracted and compared.

Not executed: hosted GitHub Actions, ShellCheck binary, Gitleaks binary, actual AlmaLinux container smoke, full disposable-VM installation, actual upstream API checks (network unavailable in build environment), live backup/restore or performance benchmarks. CI is configured, not certified passing. No screenshot of a real installation was generated. Current remote branch contents were not accessible; reconcile the package against your repository before merging. The installer still uses the original upstream pins and safety limits.

## v1.1.0 CI diagnostic patch

- Updated only the Gitleaks diagnostic workflow, changelog, validation record and checksum manifest. All shipped executable installer, uninstaller, backup, restore and update-checker files are unchanged.
- Validated workflow YAML and shell syntax; exercised the scan-control logic using mocked scan exit codes (both pass, history fails, checkout fails, both fail). Both scans run and the workflow fails if either scan fails.
- No actual Gitleaks scan, GitHub Actions run or remote repository modification was performed for this patch. The finding remains unclassified. Review only redacted metadata; never publish a detected credential. If a real credential is exposed, revoke or rotate it and clean the affected history before rerunning CI. A verified false positive may be addressed with an exact fingerprint exception after review.

## v1.2.0 local preflight and automatic-preparation checks

- All shipped Bash scripts passed syntax checks; safe help/version commands passed, including `preflight.sh`.
- The strict local embedded validator passed six Bash, eight top-level Python and three PHP blocks and exact backup/restore helper equality. Local PHP is not necessarily the target PHP 8.5. A missing-PHP test also verified that only PHP checks are explicitly deferred before provisioning.
- 18 unit tests passed, including the existing update-checker tests, the SELinux transition table (including the prepared state), root-state parsing, explicit reboot authorization, preparation-specific resume instructions, mocked firewall handling and the new preflight interface dispatch tests. Read-only and invalid-argument invocations did not call the mock installer.
- The tests did not execute package installation, real firewall/SELinux configuration, a real reboot, backup mounting, real Gitleaks/ShellCheck, actual AlmaLinux integration, or HTTP-01 certificate issuance. The prior Gitleaks finding is still not classified by this package. Validate the exact revision on a disposable VM and confirm remote CI before production.

## v1.2.1 MySQL package-family regression patch (2026-12-15)

The operator's real AlmaLinux 10.3 v1.2.0 run completed host preparation but stopped at the application DNF transaction test: AppStream native MySQL 8.4 RPMs and official MySQL Community RPMs owned the same files. The corrected transaction explicitly excludes `mysql8.4*`, persists a targeted AppStream exclusion for future DNF transactions, and retains the official MySQL Community repository, `mysql-selinux`, and RPM verification. No real operator log or credentials are included.

Local validation: all shipped Bash scripts and safe help/version invocations passed; embedded Bash/Python/PHP syntax and exact backup/restore equality passed (local PHP 8.4.24); 25 Python tests passed, including seven new package-policy and recovery regressions. Recovery tests use temporary filesystem fixtures and mocked host inspection: read-only mode leaves state intact, archive mode preserves state and log, and later-stage state, application RPMs, a database path, and unrelated logs are rejected. Workflow YAML, manifest and archives were verified.

The actual DNF dependency solver, RPM transaction, persistent repo policy on a real EL10 system, live recovery invocation, and installation completion have **not** been executed for this patch. Verify on a disposable VM and check GitHub CI before deployment. Prior Gitleaks finding remains unclassified. The recovery helper is intentionally narrow and cannot resume later provisioning failures. No remote repository changes or release publication performed.

## v1.2.2 generated security-file permission correction (2026-12-15)

The operator's real v1.2.1 installation reached Laravel scaffold creation after the MySQL RPM fix, Valkey compilation/service startup and MySQL initialization. The first generated configuration file failed PHP CLI lint as the application user. Source review found that newly generated root-owned security files inherited root group and mode 0640. The patch keeps owner root, grants group `laravel` and mode 0640, and checks readability using the application identity before linting. No public read/write permission is added.

Local validation: previous 25 tests and eight new checkpoint/permission tests passed (33 total), including an isolated real Linux permission test: an unprivileged `daemon` process could not lint a root:root file at mode 0640, then successfully linted all four root:daemon files after the shared permission helper ran. The four security file templates exactly match v1.2.1. Checkpoint tests reject modified or world-writable files, nonempty application key, wrong domain and duplicate patch markers; static checks verify the continuation enters the shared lint path without running earlier provisioning. No production data or real credentials are present in these fixtures.

The new recovery entry point is deliberately limited to the reported v1.2.1 direct-HTTPS/default profile failure before migrations. Its runtime service, database, mount, firewall and state checks and its later provisioning steps have not been exercised end-to-end on AlmaLinux 10.3. Take a provider snapshot and run check mode first. If rejected or stopped later, inspect the log; do not force a retry. This is not a general in-place upgrade/recovery tool. PHP CLI here is 8.4.24; no live PHP 8.5 runtime, GitHub CI/Gitleaks scan, certificate issuance, real backup or actual application load test was run. The old Gitleaks finding remains unclassified. No remote repository changes were made.


## v1.2.3 Nginx ordering and service configuration correction (2026-12-15)

The operator confirmed MySQL started with the tuning file unreadable (root:root 0640); after changing its group to mysql, validating and restarting, only 127.0.0.1:3306 remained. The v1.2.2 security-file recovery subsequently completed migrations, the Vite build, database/cache tests and PHP-FPM startup, but Nginx rejected its first default vhost because it referenced a log format defined in a later include. The v1.2.3 correction moves that default vhost to `10-laravel-default.conf`, fixes MySQL config permissions/validation and checks actual runtime settings and private listeners, and makes the nonsecret PHP tuning ini readable by CLI workers.

Local checks: 42 tests passed (33 prior and nine new), including real Nginx 1.26.3 syntax tests using isolated temporary copies of the actual generated HTTP bootstrap configurations: old ordering fails with the reported error and corrected ordering passes. New tests check the exact Nginx templates, reject altered config, extra server, missing key, wrong domain or changed main config, and test loopback listener checking and skip boundaries. Bash and embedded script lint and matching backup/restore helpers passed. The recovery is restricted to the reported default direct-HTTPS checkpoint and is not a general resume engine. Live Nginx 1.30.9 on AlmaLinux 10.3, actual MySQL startup/tuning checks, PHP 8.5, full HTTPS certificate issuance, reports, backup and recovery remain unverified for this release. No GitHub push, hosted CI or Gitleaks scan was performed. The prior Gitleaks finding remains unclassified.
