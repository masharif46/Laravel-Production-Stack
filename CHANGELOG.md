# Changelog

## [1.2.7] - 2026-12-15

- Fix the observed v1.2.6 Node.js 26 startup failure (`libatomic.so.1` missing) by installing the AlmaLinux runtime RPMs `libatomic`, `libgcc` and `libstdc++` before downloading/extracting Node.
- Check dynamic linkage and distinguish loader/execution failures from actual version mismatches. Validate Node and npm before publishing the managed links.
- Add runtime failure regression tests and target-VM verification. Preserve Node 26.15.0/npm 11.21.3, other package selections and the guarded clean-reset flow for partial installations. Shared OS libraries are retained on removal.
- No automatic resume from the v1.2.6 Node checkpoint: use the existing clean reset on a dedicated disposable host, then install this release. No live EL10 installation or hosted CI verification performed here.

## [1.2.6] - 2026-12-15

- Pin official Node.js 26.15.0 LTS and bundled npm 11.21.3; verify architecture-specific archive hashes and runtime versions. Do not install distro Node/npm alongside it.
- Extend preflight, update reporting and shared-tool removal for the dedicated Node runtime. Preserve v1.2.5 clean reset.
- Archive the verified unused Remi PHP-FPM Nginx upstream during fresh installation.
- Retain stable Nginx 1.30.9, Valkey 9.2.2, PHP 8.5, MySQL 8.4 LTS, Laravel 13 and Composer 2 selections. RPM and Composer branch updates resolve at installation. No live deployment performed for this release.

## [1.2.5] - 2026-12-15

- Added explicit `--clean-reset` uninstallation mode for disposable dedicated hosts: full local purge, shared tool and recorded certificate removal, no new cold archive, exact recognized backup and recovery archive cleanup, Restic package/key/repository removal.
- Default data-preserving uninstall and verified cold-archive behavior remain unchanged. Destructive reset requires a separate typed confirmation, trusted installer state, mounted separate backup disk with matching UUID, safe ownership/path checks, and review of DNF dependencies.
- Added provisioning/maintenance lock coordination, failure phase reporting and automatic post-reset preflight; preflight also checks residual traffic paths and dedicated service accounts.
- Installation behavior and upstream version selections are unchanged from v1.2.4 apart from release identifiers. This is not a pristine OS rollback or a secure erase.

## [1.2.4] - 2026-12-15

- Supervise the actual Nginx foreground master with a systemd `Type=exec` drop-in, avoiding the forking/PID-file readiness handshake. Validate the effective command, restore SELinux labels, verify local HTTP readiness and the direct HTTP-01 webroot before opening ingress.
- Fix the fresh-host traffic-directory guard that blocked valid Nginx recovery. Add a narrow continuation for the reported v1.2.3 line-1246 startup failure, preserving the existing application key, migrations, credentials and traffic logs. Retain the previous v1.2.1/v1.2.2 checkpoint modes.
- Check Valkey configuration/data access, PHP-FPM socket access, and service start results. Record the current major installation phase and provide a read-only `tools/doctor.sh` diagnostic. Do not blindly resume arbitrary failures.
- Uninstaller recognizes the new drop-in; keep cold backup and explicit purge safeguards. Retain preflight, MySQL RPM exclusions/tuning, Laravel file permissions, Nginx log order, backups, analytics and optional integrations. Expand disposable-VM restart/reload checks.
- Local regression and foreground-process tests are not a live AlmaLinux installation. The exact reported Nginx startup cause remains unconfirmed.

## [1.2.3] - 2026-12-15

- Fix Nginx include ordering: define log formats and rate-limit zones before the default HTTP server references them. Recognize both historical and corrected filenames during uninstall.
- Give the MySQL service read access to its generated tuning file, validate as the MySQL account, and assert actual loopback listeners and runtime performance settings before application provisioning.
- Make the nonsecret PHP ini readable by application CLI workers; preserve restricted permissions for application and database secrets.
- Add a guarded recovery mode for the observed v1.2.2 pre-Nginx-start failure after Laravel migrations/build. Preserve state, log, existing key, database and Valkey. Reject changed generated configs and later-stage deployments.
- Add Nginx configuration and checkpoint regressions including a real isolated `nginx -t` reproduction. No live AlmaLinux recovery or production deployment claimed.

## [1.2.2] - 2026-12-15

- Set generated Laravel security PHP and Blade files to root-owned, application-group-readable mode 0640 before lint/autoload. This fixes the v1.2.1 `Could not open input file: config/laravel_security.php` failure.
- Add a guarded, one-time recovery for that specific v1.2.1 checkpoint, before migrations and frontend build. Keep the existing database, credentials, application files and Valkey services. No generic resume for later failures.
- Retain the package-family exclusion, preflight and backup format.

## [1.2.1] - 2026-12-15

- Fix the observed AlmaLinux 10.3 RPM transaction-test conflict between AppStream `mysql8.4*` and official `mysql-community-*` packages. Persist an AppStream-specific exclusion and apply an explicit transaction exclusion; retain MySQL SELinux policy and signature checks. Verify that no native MySQL 8.4 RPMs are installed.
- Detect existing native MySQL RPMs before provisioning. Add a guarded, explicit archival tool for the specific v1.2.0 early transaction-test failure; do not delete data, uninstall packages, or bypass generic partial-install protection.
- Keep the direct-HTTPS default, host preparation, performance, backups and security settings unchanged.

## [1.2.0] - 2026-12-15

- Add `preflight.sh`: read-only `--check`, explicit `--prepare` and `--resume` modes, and saved settings for `install.sh --resume`. The same host preparation backend runs in the one-command installer.
- Direct HTTPS is the documented default; no Cloudflare account or API token is required. Optional DNS-01 and proxy features remain available.
- One-command interactive setup or environment-variable configuration. Prepare the OS, install SELinux/Firewalld/nftables/Chrony tools, disable Cockpit and its firewall service, disable unnecessary selected-zone forwarding, synchronize time and update packages before provisioning.
- Resume preparation after permissive boot and forced SELinux relabel. Reboots require explicit consent; already enforcing hosts skip relabel. Preserve existing active SSH access rules.
- Automatically mount only an existing configured backup filesystem, check manifest and script syntax, and defer PHP lint on fresh hosts until the selected PHP branch is installed.
- Isolated HTTP-only tests do not add web ingress openings. Retain prior resource tuning, encrypted backups, service namespace, backup tags, CI diagnostics and software pins. No live installation or release publication is claimed.

## [1.1.0] - 2026-12-14

### CI diagnostic patch (version unchanged)

- Enable verbose, fully redacted Gitleaks diagnostics for both fetched Git history and the current checkout; attempt both scans and fail CI if either returns a nonzero status. No findings or rules are ignored.
- This patch helps locate the reported finding; it does not establish that the finding is a false positive or remediate any credential.

- Add MIT LICENSE, GitHub Actions CI (Bash syntax, embedded helper checks, Python unit tests, ShellCheck and AlmaLinux CLI smoke), Gitleaks secret scanning and weekly Dependabot GitHub Actions updates.
- Add read-only upstream version checker (`check-updates.sh`, also `install.sh --check-updates`) and weekly scheduled report. No automatic package changes.
- Add an explicit disposable-VM integration runner for fresh install, encrypted backup, staged recovery and uninstall preview; document its limits.
- Update release metadata, README, security policy, release guide and checksums. Preserve the v1 installation-state marker, service namespace and Restic backup tags.
- Keep existing production tuning, security defaults and upstream version pins unchanged. This is a fresh-host installer, not an in-place upgrade.
- Local static/unit tests passed; hosted CI and live VM checks not run here. See TESTING.md.

## [1.0.0] - 2026-12-14

Initial versioned release of Laravel Production Stack, adapted from the earlier private V4 deployment bundle.

- Fresh AlmaLinux 10.3 provisioning for Nginx, PHP 8.5, MySQL 8.4 LTS, Valkey 9.2 and Laravel 13.
- Hardware-aware resource sizing, traffic-first GoAccess and bot analytics, optional resource-limited monitoring.
- Standard Cloudflare CDN/WAF origin protection, Let's Encrypt, SELinux, rate-limit and Turnstile integration scaffolding.
- Encrypted Restic backups, staged recovery, and data-preserving or explicitly destructive uninstall modes.
- Unified `laravel-*` service, configuration, reporting and CLI namespace; application and database name `laravel`.
- Version marker, backup tags, README, and checksum manifest updated to match the renamed scripts. Legacy installation guard added.

This is not an upgrade for an existing host or a new upstream security audit. See TESTING.md and README.md before deployment.
