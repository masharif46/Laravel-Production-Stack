# Laravel Production Stack

**Automated Laravel server provisioning for AlmaLinux — performance, security, traffic analytics and encrypted backups.**

![Version](https://img.shields.io/badge/version-1.2.7-blue)
![AlmaLinux](https://img.shields.io/badge/AlmaLinux-10.3-0f4266)
![Laravel](https://img.shields.io/badge/Laravel-13-FF2D20)
![PHP](https://img.shields.io/badge/PHP-8.5-777BB4)
![MySQL](https://img.shields.io/badge/MySQL-8.4%20LTS-4479A1)
![Shell](https://img.shields.io/badge/shell-Bash-4EAA25)
![License](https://img.shields.io/badge/license-MIT-green)
[![CI](https://github.com/masharif46/Laravel-Production-Stack/actions/workflows/ci.yml/badge.svg)](https://github.com/masharif46/Laravel-Production-Stack/actions/workflows/ci.yml)

[Repository](https://github.com/masharif46/Laravel-Production-Stack) · [Releases](https://github.com/masharif46/Laravel-Production-Stack/releases) · [Issues](https://github.com/masharif46/Laravel-Production-Stack/issues) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md)

A traffic-first Bash toolkit for provisioning a dedicated AlmaLinux 10.3 server for Laravel applications: marketplaces, e-commerce, SaaS, business websites and APIs. It installs and configures Nginx, PHP-FPM, MySQL, Valkey, private GoAccess and bot reports, optional standard Cloudflare integration, and encrypted Restic backups. Direct HTTPS without a CDN or API token is the default. The installer prepares a minimal AlmaLinux host automatically. Optional infrastructure monitoring is disabled by default, leaving more resources for the application.

> [!IMPORTANT]
> **v1.2.7 is a fresh-server installer, not an in-place upgrade or a finished Laravel application.** Run only on a dedicated, fresh AlmaLinux 10.3 server, except for the documented narrow v1.2.1, v1.2.2 and v1.2.3 recovery paths. Review the scripts before executing them as root, take a provider snapshot and retain emergency console access. Local validation has been completed; live deployment, real backup recovery and application load testing remain necessary. See [TESTING.md](TESTING.md).

## Recovery from the v1.2.3 Nginx service-start failure

If the **fresh v1.2.3 installation** passed `nginx -t` but systemd reported `Job for nginx.service failed because the service did not take the steps required by its unit configuration.` followed by the line-1246 installer error, do not uninstall or regenerate the application. v1.2.4 introduced a guarded continuation for this exact default direct-HTTPS/backup checkpoint. It also corrects the earlier fresh-host traffic-directory guard, which rejected an expected directory before Nginx recovery could inspect it.

The new Nginx drop-in uses `Type=exec` and `daemon off;` with no systemd `PIDFile` dependency, validates configuration under the same command-line options, relabels known paths, and checks the local HTTP bootstrap response and HTTP-01 webroot before opening web ingress. It keeps the vendor service file and Nginx master PID file, but systemd tracks the actual foreground master. This avoids forking/PID-file readiness problems; the precise cause of the reported server failure remains unconfirmed without its journal. It will not bypass SELinux, silently remove PID files, kill unrelated processes or ignore service startup failures.

On the existing partially installed test server, with a provider snapshot and original direct-HTTPS settings:

```bash
cd /opt/Laravel-Production-Stack
git status
git pull --ff-only origin main
sha256sum -c SHA256SUMS
bash install.sh --version
bash install.sh --check-nginx-recovery
```

Use the original TLS contact email and only proceed if the exact checkpoint passes. Then:

```bash
bash install.sh --recover-nginx-config
```

Confirm `YES` after taking a snapshot. Existing keys, migrations, Valkey data, database credentials and traffic logs are preserved. The check rejects completed installations, unexpected config changes, later-stage services/certificates/backups, active web listeners or already-open web firewall services. If any condition fails, stop and use `sudo bash tools/doctor.sh` and inspect `journalctl -u nginx -b -n 80 --no-pager` privately. Do not delete data or bypass the guard. The previous v1.2.2 log-format recovery uses the same commands and now handles the expected old traffic directory. For a **fresh** server use `bash preflight.sh --check` followed by `bash install.sh` as before. Never run the fresh installer over a partial deployment.

### Diagnostics and limitations

`sudo bash tools/doctor.sh` is a read-only local diagnostic for the default TLS/backup profile; absent optional TLS/backup services may be reported if deliberately disabled. It reports service states, private-config readability, listeners, backup mount and the new installer phase marker without printing credential contents. Review output for sensitive addresses before sharing. The phase marker records the current major step, not proof of completion or authorization to repeat destructive stages. Recovery remains limited to explicitly recognized checkpoints; arbitrary failures are not automatically resumable. This release has isolated foreground Nginx and offline systemd unit tests, not a booted AlmaLinux systemd/SELinux integration test. See [TESTING.md](TESTING.md).

## Recovery from the v1.2.2 Nginx log-format failure

If the original default direct-HTTPS/backup installation stopped at `unknown log format "laravel_combined"` and the v1.2.2 line-1213 error, the application key, migrations, frontend assets and PHP-FPM should already exist. Do **not** repeat earlier recovery or change the application key. Version 1.2.3 renames the default HTTP server config so that `01-laravel-traffic.conf` is parsed first. It also fixes ownership of the generated MySQL tuning file (`root:mysql`, 0640), verifies the live database settings and private listeners, and makes the nonsecret PHP CLI ini readable (0644).

On the partially installed server, take a provider snapshot, review and verify the updated release, and run:

```bash
bash install.sh --check-nginx-recovery
```

Supply the original TLS email when prompted; the stored hostname is reused. Do not manually rename or edit the Nginx files before the check. If it passes, run:

```bash
bash install.sh --recover-nginx-config
```

Type `YES` only after confirming the snapshot and the original default direct-HTTPS/backup profile. The tool verifies the original release and exact error, generated configs, retained application key/build/migration history, private services, backup filesystem and absence of later-stage paths. It archives the existing state/log/config files, renames the default server config, corrects nonsecret PHP ini readability, then continues with Nginx, HTTPS, workers, reports and backups. It does not repeat migrations, rotate database passwords, reset the key or recompile Valkey. If any check rejects the state or a later phase fails, stop for manual review. It does not cover arbitrary failures or changed settings. Pass the original `AUTO_SECURITY_UPDATES=1` if it was enabled before failure. A public DNS A/AAAA record for the saved hostname and provider TCP 80/443 ingress are required for HTTP-01; never expose database or Valkey ports. Actual recovery on AlmaLinux remains to be verified.

## Recovery from the v1.2.1 security-file lint failure

The v1.2.1 installer could write new security PHP/Blade files as root:root with mode 0640 and then fail to read them as the Laravel account. v1.2.2 corrected the group and mode before linting; v1.2.3 retains that correction.

For the exact partial installation ending in `Could not open input file: config/laravel_security.php` and the v1.2.1 line-323 error, first take a provider snapshot. From the updated, reviewed repository run:

```bash
bash install.sh --check-security-recovery
```

Provide the original TLS contact email when prompted. The stored domain is reused. If all checks pass, run:

```bash
bash install.sh --recover-security-files
```

Confirm the snapshot and default direct-HTTPS profile by typing `YES`. The tool verifies the private state/log, exact generated security templates, expected environment, active local database/Valkey services, empty Laravel database, backup UUID, software versions, and absence of later-stage files and web listeners. It preserves the original state and log, then applies group-readable permissions and continues at the lint/autoload stage, without rerunning database creation, rotating passwords or recompiling Valkey. It is not an upgrade tool or a general recovery engine. Recovery assumes the original default direct HTTPS/backup profile, with no optional monitoring/CrowdSec/Cloudflare; explicitly pass the original AUTO_SECURITY_UPDATES setting if nondefault. Do not use it if you altered application files/settings, started migrations or deployed a real app. If recovery rejects the checkpoint or fails later, stop and inspect the log or restore the snapshot. This path has not been tested on a live AlmaLinux VM.


## Features

- **Performance:** hardware-aware PHP-FPM, Nginx, OPcache and MySQL tuning; separate Valkey instances for durable sessions/queues and evictable application cache; conservative fast-storage profile with database durability preserved.
- **Security:** SELinux enforcing, firewalld, localhost-only database/cache services, protected application secrets, restricted database runtime privileges, TLS renewal and optional Cloudflare-only origin access with verified proxy IP ranges.
- **Traffic-first analytics:** private GoAccess dashboard, structured Nginx logs, crawler IP-range checks, suspicious-traffic indicators and scheduled reports. Nginx rate limiting starts in observation mode; Laravel limiters and Turnstile require route integration.
- **Recovery:** encrypted, deduplicated Restic snapshots on a verified separate backup filesystem, retention and integrity checks, and a staged restore tool that does not overwrite the live application. Off-site copies require separate setup.
- **Operations:** systemd queue workers, scheduler, traffic reports and backup timers; resource-limited optional CrowdSec, Grafana, Prometheus, Loki and Alloy; data-preserving uninstaller with an explicit destructive purge option.
- **Networking:** static public IP with standard Cloudflare CDN/WAF or direct HTTPS hosting. No Cloudflare Zero Trust, Tunnel or `cloudflared` is installed.

## Architecture

```mermaid
flowchart TD
    V[Visitors and search engines] --> CF[Cloudflare CDN and WAF - optional]
    CF --> FW[Public IP and origin firewall]
    V -. Direct HTTPS alternative .-> FW
    FW --> N[Nginx and TLS]
    N --> P[PHP-FPM and Laravel]
    N --> G[Private GoAccess and bot reports]
    P --> M[MySQL 8.4 LTS]
    P --> D[Valkey durable sessions and queues]
    P --> C[Valkey application cache]
    P --> Q[Laravel queue workers and scheduler]
    M --> B[Encrypted Restic snapshots]
    D --> B
    P --> B
    B --> S[Separate mounted backup volume]
    S -. Operator-managed copy .-> O[Independent off-site backup]
```

## Table of contents

- [Quick start from GitHub](#quick-start-from-github)
- [Repository contents](#repository-contents)
- [Stack and operating priorities](#stack-and-operating-priorities)
- [Installer options](#installer-options-environment-variables)
- [Before installation](#before-installation)
- [Optional Cloudflare setup](#install--optional-public-ip--standard-cloudflare-no-tunnel)
- [Traffic and bot analysis](#traffic-and-bot-analysis)
- [Cloudflare origin security](#cloudflare-origin-security-and-verification)
- [Rate limiting and Turnstile](#rate-limiting-and-turnstile)
- [Optional monitoring](#grafana-prometheus-loki-alloy-when-install_monitoring1)
- [Post-installation acceptance checklist](#post-installation-acceptance-checklist)
- [Operational paths](#operational-paths)
- [Hardware tuning and production security](#hardware-tuning-and-production-security)
- [Automated backup and recovery](#automated-backup-and-recovery)
- [Uninstallation](#uninstall-v121--read-this-entire-section-before-removal)
- [Troubleshooting](#troubleshooting-and-verification)
- [Validation and limitations](#bundle-verification-and-limitations)
- [Repository maintenance and update reports](#repository-maintenance-and-update-reports)
- [Contributing, security and licensing](#contributing-security-and-licensing)

## Quick start from GitHub

### 1. Prepare only the external prerequisites

| Requirement | Recommended production setup |
|---|---|
| OS | Fresh AlmaLinux 10.3 with systemd/cgroup v2; SELinux may initially be disabled |
| CPU and RAM | 8 vCPU / 16 GB recommended; at least 2 vCPU / 7000 MiB visible |
| Storage | Fast SSD-class or NVMe-class root disk; at least 20 GiB free in `/var` |
| Backup volume | Existing local block filesystem with UUID in `/etc/fstab`, root-owned `/backup`, at least 20 GiB free |
| DNS | Public A record points to the origin public IPv4; correct AAAA only if IPv6 works |
| Network | Outbound package/DNS/NTP access; provider firewall allows TCP 80 and 443, SSH as appropriate |
| Access | Root or sudo, provider recovery console, pre-install VPS snapshot |

The installer will mount an existing, configured `/backup` filesystem if needed; it will not format disks, create partitions, overwrite fstab, change external DNS or configure your provider firewall. No Cloudflare account or DNS token is required. If you use Cloudflare as DNS provider only, set the DNS record to DNS-only (grey cloud). The token-free HTTP-01 challenge requires public reachability on TCP port 80 for issuance and renewal. See https://letsencrypt.org/docs/challenge-types/.

### 2. Clone and review

```bash
sudo dnf install -y git
cd /opt
sudo git clone https://github.com/masharif46/Laravel-Production-Stack.git
cd Laravel-Production-Stack
sha256sum -c SHA256SUMS
bash install.sh --version
```

Already cloned? Review your working tree, then use `git pull --ff-only origin main` rather than cloning again. Review the exact commit, source and CI/secret-scanning results before running as root. If published, pin the reviewed tag `v1.2.7` using `git checkout --detach v1.2.7`. Verify the manifest after checkout. Checksums detect accidental changes, not publisher authenticity. Do not pipe remote code into a root shell. You can also obtain the release ZIP when published on the [Releases page](https://github.com/masharif46/Laravel-Production-Stack/releases).

### 3. Optional standalone preflight (recommended for a first deployment)

Run the readiness report without changing packages, mounts, firewall rules, SELinux or services. It works before PHP is installed; providing `DOMAIN` is optional for the report.

```bash
sudo bash preflight.sh --check
```

The report distinguishes `[PASS]`, `[INFO]`, `[PREPARE]` and `[BLOCK]`. Exit status `0` means no local blockers/preparation items were detected, `10` means preparation or review is needed, `1` means a local blocker, and `2` means invalid arguments. A successful report is not proof of public reachability, remote CI, a usable backup or an end-to-end installation.

To automatically **prepare only** (without installing Nginx, PHP, MySQL, Valkey or Laravel), run:

```bash
sudo env DOMAIN=example.com TLS_EMAIL=admin@example.com TIMEZONE=Asia/Dhaka bash preflight.sh --prepare
```

Alternatively run `sudo bash preflight.sh --prepare` and enter your actual hostname and email when prompted. If preparation requires a reboot, it exits with status `75` and tells you how to resume. Reconnect and run:

```bash
sudo bash preflight.sh --resume
```

Repeat only when prompted for another reboot. On an already enforcing and prepared host the SELinux transition is skipped. After preparation succeeds, verify a new SSH connection and continue with the same saved configuration:

```bash
sudo bash install.sh --resume
```

The installer revalidates host prerequisites and may repeat idempotent OS preparation checks/updates before application provisioning. The pending root-only preparation state keeps the website/TLS and backup choices so you do not have to enter them again. Never run two preparation/installation processes concurrently. If the host changes after preparation, the installer can refuse to continue; inspect the error rather than deleting state or disabling security. The one-command option below uses the same preparation backend.

### 4. Run the automatic installer (alternative to standalone preparation)

```bash
sudo bash install.sh
```

In an interactive terminal the installer asks for your website hostname and certificate contact email. Or provide both values in one command (replace example values):

```bash
sudo env DOMAIN=example.com TLS_EMAIL=admin@example.com TIMEZONE=Asia/Dhaka bash install.sh
```

`TIMEZONE` is optional; the existing OS timezone is preserved if omitted. No manual SELinux, Firewalld, Cockpit, Chrony, package-upgrade or PHP-validation commands are required. Fast storage, backups, private five-minute traffic reports, least-privilege runtime DB grants and no optional monitoring remain the defaults. Automatic security-advisory RPM updates remain opt-in (`AUTO_SECURITY_UPDATES=1`); assess patch/restart impact. Rate limiting starts in observation mode to avoid unexpected customer blocking.

#### Automatic host preparation and reboot/resume

- Checks the OS, existing stack, conflicting ports, hardware, release manifest, script syntax, DNS resolution and backup mount. DNS resolution alone does not prove public ingress. PHP lint is deferred if PHP CLI is absent, then repeated automatically after PHP 8.5 installation. The strict CI validator still requires PHP.
- Installs SELinux policy/tools, Firewalld/nftables, Chrony and audit tools, updates AlmaLinux, starts time synchronization, disables the Cockpit socket/service and removes its active/selected zone firewall permissions. It disables intra-zone forwarding in the selected zone by default. It never starts a separate nftables service, flushes all rules or reassigns network interfaces. The selected firewall zone defaults to the existing default zone; specify `FIREWALL_ZONE` if necessary. SSH port is inferred from the current connection or a single `sshd -T` port. The installer preserves existing SSH permissions and does not widen an already-active SSH policy by default. Keep provider console access; test a second SSH connection after preparation.
- If SELinux is already enforcing with the targeted policy and persistent settings, it continues without a SELinux reboot. Otherwise it enables permissive boot, requests a reboot, schedules a forced filesystem relabel in permissive mode and requests another reboot. It checks boot identifiers, pending relabel markers, critical labels and audit records before establishing enforcement. It does not auto-approve AVCs or generate custom allow rules. See https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/using_selinux/changing-selinux-states-and-modes.
- When a reboot is necessary, answer the reboot prompt or reboot manually using your provider console. You may explicitly opt into a preparation reboot with `AUTO_REBOOT=1`. **After each required reboot, reconnect and run the same resume command:**

```bash
cd /opt/Laravel-Production-Stack
sudo bash install.sh --resume
```

The root-only `/var/lib/laravel-preflight` records the release, validated options (credential paths only, no token values) and SELinux phase/boot ID, including a ready phase after standalone preparation. The script rechecks prerequisites. It does not automatically start the application installer in the background at boot. Do not switch repository revisions during preparation. If audit records need review, resolve actual problems before using `SELINUX_AVC_REVIEWED=1` with `--resume`; this does not turn off enforcement. If preparation fails, address the error and resume. Explicit `FIREWALL_ZONE`, `SSH_PORT`, `SSH_ALLOW_CIDR`, `TIMEZONE` and `DISABLE_ZONE_FORWARD` settings may be supplied on `--resume` to correct administrative settings; the saved website/TLS and backup choices are retained. Application provisioning remains non-resumable once `/var/lib/laravel-installer` is created; restore the snapshot or use the documented partial-uninstall procedure rather than blindly rerunning. For the exact v1.2.0 early MySQL RPM transaction-test conflict only, see the guarded recovery procedure under [Troubleshooting](#troubleshooting-and-verification).

The installer installs Nginx and opens web ports only when ready for certificate issuance, obtains and renews a Let's Encrypt HTTP-01 certificate without a token, and configures PHP, MySQL, Valkey, Laravel, queues, reports and encrypted backups. With explicit isolated HTTP test mode it does not add public web firewall openings. Optional Cloudflare DNS-01/proxy features are still available in the [optional guide](#install--optional-public-ip--standard-cloudflare-no-tunnel).

### 5. Verify and operate

```bash
sudo systemctl --failed
sudo nginx -t
sudo systemctl status nginx php-fpm mysqld valkey@durable valkey@cache
sudo systemctl status laravel-queue.service laravel-scheduler.timer
sudo laravel-traffic --hours 24
sudo laravel-backup --list
sudo laravel-restore --list
```

Use the full [acceptance checklist](#post-installation-acceptance-checklist) and [restore drill](#4-safe-restore-drill-no-overwrite) before launch. Save the Restic password and an independent backup off-server. For a read-only removal preview, run `sudo bash uninstall.sh --dry-run`.

## Repository contents

| File | Purpose |
|---|---|
| [`preflight.sh`](preflight.sh) | Read-only host checks, prepare-only and preparation resume |
| [`install.sh`](install.sh) | Full traffic-first installation (includes host preparation) |
| [`uninstall.sh`](uninstall.sh) | Preview, cold backup, removal and optional data purge |
| [`backup.sh`](backup.sh) | Encrypted Restic backup and retention helper; also embedded in installer |
| [`restore.sh`](restore.sh) | List, verify and stage snapshots; also embedded in installer |
| [`README.md`](README.md) | Full installation, operation, security, backup and uninstall guide |
| [`TESTING.md`](TESTING.md) | Validation evidence and limitations |
| [`VERSION`](VERSION) | Release version |
| [`CHANGELOG.md`](CHANGELOG.md) | Release notes |
| [`SECURITY.md`](SECURITY.md) | Security guidance and private vulnerability reporting |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | Contribution and validation instructions |
| [`.gitignore`](.gitignore) | Excludes common local secrets and backup artifacts |
| [`check-updates.sh`](check-updates.sh) | Read-only upstream version report |
| [`.github/workflows/`](.github/workflows/) | GitHub Actions CI, secret scanning and scheduled update report |
| [`.github/dependabot.yml`](.github/dependabot.yml) | Weekly GitHub Actions dependency updates |
| [`tests/`](tests/) | Safe static tests and explicit disposable-VM integration runner |
| [`tools/checksums.py`](tools/checksums.py) | Regenerate or verify the release manifest |
| [`tools/prepare-host.sh`](tools/prepare-host.sh) | Installer-internal host preparation and SELinux reboot state machine |
| [`tools/retry-rpm-conflict.sh`](tools/retry-rpm-conflict.sh) | Guarded recovery for the exact v1.2.0 early MySQL RPM conflict; no package/data removal |
| [`docs/RELEASE.md`](docs/RELEASE.md) | Release and repository security setup |
| [`docs/INTEGRATION.md`](docs/INTEGRATION.md) | VM integration and screenshot guide |
| [`LICENSE`](LICENSE) | MIT license |
| [`SHA256SUMS`](SHA256SUMS) | Release file integrity checks |

One dedicated Laravel application per server is supported. The application directory is fixed to `/var/www/laravel`; the service account, database name and database user are `laravel` in v1.2.7. The `laravel-*` namespace is shared by all scripts. Example marketplace limiters are scaffolding; adapt them to your application routes. Existing installations using older namespaces are not automatically migrated.

## Stack and operating priorities

| Component | v1 selection |
|---|---|
| OS | AlmaLinux 10.3, systemd and cgroup v2 |
| Web server | Nginx 1.30.9 (pinned) |
| PHP | PHP 8.5 branch, Remi packages and PHP-FPM |
| Database | MySQL Community 8.4 LTS repository |
| Valkey | 9.2.2, source-built, separate durable and cache instances |
| App | Fresh Laravel 13 skeleton, Composer 2, Node.js 26.15.0 LTS/npm 11.21.3 |
| Web traffic | GoAccess, structured Nginx logs, Python bot analyzer |
| Security | Firewalld, SELinux contexts, rate-limit scaffolding, Turnstile scaffolding |
| TLS/CDN | Let's Encrypt HTTP-01 by default; optional Cloudflare DNS-01/CDN/WAF |
| Optional | CrowdSec, Grafana, Prometheus, Loki, Alloy (off by default) |
| Backup | Restic, encrypted deduplicated local snapshots on `/backup` (default) |
| External/manual | Matomo, Google Search Console, provider firewall, encrypted off-site copy |

Website traffic analysis is the priority. Use 8–16 GB RAM or more and leave advanced monitoring disabled unless needed. V1 requires >=7000 MiB visible RAM, at least two vCPUs, >=20 GiB free in `/var`, and >=3500 MiB application budget after subtracting overhead. With default backups, `/backup` must be a different mounted filesystem with a UUID and >=20 GiB free. No disk is partitioned or formatted. Full monitoring additionally requires >=14000 MiB visible RAM, >=4 vCPU and >=30 GiB free in `/var`. Production storage must account for uploads, database growth, logs and backups. No claim of benchmarked capacity is made.

## Installer options (environment variables)

The following are passed via `sudo env NAME=value ... bash install.sh`. Replace all example domains, addresses and emails with your actual values. `DOMAIN` and `TLS_EMAIL` are required for production (prompted interactively when absent); only explicit `ALLOW_HTTP_TEST=1` permits no TLS.

| Variable | Default | Meaning |
|---|---|---|
| `DOMAIN` | Required | One fully qualified hostname, no URL scheme, path, wildcard or port. |
| `TLS_EMAIL` | Required for production | Let's Encrypt account email. |
| `ALLOW_HTTP_TEST` | `0` | Set `1` to allow isolated HTTP-only testing without TLS email. Never serve real customer traffic in this mode. |
| `BACKUP_ENABLED` | `1` | Restic, verified separate `/backup` mount, first backup and nightly/weekly timers. `0` skips backup provisioning for testing. |
| `FAST_STORAGE` | `1` | MySQL I/O background capacity 2000/4000. Set `0` for slow storage (200/400). |
| `DB_RUNTIME_LEAST_PRIVILEGE` | `1` | Restrict runtime MySQL user to DML after initial migrations; `0` retains schema privileges (only deliberate exceptions). |
| `AUTO_SECURITY_UPDATES` | `0` | `1` schedules daily `dnf upgrade --security --refresh` at 06:30 Asia/Dhaka; no automatic reboot. Review third-party advisories separately. |
| `FIREWALL_ZONE` | `auto` | Existing default zone; specify the actual web/SSH zone for unusual networks. |
| `SSH_PORT` | Auto | Current SSH connection port or a single `sshd -T` port; cannot be 80/443. |
| `TIMEZONE` | Empty | Preserve current OS timezone; optionally use an IANA name such as Asia/Dhaka. Existing backup/update timers remain fixed to Asia/Dhaka. |
| `DISABLE_ZONE_FORWARD` | `1` | Disable intra-zone forwarding in selected zone; `0` for intentional forwarding hosts. |
| `AUTO_REBOOT` | `0` | `1` authorizes preparation reboots; reconnect and run `--resume` each time. |
| `SELINUX_AVC_REVIEWED` | `0` | Explicit confirmation after reviewing and resolving actual relabel audit issues; does not disable enforcement. |
| `SSH_ALLOW_CIDR` | Empty | One trusted IPv4/IPv6 network; adds a source-specific SSH rule, does not revoke existing rules. |
| `CF_DNS_CREDENTIALS` | Empty | Absolute root-owned non-symlink INI file, mode 0600 or 0400, containing one scoped API token. |
| `CLOUDFLARE_ONLY` | `auto` | `1` restricts external web ingress to Cloudflare; requires DNS-01 credentials and proxy handling. `0` disables guard. Auto enables it when credentials are supplied. |
| `CLOUDFLARE_PROXY` | `auto` | `1` restores real client IPs from trusted Cloudflare ranges; `0` disables; auto enables for guard or AOP. |
| `CLOUDFLARE_AOP_CA` | Empty | Absolute path to a privately generated dedicated zone/hostname AOP CA PEM. Requires TLS and matching Cloudflare-side AOP. Never use a shared Cloudflare CA. |
| `REPORT_INTERVAL_MIN` | `5` | 5–60 minutes between completed scheduled traffic reports. |
| `RATE_LIMIT_DRY_RUN` | `on` | Observe would-be Nginx rate-limit violations; `off` enforces. |
| `INSTALL_CROWDSEC` | `0` | `1` installs detection; no automatic blocking bouncer. |
| `CROWDSEC_SHARE` | `0` | `1` allows CrowdSec Central API signal sharing; initial registration may still occur at `0`. |
| `INSTALL_MONITORING` | `0` | `1` installs private Grafana, Prometheus, Loki and Alloy with resource ceilings. |
| `RUN_VALKEY_TESTS` | `0` | `1` runs upstream Valkey integration tests before installation. |

Only a single domain is configured automatically. Additional hostnames such as `www`, API or admin subdomains require deliberate DNS, virtual host, TLS and application configuration. Keep secrets out of command-line arguments and shell history.

## Before installation

- Fresh AlmaLinux 10.3 minimal VPS, static public IPv4 (IPv6 optional), working DNS, internet and systemd/cgroup v2. This is a full replacement installer, NOT an in-place upgrade. It refuses an existing application or service directories. Snapshot first. Do not bypass existing-installation safeguards to force a reinstall. A separate backup disk, root-owned and not group/world-writable, is required by default. Keep its persistent mount in `/etc/fstab` and verify `findmnt --mountpoint /backup`. The installer enables and verifies SELinux enforcing before application provisioning; a disabled/permissive host may require reboot/resume and audit review.
- Minimum 8 GB nominal RAM and two vCPU; the target is 16 GB/8 vCPU. Optional CrowdSec needs additional headroom; optional full monitoring requires 16 GB nominal RAM, at least 4 vCPU and 30 GiB free in `/var`. Prefer a separate monitoring VPS under heavy traffic.
- Default: GoAccess, bot analysis, private reports, 5-minute reporting, daily aggregate snapshots, Nginx and Laravel rate limiting in observation/route-scaffolding mode. CrowdSec and Grafana/Prometheus/Loki/Alloy are OFF unless explicitly requested. Matomo and Google Search Console are external, not installed. No Zero Trust, Cloudflare Tunnel or cloudflared.
- Software selections in v1.2.7: Nginx 1.30.9, Valkey 9.2.2, Node.js 26.15.0 (bundled npm 11.21.3), and optional Prometheus 3.13.7 LTS are pinned; PHP 8.5, MySQL 8.4 LTS, Laravel 13 and Composer 2 resolve compatible stable packages. GoAccess uses EPEL, optional CrowdSec/Grafana/Loki/Alloy use vendor RPMs. These are release selections, not a claim that all versions are currently the latest. Review new security patches and vendor key rotation before deployment; no new comprehensive upstream security audit was performed for this release.
- Choose the correct active firewalld zone and SSH port. Retain your provider emergency console, an open SSH session and a tested second SSH connection. The installer never revokes existing SSH rules. Restrict them separately only after verifying access. Configure provider-level DDoS protection, SSH filtering, backups and IPv6 ingress as appropriate.

## Install — optional: public IP + standard Cloudflare (no Tunnel)

1. Add your real domain to Cloudflare; create a proxied (orange cloud) A record for the origin's public IPv4. Add AAAA only if the origin supports IPv6 and it is secured. Set SSL/TLS Full (strict), and configure WAF/bot policies. Bypass CDN caching for `/up` and dynamic/private routes. Before the origin is installed, a Cloudflare error is normal.
2. Create a Cloudflare API token scoped to DNS Edit for only this zone (and any zone-read permission required for lookup). Do NOT use the Global API Key. On the server, create a root-only file and edit it without recording the token in shell history:

```bash
sudo install -m 0600 /dev/null /root/laravel-cf.ini
sudoedit /root/laravel-cf.ini
```

File content (replace placeholder with the real secret, never post it in chat):

```ini
dns_cloudflare_api_token = YOUR_SCOPED_TOKEN
```

3. Run the installer:

```bash
chmod +x install.sh
sudo env DOMAIN=laravel.example.com TLS_EMAIL=admin@example.com \
  CF_DNS_CREDENTIALS=/root/laravel-cf.ini \
  CLOUDFLARE_ONLY=1 CLOUDFLARE_PROXY=1 \
  FAST_STORAGE=1 BACKUP_ENABLED=1 INSTALL_MONITORING=0 INSTALL_CROWDSEC=0 \
  REPORT_INTERVAL_MIN=5 RATE_LIMIT_DRY_RUN=on \
  bash install.sh
```

The token is copied into `/etc/letsencrypt/laravel-secrets/cloudflare.ini` mode 0600 for unattended DNS-01 renewal. Keep the renewal copy protected, rotate it in place when the token changes. Verify the Cloudflare dashboard token scope. In this mode the installer automatically enables `CLOUDFLARE_ONLY=1` and `CLOUDFLARE_PROXY=1`: it installs a dedicated nftables ingress guard alongside firewalld, validates the official Cloudflare IPv4/IPv6 ranges, restores visitor IPs, and refreshes the ranges daily. The guard covers TCP 80/443 on every external interface, not SSH or other ports; loopback remains available for health checks. A dedicated boot service is required by Nginx. The guard does not replace the provider firewall, and does not prevent upstream link saturation. Do not enable another nftables service that flushes the whole ruleset. Use the provider firewall to mirror the Cloudflare web allowlist if possible. A provider-level firewall must be maintained separately.

### Direct public-IP default / HTTP-01 certificate

If no Cloudflare API token is supplied, HTTPS uses HTTP-01 webroot renewal. Public web ports remain open and real-IP restoration defaults OFF. For a directly hosted site:

```bash
sudo env DOMAIN=laravel.example.com TLS_EMAIL=admin@example.com \
  bash install.sh
```

If intentionally proxying Cloudflare with HTTP-01 instead, add `CLOUDFLARE_PROXY=1`; keep the public ACME path reachable and uncached. Origin ingress is not restricted by the installer in that mode. Use DNS-01 mode for a Cloudflare-only origin. `CLOUDFLARE_ONLY=0` can explicitly disable the guard even with DNS-01 credentials; specify `CLOUDFLARE_PROXY=1` if proxying. Never trust arbitrary proxy headers. Omitting TLS_EMAIL requires `ALLOW_HTTP_TEST=1` and is for isolated testing only.

### Optional modules

```bash
sudo env DOMAIN=laravel.example.com TLS_EMAIL=admin@example.com \
  CF_DNS_CREDENTIALS=/root/laravel-cf.ini \
  INSTALL_CROWDSEC=1 INSTALL_MONITORING=1 \
  bash install.sh
```

Use `--help` for parameters. Omit `INSTALL_MONITORING=1` unless you truly need infrastructure monitoring. Use `REPORT_INTERVAL_MIN=15` for longer intervals on busy servers. `SSH_ALLOW_CIDR=192.0.2.10/32` (example only) adds a source-specific SSH rule rather than a new broad rule; existing permissions are intentionally preserved and this is not a full SSH lockdown. `RATE_LIMIT_DRY_RUN=on` is the default. CrowdSec detects threats; no automatic bouncer is installed. `CROWDSEC_SHARE=0` disables ongoing Central API connection, though the package may perform initial registration. External crawler-list lookups do not send your access logs.

## Traffic and bot analysis

```bash
sudo laravel-traffic --hours 24
sudo laravel-traffic --hours 1 --top 30
sudo laravel-traffic --hours 24 --json
sudo goaccess /var/log/laravel-traffic/access.log --log-format=COMBINED
sudo tail -F /var/log/laravel-traffic/events.jsonl
sudo systemctl start laravel-traffic-report.service
sudo ls -lh /var/lib/laravel-reports/
```

Private GoAccess HTML and JSON/text bot reports are scheduled 5 minutes after each previous job finishes (configurable 5–60 minutes). A report job has a 768 MiB memory ceiling, 384 MiB soft pressure threshold, 25% of one core CPU quota and low CPU/I/O weights. A busy report may exceed the intended interval, time out, or be killed; the prior report is retained for whichever individual output did not complete. Inspect its timer and timestamps. GoAccess shows a bounded snapshot of the current access log, up to 200,000 lines or 64 MiB. The bot CLI uses a bounded sample of the current/rotated JSON logs (default maximum 100,000 records); `sampled: true` indicates truncation. Neither unique IPs nor GoAccess's estimated visitors are exact people counts. The bot JSON and text reports are produced from the same scan. GoAccess is a separate snapshot; its counts can differ from bot totals. Referrers are intentionally not logged. GeoIP/countries and edge referral analytics can be reviewed in Cloudflare; no local GeoIP database is provisioned. Nginx origin reports exclude requests served solely by Cloudflare's CDN or blocked at the edge; use Cloudflare analytics for those.

Reports classify Googlebot/Bingbot claims matching fresh published IP ranges separately from other claims. AI/automation user-agent strings are unverified. Suspicious behavior includes scanner paths, repeated rate-limit rejections, high error ratios, and bursts. These are review signals, not proof of malicious activity. A human-like user agent is not proof of a human. Carrier-grade NAT and corporate proxies share IPs; avoid blanket IP bans. Google/Bing IP matches use the current published range list, not historical ownership. Old/unavailable lists are never treated as verified.

Report storage: `/var/lib/laravel-reports/traffic.html`, `bots.txt`, `bots.json`. Daily aggregate files under `daily/YYYY-MM-DD.json` retain up to 365 days and contain counts, not raw IP addresses or URLs. Each completed UTC day is summarized at the first successful scheduled run on the following day; missed days are not backfilled automatically. A bounded or missing log can undercount, including zero, so daily snapshots are not exact historical traffic totals. Do not add daily unique IP counts to estimate unique people. To inspect a completed UTC day in retained logs: `sudo laravel-traffic --day 2026-12-09 --json`. These are root-only. Copy the HTML securely to your computer using an authorized SSH/SFTP account; do not publish the reports under Laravel `public/`.

```bash
sudo systemctl list-timers 'laravel-*'
sudo journalctl -u laravel-traffic-report.service -n 50 --no-pager
sudo journalctl -u laravel-crawler-refresh.service -n 50 --no-pager
```

The access logs exclude raw query strings, referrers, request bodies, cookies and Authorization headers. Several standard token-bearing URL paths are redacted. Adapt the Nginx map to your own sensitive routes; path segments and user agents can still contain personal information. Nginx error logs and other application logs may include sensitive details; do not forward them blindly. Logrotate keeps up to 14 rotations (size thresholds checked at rotation time). Monitor disk usage and adjust retention to your legal/privacy and operational needs. The data is not anonymized; use access controls and a retention policy.

## Cloudflare origin security and verification

- Public IP + standard Cloudflare CDN/WAF is an optional configuration. Direct HTTPS needs no Cloudflare account. No tunnel, Zero Trust or cloudflared. Account-side settings are not created or changed by the installer. Use proxied DNS, Full (strict), appropriate WAF/managed challenges, verified crawler exceptions, DNSSEC, and cache bypass for authenticated/private pages, contact details, `/up`, and ACME challenge paths in HTTP-01 mode.
- Cloudflare source IP filtering does not prove that a connection belongs to YOUR Cloudflare zone. For maximum security add a dedicated zone/hostname Authenticated Origin Pulls (AOP) client certificate signed by your own dedicated CA. Install only the dedicated CA's public PEM certificate on the origin. Keep its private key offline. Configure matching AOP on Cloudflare before installation and pass `CLOUDFLARE_AOP_CA=/root/my-zone-aop-ca.pem`. The script rejects the shared/global CA and verifies direct HTTPS rejection plus public `/up` reachability. The origin stays fail-closed on AOP verification failure. Verify actual certificate provenance: script checks are not proof that you created a private CA. Do not use source IP or restored CF headers as the sole identity/authentication check.
- The script validates fresh network lists before replacing them and uses a separate `inet laravel_origin` nft table; no global flush. If fetching or validating new ranges fails, keep the previous configuration. Updates to the nginx trust list and firewall are sequential, not a distributed atomic transaction. If an external firewall tool deletes the guard, reapply it promptly. Verify after reboots and firewalld reloads. Use provider-level allowlisting as an independent layer. Localhost is deliberately exempt from the filter, for administration and pre-AOP health tests.
- In the recommended DNS-01 mode, certificate issuance and renewal use the API token and do not depend on public ACME HTTP access. Test renewal once after deployment:

```bash
sudo certbot renew --dry-run
sudo systemctl status laravel-certbot.timer
sudo systemctl status laravel-origin-firewall.service
sudo nft list table inet laravel_origin
sudo systemctl status laravel-cloudflare-refresh.timer
sudo nginx -t
sudo firewall-cmd --get-active-zones
```

From a separate machine (not the origin), `curl -fsS https://YOUR_DOMAIN/up` should succeed. With the guard enabled, `curl --connect-timeout 5 --resolve YOUR_DOMAIN:443:YOUR_ORIGIN_IPV4 https://YOUR_DOMAIN/up` should fail from a non-Cloudflare source. Test IPv6 too if assigned. Ensure your provider console and SSH are accessible before changing any access rules. Validate after reboot. Check that actual visitor IPs, rather than CDN addresses, appear in Nginx logs. With Cloudflare-only ingress but no dedicated AOP, IP restoration is best-effort, not proof of zone-specific authentication.

Official references: https://certbot-dns-cloudflare.readthedocs.io/en/stable/ , https://developers.cloudflare.com/fundamentals/concepts/cloudflare-ip-addresses/ , https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/ . EPEL packages `python3-certbot-dns-cloudflare` for EL10.3.

## Rate limiting and Turnstile

Nginx uses `20r/s` per client IP with burst 40 on the main application location. Dry-run is on initially. Inspect the reports for `REJECTED_DRY_RUN`; once the real-client-IP setup is correct and limits are appropriate for actual traffic, enable enforcement:

```bash
sudoedit /etc/nginx/snippets/laravel-rate-limit.conf
# Change both limit_req_dry_run and limit_conn_dry_run from on to off;
sudo nginx -t && sudo systemctl reload nginx
```

The application code includes named Laravel limiters, stored separately in logical DB 2 on the durable Valkey instance (port 6379, noeviction). This is not a separate memory quota: high-cardinality rate-limit/replay keys share memory with sessions and queues. Monitor memory and never flush this instance. The separate cache Valkey on port 6380 remains evictable. Do not call `throttleWithRedis()` without deliberately updating the backend design; the default throttle middleware uses the configured dedicated limiter cache store.

| Named middleware | Initial quota |
|---|---:|
| `throttle:browse` | 120/min |
| `throttle:search` | 30/min |
| `throttle:login` | 5/min/IP |
| `throttle:register` | 3/hour/IP |
| `throttle:password-reset` | 3/hour/IP |
| `throttle:post-ad` | 10/hour |
| `throttle:reveal-contact` | 10/hour |
| `throttle:send-message` | 20/hour |
| `throttle:report-ad` | 10/hour |
| `throttle:upload` | 30/hour |
| `throttle:api` | 60/min |

These are starting values. Sensitive write routes also need authentication/authorization, CSRF protection, validation and application-level anti-spam rules. Add per-account/identifier limits to login and password reset as appropriate; these supplied defaults only throttle them by IP. No business-specific application routes exist yet in the fresh Laravel skeleton. Apply the named middleware to your implemented controllers/routes. For example, inside the app's web routes (only after creating the controller):

```php
use App\Http\Controllers\RegistrationController;
use Illuminate\Support\Facades\Route;

Route::post('/register', [RegistrationController::class, 'store'])
    ->middleware(['throttle:register', 'turnstile:register']);
```

Create a real Turnstile widget for your hostname in the Cloudflare dashboard. Edit `/var/www/laravel/.env` with `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY`. Keep the secret server-side. Use the installed Blade component inside the registration form with CSRF:

```blade
@csrf
<x-turnstile action="register" />
```

The middleware verifies the token using Siteverify, exact hostname, expected action, and a local atomic replay reservation. It fails closed if configuration or the verification service is unavailable; handle 422/503 responses and refresh the widget on retry. Configure separate widget actions for other routes and use matching Blade action values. For live use, complete end-to-end tests with your real widget keys, including invalid/expired/replayed tokens and a verification service outage. Do not include the tokens in logs. See https://developers.cloudflare.com/turnstile/get-started/server-side-validation/.

After editing the environment/config/routes, rebuild cached config and restart the worker as the app user, not root:

```bash
cd /var/www/laravel
sudo -u laravel php artisan optimize:clear
sudo -u laravel php artisan optimize
sudo systemctl restart laravel-queue
sudo systemctl reload php-fpm
```

The application code is root-owned for security; deployments must update it with a deliberate release procedure. Do not give the PHP-FPM runtime user write access to source code or `.env`. Note that `optimize:clear` may clear the general Laravel cache; never flush the durable Valkey instance.

## CrowdSec (when INSTALL_CROWDSEC=1)

```bash
sudo cscli metrics
sudo cscli alerts list
sudo cscli decisions list
sudo cscli collections list
sudo journalctl -u crowdsec -n 100 --no-pager
```

The installer configures Nginx combined-log and SSH-journal acquisition. Confirm events are parsed after real traffic arrives. There is no automatic blocking component. For Cloudflare deployments, choose a compatible edge/HTTP remediation component and scope its credentials to your zone. An origin firewall generally sees Cloudflare proxy IPs, not the individual user. Review false positives before blocking, and verify CrowdSec's sharing/privacy settings. See https://docs.crowdsec.net/u/getting_started/installation/linux/ and https://app.crowdsec.net/hub/author/crowdsecurity/collections/nginx.

## Grafana, Prometheus, Loki, Alloy (when INSTALL_MONITORING=1)

Disabled by default. If enabled, the following cgroup v2 budgets apply; CPU quota is a percentage of ONE core, not the entire server. These are ceilings, not guaranteed allocations. Each service also has low CPU/I/O weights.

| Component | MemoryHigh | MemoryMax | CPUQuota |
|---|---:|---:|---:|
| Traffic report | 384 MiB | 768 MiB | 25% |
| Backup / maintenance | 768 MiB | 1 GiB | 50% |
| CrowdSec (optional) | 384 MiB | 512 MiB | 25% |
| Grafana | 768 MiB | 1 GiB | 50% |
| Prometheus | 1 GiB | 1.5 GiB | 75% |
| Loki | 2 GiB | 3 GiB | 100% |
| Alloy | 384 MiB | 512 MiB | 25% |
| Optional monitoring slice (shared, includes helper) | 4224 MiB | 6 GiB | 250% |

The application memory tuning subtracts 2560 MiB for OS/report/backup overhead, another 512 MiB if CrowdSec is selected, and 6144 MiB if full monitoring is selected before deriving InnoDB, PHP-FPM and Valkey defaults. These are initial heuristic budgets, not hard reservations. PHP worker RSS, Valkey AOF/fork memory, MySQL overhead, filesystem cache and concurrency must be measured. MemoryMax can trigger cgroup OOM termination; review restarts, scrape failures and ingestion loss. GoAccess manual interactive commands run outside the scheduled service limit unless separately constrained. The optional monitoring slice includes health collection helper activity, so its aggregate quota can constrain the individual maximums.

Prometheus/Alloy scrape interval is 60s. Prometheus query timeout 30s, max 4 concurrent queries, 5 million samples per query. Loki timeout 30s, max 2 concurrent queries, 24h query range, limited parallelism. Grafana minimum refresh 1 minute. Loki remains 7-day retention; Prometheus remains 15 days / 5 GB size target.

```bash
sudo systemd-cgtop
sudo systemctl show system-laravelmonitoring.slice -p MemoryCurrent -p MemoryHigh -p MemoryMax -p CPUUsageNSec -p CPUQuotaPerSecUSec
sudo systemctl show laravel-traffic-report.service -p MemoryCurrent -p MemoryPeak -p MemoryMax -p CPUQuotaPerSecUSec
```

Local only; no dashboard ports are opened on firewalld. Access through an authenticated SSH tunnel from your workstation:

```bash
ssh -N -L 3000:127.0.0.1:3000 your-ssh-user@your-server
```

Open `http://127.0.0.1:3000` locally. Username `admin`. Obtain the generated initial password securely using `sudo cat /root/.laravel-grafana.env` on the server and rotate it through Grafana after signing in. Do not share it. The provisioned `Laravel traffic and server health` dashboard shows CPU, memory, service status, Nginx request rates, 4xx/5xx and rate-limit rejections. Prometheus also receives MySQL/Valkey basic health metrics. It does not include deep MySQL/Valkey/PHP-FPM exporter metrics or a configured notification destination. Configure extra exporters, thresholds and Grafana alert contact points separately if needed.

```bash
sudo systemctl status laravel-prometheus laravel-loki laravel-alloy grafana-server
sudo systemctl status laravel-service-metrics.timer
sudo journalctl -u laravel-alloy -n 100 --no-pager
curl -fsS http://127.0.0.1:9090/-/ready
curl -fsS http://127.0.0.1:3100/ready
```

Loki retention is seven days, Prometheus retention is 15 days and size target 5 GB. Filesystem Loki has no automatic disk-capacity limit; monitor available disk and adjust ingestion/retention. Grafana and monitoring APIs listen on loopback only; local users/processes may still reach unauthenticated Prometheus and Loki APIs. This assumes a single-purpose VPS, not a shared hostile multi-tenant host. No high availability or remote backup is configured. Monitoring databases are not included in routine backups (configuration is retained where specified).

## Matomo and Google Search Console (external setup)

Matomo is **not installed** by this script: deploy it separately on an analytics hostname/server with its own database/account, then obtain the official tracker from your own Matomo instance. Add the tracker to the site's Blade layout only when appropriate for user consent and privacy. Configure IP anonymization, data retention and opt-out. Track listing views, searches, registrations, contact reveals, messages and paid listing conversions without collecting private message bodies, phone numbers or raw form data. See https://matomo.org/faq/on-premise/matomo-requirements/.

Verify your domain in Google Search Console, submit your application's sitemap, and monitor indexing and crawl statistics. These account-side actions are not performed by a root Bash installer.

## Validation scope

v1.2.7 adds Node runtime dependencies and loader checks. v1.2.6 adds Node.js 26 LTS and vendor PHP-FPM upstream archival. v1.2.5 added explicit clean reset uninstallation. v1.2.4 adds foreground Nginx supervision, local HTTP readiness, diagnostics and a guarded v1.2.3 recovery. v1.2.3 fixes Nginx configuration ordering and MySQL/PHP configuration readability, adds a second narrow checkpoint recovery, retains the v1.2.2 security-file correction, retains the v1.2.1 mixed-MySQL-RPM fix, and retains the v1.2.0 standalone preflight check/prepare/resume interface, automated host preparation, direct-HTTPS-first instructions, reboot/resume and fresh-host lint handling. It retains the v1.1.0 CI, report-only update checker, production tuning, backup format and upstream pins. Release-specific and inherited local checks are distinguished in [TESTING.md](TESTING.md). The installed application is a Laravel framework scaffold, not a finished business application. No live AlmaLinux 10.3 deployment, certificate issuance, SELinux enforcement exercise, real database recovery, production load test, actual Restic repository operation or provider firewall test was performed here. Mocked/syntax tests do not prove server compatibility. Test a fresh staging VPS and restore an actual backup before production. External Cloudflare settings, SSH policy, off-site replication, payment/email and real application routes must be configured by you.

## Post-installation acceptance checklist

Run on the server after the installer succeeds (and repeat after reboot):

```bash
cat /etc/almalinux-release
sudo nginx -t
nginx -v
php -v
sudo mysql --defaults-extra-file=/root/.laravel-mysql-root.cnf -Nse 'SELECT VERSION();'
/usr/local/bin/valkey-server --version
sudo -u laravel bash -c 'cd /var/www/laravel && php artisan --version'
composer --version
node --version
npm --version
sudo systemctl status nginx php-fpm mysqld valkey@durable valkey@cache
sudo systemctl status laravel-queue.service laravel-scheduler.timer
sudo systemctl status laravel-traffic-report.timer laravel-crawler-refresh.timer
sudo systemctl --failed
sudo ss -lntp
getenforce
sudo firewall-cmd --get-active-zones
```

From a different machine, test the real website and `/up`, check HTTP-to-HTTPS behavior, view actual visitor IPs in the origin logs, and confirm that unrelated hostnames and direct origin access are rejected if Cloudflare-only ingress is configured. Test IPv6 as well if it is enabled. Make sure MySQL, Valkey and optional monitoring are not publicly reachable. Verify certificate renewal, application forms, authorization and rate limiting before accepting customers. A passing `/up` is not a full functional or database test. If packages or the kernel were upgraded, schedule a reboot and recheck the services, firewall and SSH access. SELinux should remain enforcing; investigate AVCs instead of turning it off.

## Operational paths

| Path | Purpose |
|---|---|
| `/var/lib/laravel-preflight` | Root-only pending preparation settings/phase; removed when application provisioning starts |
| `/var/www/laravel` | Laravel source |
| `/var/www/laravel/public` | Nginx web root |
| `/var/www/laravel/.env` | Private application configuration and secrets |
| `/etc/nginx/conf.d/laravel.conf` | Site virtual host |
| `/etc/nginx/snippets/laravel-rate-limit.conf` | Nginx rate-limit policy |
| `/etc/php-fpm.d/laravel.conf` | PHP-FPM application pool |
| `/etc/php.d/99-laravel.ini` | PHP settings |
| `/etc/my.cnf.d/90-laravel.cnf` | MySQL settings |
| `/root/.laravel-mysql-root.cnf` | Private MySQL administrative credentials |
| `/var/lib/mysql` | MySQL data |
| `/etc/valkey/`, `/var/lib/valkey/` | Valkey configuration and data |
| `/var/log/laravel-install.log` | Installation log |
| `/var/lib/laravel-installer/complete` | Installed domain/completion marker |
| `/var/log/laravel-traffic/` | Combined and structured origin access logs |
| `/var/lib/laravel-reports/` | Private traffic reports and daily summaries |
| `/etc/letsencrypt/laravel-secrets/cloudflare.ini` | Copied DNS-01 credentials, if used |
| `/root/.laravel-grafana.env` | Initial Grafana credentials, if installed |
| `/backup/laravel-restic` | Encrypted Restic repository, never publicly served |
| `/root/.laravel-restic-password` | Repository key password; copy safely OFF-SERVER |
| `/var/lib/laravel-installer/backup-uuid` | Expected backup filesystem UUID |
| `/usr/local/sbin/laravel-backup` | Backup, listing, verification and retention |
| `/usr/local/sbin/laravel-restore` | Staged recovery helper |

Keep these paths private as appropriate. Never print secrets to a shared terminal, upload them to public issue trackers or expose the backup files over Nginx.

## Hardware tuning and production security

Example reference host benchmarked on December 14, 2026: eight vCPUs, 15.36 GiB visible RAM, 220 GiB primary disk (179 GiB free), 200 GiB mounted backup disk (186 GiB free), ~32,886 mixed random IOPS and 0.88–1.06 ms average sync latency. These are 30-second tests; the underlying physical storage, sustained performance, CPU quota and network speed are not confirmed. With monitoring/CrowdSec off, the computed values on 16,107,940 KiB of RAM are:

| Setting | Target |
|---|---:|
| Nginx | Auto workers, 8192 worker connections, 65536 file limit |
| PHP-FPM | 20 dynamic workers, start/min 4, max spare 8, recycle after 500 requests |
| PHP | 256 MiB request memory limit, 256 MiB OPcache, 32 MiB interned strings |
| MySQL | 4 GiB buffer pool, 2 GiB redo capacity, 100 connections, 256 MiB TempTable RAM limit |
| InnoDB background I/O | 2000 / 4000 (conservative SSD-class tuning) |
| MySQL durability | `innodb_flush_log_at_trx_commit=1`, `sync_binlog=1`, doublewrite ON |
| MySQL binlogs | 7-day expiration; not an automatic point-in-time recovery solution |
| Valkey | 1 GiB each durable/cache data memory, separate eviction policies |
| Laravel queue | Two workers (one on smaller hosts); worker memory recycling |
| Linux | Swappiness 10; socket backlog 4096 |
| Nginx traffic logs | 64 KiB buffers, flush every 5s; private reports every 5 minutes |
| Backup | 1 GiB hard RAM / 50% of one CPU core; low I/O priority |

These are starting values, not reservations or proven maximum traffic. PHP memory_limit excludes some native allocations; MySQL per-connection buffers, Valkey fork/AOF, PHP workers and backup processes can exceed modeled budgets. Measure `systemd-cgtop`, `vmstat`, `iostat -xz 1`, `free -h` and p95/p99 origin response latency. Watch MySQL slow statement digests using Performance Schema; enable raw slow query logs temporarily only with privacy review and rotation. Do not set unsafe fsync flags to obtain better benchmark results. The installer does not assume ROTA=0; measured storage justifies FAST_STORAGE=1. For a different slower node set FAST_STORAGE=0. Avoid putting image transformations in synchronous web requests; use bounded queues and unique resized WebP/AVIF filenames. Index common listing category/location/price filters and check actual query plans. Cache public static assets and carefully designed public application responses; never blanket cache logged-in users, CSRF responses, contact details or private messages. V1 does not turn on PHP FastCGI page caching by default.

Nginx now applies per-IP connection limits alongside rate limits; both begin in dry-run mode. Public `/storage/` is restricted to raster image extensions, not a content validation guarantee. Keep private media elsewhere; decode/re-encode actual image bytes, restrict uploads and filenames, and ensure public storage cannot contain sensitive data. Versioned Vite assets get long browser expiration, public raster images seven days: use immutable filenames or purge on changes. Security headers, PHP front controller isolation, private `.env`, TLS, loopback DB and Valkey, SELinux and scoped Cloudflare IP filtering remain. Set AOP only with a dedicated zone/hostname CA and matching Cloudflare configuration. Do not disable SELinux or trust forwarded headers from arbitrary clients. No SSH password/root-login changes are applied automatically: configure a separate sudo administrator with verified keys, retain console access, and validate `sshd -t` before reloading SSH. Restrict provider and host SSH to known management sources after testing. Keep all package and application dependencies patched; AUTO_SECURITY_UPDATES=1 is optional, only covers security advisory RPMs and does not guarantee live services restart or kernel updates take effect. Test patch rollouts, reboot if needed and recheck all services. Source-built Valkey needs manual patch releases; Nginx is initially pinned but later RPM transactions may upgrade it. No complete pre-install rollback inventory is collected.

The Laravel runtime DB account defaults to SELECT, INSERT, UPDATE and DELETE on the laravel schema only, after initial migrations. Schema migrations and application-specific stored routines/temporary tables may need additional explicit privileges. Do not run `php artisan migrate` against the restricted production account without a deployment plan. For maintenance, take a verified backup, stop Nginx, PHP-FPM, queue services and the scheduler, and block all other writers. From the MySQL root client, temporarily grant the minimum DDL needed by your reviewed migrations (e.g. CREATE, ALTER, INDEX, DROP on `laravel`.*), run the migration as the app user, then revoke these extra DDL grants immediately, including after a failed migration. Confirm `SHOW GRANTS FOR 'laravel'@'127.0.0.1';` before resuming traffic. Prefer a separate dedicated migration identity for mature deployments. Do not grant schema privileges permanently merely to make a deploy easier.

## Automated backup and recovery

### 1. Prepare and verify the backup volume

Prepare a dedicated mounted backup volume at `/backup` (for example, 200 GiB, sized for your retention policy). This release requires it to be separate from `/`, root-owned, not a symlink, and not group/world writable. It records the filesystem UUID to prevent silent backup writes to the primary disk if the mount disappears. Do not format or mount over existing data. Make sure the correct UUID is persistently in `/etc/fstab`; review existing entries rather than blindly adding another one.

```bash
findmnt --mountpoint /backup
findmnt -n -o SOURCE,UUID,FSTYPE,OPTIONS --mountpoint /backup
lsblk -f
df -h / /backup
stat -c '%U %a' /backup
```

Restic is installed from EPEL 10.3, initialized once on `/backup/laravel-restic`, and uses a randomly generated password in `/root/.laravel-restic-password` (0600). Never lose that file: store a secure copy outside this VPS, e.g. an encrypted password manager or secret vault. The installer will not overwrite an existing repo or password; recover the prior repository unless you explicitly intend to discard all test data using the clean reset mode. No secrets are included in this ZIP. The password is not stored in its own Restic repository. `BACKUP_ENABLED=0` skips all backup provisioning; not recommended on PROD.

### 2. Backup contents and schedule

The first online backup is required before the installer prints SUCCESS. The backup timer runs each day at 03:15 Asia/Dhaka (+ up to 5 minutes randomized delay); repository maintenance Sundays at 05:00 (+ delay). Missed persistent timers may run after boot. The backup uses a transaction-consistent InnoDB logical dump (database `laravel`, routines/triggers/events), application account definition/grants for manual recovery, a durable Valkey RDB snapshot (not the live AOF), Laravel application files including `.env`, local uploads, relevant service configurations/TLS keys, RPM inventory and daily aggregate traffic summaries. App logs, framework caches/views, node_modules, .git, raw traffic logs, external media, optional monitoring data and other databases are excluded or not targeted. External symlink targets are not automatically backed up. Restic deduplicates file chunks and encrypts its repository; SQL staging is gzip compressed, so database dedup savings vary. The temporary `/backup/.laravel-v1-stage` directory holds root-only *unencrypted* SQL/RDB until the job ends; deletion is not secure erase. If encryption at rest is required even for temporary data, use provider-supported volume encryption or LUKS on a separately planned volume. Do not edit or copy live MySQL data files for hot backups.

Daily backups do not shut down the website, so MySQL, uploads and Valkey are not a single atomic snapshot. Do not deploy or run DDL during a dump. For a consistent application-wide snapshot, arrange maintenance: stop public writes, queue workers, scheduler and external writers, ensure database/event jobs are idle, then run a backup with MySQL/Valkey still up. Cache-only Valkey contents are intentionally excluded. Restoring queues can replay jobs (payments/messages): reconcile before restarting workers. RDB is point-in-time, not a complete AOF history.

Each backup checks gzip, the Valkey RDB, SHA-256 of staged artifacts, Restic repository metadata and job exit status. Only successful jobs receive the `laravel-stack-v1` tag; a Restic partial/incomplete snapshot may remain tagged `pending-v1` and is excluded from normal recovery/retention. On Sunday the maintenance job retains at least the two newest completed snapshots, up to 14 daily, 4 weekly and 2 monthly according to available snapshots, then prunes unreferenced data and checks a random 10% of stored data. Retention is a policy, not a guaranteed number of days or disk cap. Backup refuses to start with <10 GiB free; the filesystem can still fill during a large backup. Inspect free capacity and repository size; never erase your only usable backup. Jobs are serialized with a maintenance lock. If a previous interrupted job leaves the staging directory, stop the timers, check no process holds the lock and inspect before manually removing only that staging directory. Do not delete the repository or password. A skipped or failed backup needs manual attention; no external notifications are configured.

```bash
sudo systemctl list-timers 'laravel-backup*'
sudo systemctl status laravel-backup.timer laravel-backup-maintenance.timer
sudo systemctl start laravel-backup.service
sudo journalctl -u laravel-backup.service -n 100 --no-pager
sudo laravel-backup --list
sudo laravel-backup --check
sudo systemctl start laravel-backup-maintenance.service
sudo journalctl -u laravel-backup-maintenance.service -n 100 --no-pager
sudo df -h /backup
```

### 3. Off-site copies and retention

The backup volume belongs to the same VPS; it does not protect against provider failure, root compromise or loss of the entire server. Set up an independent encrypted repository on another system/account, preferably append-only or object-lock protected with an independent retention process. Restic supports SFTP, S3-compatible storage and many other backends. Store the remote credentials and second repo password safely; use a tested restricted SSH key/known_hosts or provider-specific authentication. Example manual workflow using SFTP (replace example host and path with your own, install Restic, secure remote storage and create the remote password file first):

```bash
# Run from a root shell; never paste a real password into argv or terminal history.
restic -r sftp:backup-user@backup.example.com:/srv/restic/laravel \
  --password-file /root/.laravel-offsite-password init
# Copy ONLY completed local snapshots; do not initialize again on subsequent runs.
restic -r sftp:backup-user@backup.example.com:/srv/restic/laravel \
  --password-file /root/.laravel-offsite-password copy \
  --from-repo /backup/laravel-restic \
  --from-password-file /root/.laravel-restic-password --tag laravel-stack-v1
restic -r sftp:backup-user@backup.example.com:/srv/restic/laravel \
  --password-file /root/.laravel-offsite-password check
```

Run manual copy after a successful backup, not simultaneously with maintenance. Verify the exact flags with your installed `restic copy --help`. Schedule and monitor your independent destination separately; no off-site account access or external backup is automatically configured. Back up passwords independently. Keep at least one copy inaccessible to the origin's routine credentials. Database binlogs remain on primary storage with 7-day expiration; to obtain a lower RPO than nightly backups, archive them to an independent destination and test PITR, or implement replication/managed backups. This release does not implement PITR. Verify restore, not just list/check; aim for daily backup RPO, actual depends on successful runs. RTO depends on data size and recovery tests.

### 4. Safe restore drill (no overwrite)

Use a separate staging server where possible. The provided `restore.sh` is identical to the installed `laravel-restore` helper. It accepts local or remote repository path, a root-only password file and a new staging destination. It never overwrites live application, configuration or database. On the original host:

```bash
sudo laravel-restore --list
sudo laravel-restore --check
# Full integrity check reads all data; run outside traffic peaks.
sudo laravel-restore --check-all
# Replace SNAPSHOT_ID with an explicit completed hex ID from --list.
sudo laravel-restore --stage SNAPSHOT_ID --target-parent /root
```

Ensure target has enough space. To restore from a separate recovery machine, install compatible Restic (EPEL on AlmaLinux), obtain the repository password safely and run the bundled script directly:

```bash
sudo bash restore.sh --repo /mnt/recovery/laravel-restic \
  --password-file /root/recovered-restic-password --list
sudo bash restore.sh --repo /mnt/recovery/laravel-restic \
  --password-file /root/recovered-restic-password --stage SNAPSHOT_ID \
  --target-parent /root
```

The tool restores to a NEW root-private `laravel-restore.*` tree and runs `restic restore --verify`, SHA-256 and gzip integrity checks. If available, it validates the RDB format using `valkey-check-rdb`. This is not proof the SQL or site works. The tree contains secrets; keep it private. The actual data paths inside the staged tree are `backup/.laravel-v1-stage/database.sql.gz`, `db-account.sql`, `durable.rdb`, `SHA256SUMS`, and `var/www/laravel/`. System configurations are under `etc/`. The staged app's absolute storage symlink may point at the original live path; do not follow it. Review paths before using them.

### 5. Actual disaster recovery (manual, on an isolated replacement host)

Do not extract an archive over `/` or blindly apply old system config. Build a compatible isolated MySQL 8.4/Laravel 13/PHP 8.5/Valkey 9.2 host, disable public ingress, queues, schedulers and outgoing email/payments, and use a fresh empty database. Review the `db-account.sql` (contains authentication hash and grants) and restore/create the application user only in the recovery environment. Use the original application encryption key from `.env`; rotating it without a migration makes encrypted data unreadable. Restore application files using `rsync -a` from the staged `var/www/laravel/` only after reviewing permissions and symlinks; set root ownership for code, app ownership for storage/bootstrap/cache, regenerate framework caches, reapply ACLs/SELinux labels as installer does. Rebuild dependencies if needed. Restore DNS/TLS configuration deliberately, never expose a recovered site prematurely.

Example MySQL recovery on an isolated replacement where database `laravel` does NOT yet exist and event scheduling is OFF (not on the active PROD database). Set STAGE to actual path printed by restore helper. If your fresh installer already made the database, build a separate isolated MySQL instance or have an administrator review and create an empty target; do not drop a live database. Review SQL for definers, external references, procedures, triggers/events first.

```bash
set -o pipefail
STAGE=/root/laravel-restore.REPLACE/backup/.laravel-v1-stage
CNF=/root/.laravel-mysql-root.cnf  # credentials of the NEW recovery instance
mysql --defaults-extra-file="$CNF" -e 'SET GLOBAL event_scheduler=OFF;'
# CREATE without IF NOT EXISTS fails if database already exists; do not proceed in that case.
mysql --defaults-extra-file="$CNF" -e 'CREATE DATABASE laravel CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;' && \
  gzip -dc "$STAGE/database.sql.gz" | mysql --defaults-extra-file="$CNF" laravel
```

Validate row counts, foreign keys, login, listing reads, images and all critical flows. Valkey durable RDB can be loaded into a separate empty isolated Valkey instance of compatible version with `appendonly no` and the copied RDB named `dump.rdb` in its data directory; bind to loopback, configure its own auth, correct permissions and SELinux labels. Keep original AOF directories untouched and do not merge RDB with live AOF. For real cutover, plan a controlled AOF rebuild on the recovered instance and verify sessions/jobs; for many sites it is safer to recreate sessions/cache and replay only explicitly reconciled jobs. Restore pending jobs ONLY after checking idempotency and business effects. Confirm backups/renewals, test the application, then cut over DNS and traffic. Do not auto-apply the staging tree to production. Retain a rollback snapshot. The bundled recovery script performs no destructive live DB/Valkey restore.

### 6. Backup caveats before uninstallation

The uninstaller independently creates a private **unencrypted** cold archive before removal. Unlike regular Restic snapshots, it may be large (raw MySQL, Valkey and other files). Default destination `/backup` must be mounted with matching UUID; check capacity and select another secure mounted disk via `--backup-dir` if needed. It preserves the encrypted repository and password even with `--purge-data`, and keeps Restic installed. A cold archive contains secrets (including a copy of the repo key where present); keep it root-only, encrypt before transferring. The archive integrity check is not a tested restore. The backup and restore tools are also shipped in this bundle so they remain accessible after uninstall. Take an independent provider snapshot before destructive operations.

## Uninstall v1.2.7 — read this entire section before removal

The bundled `uninstall.sh` is for a dedicated v1 server, not a shared host or another version. It requires root, AlmaLinux 10, a booted systemd host and a trusted installer state directory. Its default mode is read-only. It stops and disables services before creating the cold backup, so an actual uninstall causes downtime even if data will be kept. A failed backup or aborted DNF transaction can leave services stopped. Take a VPS snapshot and plan a maintenance window first. Do not run the installer and uninstaller simultaneously.

### A. Preview (no changes)

```bash
sudo bash uninstall.sh --dry-run
```

Review detected modules, services, RPMs, paths, and destination. To preview full removal, include the same flags you would use to apply it, without `--uninstall`:

```bash
sudo bash uninstall.sh --dry-run \
  --purge-data --remove-shared-tools --purge-certificate
```

### B. Data-preserving removal (recommended when keeping your site data)

```bash
sudo bash uninstall.sh --uninstall
```

The script stops services/timers, creates and checks a private backup, removes selected packages and custom components, and preserves application files, MySQL/Valkey data, reports, credentials and the installer state from explicit data deletion. Package uninstall hooks may still affect package-owned paths; use the verified archive if necessary. The site will no longer be operational. Retained state/data will prevent the fresh-host installer from running again; this is not a reinstall or pause command. Keep shared tools and the certificate unless explicitly selecting their removal.

### C. Full removal (destructive)

**WARNING:** The following command removes local site data, database files, uploads inside the application, Valkey data, traffic/monitoring data, dedicated accounts, shared tools and the installed domain's local certificate. The checked backup remains. Do not use if other applications depend on these resources. Verify an independent backup first. Do not add `--yes` unless you have reviewed the actual DNF transaction and intentionally want to suppress confirmation.

```bash
sudo bash uninstall.sh --uninstall \
  --purge-data --remove-shared-tools --purge-certificate
```

If you only want to delete the application data but retain shared tools and the certificate, omit `--remove-shared-tools` and `--purge-certificate`. Certificate removal uses Certbot for the exact domain stored in installer state; it does not revoke the certificate or remove external Cloudflare settings. `--purge-certificate` requires `--purge-data`.

### C2. Disposable-server clean reset (no backups retained)

Use this only when the entire dedicated test application and all selected local backups can be permanently discarded. It is **not** the normal uninstall or a secure disk erase. It preserves the OS, SSH, SELinux enforcement, firewalld, `/backup` filesystem and unrelated files. It does not restore original OS settings or revoke external certificates or DNS tokens.

```bash
sudo bash uninstall.sh --dry-run --clean-reset
sudo bash uninstall.sh --uninstall --clean-reset
```

Review the exact paths in the preview. At execution, type `DELETE LARAVEL DATA AND BACKUPS` and review the DNF removal prompt. `--yes` skips only the DNF prompt, not the destructive confirmation. The reset implies data purge, shared tool removal, recorded certificate deletion and partial-state support; removes Restic on this dedicated host, the recognized old uninstall archives, installer recovery archives, Restic repository/staging and its password; creates no new cold archive. The trusted v1 ownership marker is required. Existing certificate lineage must be manageable by Certbot; orphan files require manual review. A separate mounted `/backup` with the recorded filesystem UUID is required. If no UUID was recorded (early failed install or backups disabled), first verify `findmnt -n -o UUID --mountpoint /backup` and explicitly supply `--backup-uuid UUID` to both commands. It cannot override a recorded UUID mismatch. Backups stored elsewhere and manually created copies are not selected.

After the reset, preflight runs automatically. Continue with `bash install.sh` only when it reports no blockers; review DNS, SSH, provider firewall and CI separately. If the reset fails, inspect its reported phase; do not force deletion or fabricate state. If the state was already removed, use `bash preflight.sh --check` instead of repeating the reset. A pristine OS requires a snapshot restore or OS reinstall.

### D. Failed/partial installation

If installation created its trusted state directory but never wrote a completion marker, first inspect the install log and preview:

```bash
sudo bash uninstall.sh --dry-run --allow-partial
```

Then, only if the detected items belong to your failed v1 install:

```bash
sudo bash uninstall.sh --uninstall --allow-partial
```

Add `--purge-data --remove-shared-tools` only if you intend to delete the corresponding data and tools. Certificate deletion is unavailable without a valid recorded domain. If the state directory was never created, the uninstaller refuses to guess ownership. Restore your snapshot or perform a reviewed manual cleanup. Do not manufacture a completion marker to bypass its safety checks.

### E. Choose a backup destination

Use an existing, root-owned directory outside all removal targets, not group/world writable, not a symlink, with sufficient free space. An independent disk is preferred. For example, after mounting a backup volume and securely preparing `/mnt/backup`:

```bash
sudo df -h /mnt/backup
sudo bash uninstall.sh --dry-run --backup-dir /mnt/backup
sudo bash uninstall.sh --uninstall --backup-dir /mnt/backup
```

The default backup parent is `/backup` (mount checked), not `/root`. Each run creates a unique `laravel-uninstall-<UTC timestamp>.<random>` directory (mode 0700) containing `laravel.tar.gz`, `SHA256SUMS`, an archive manifest and recorded package/service/firewall information. The script checks gzip integrity, lists archive entries and validates the SHA-256 before destructive removal. That checks the archive's integrity, not a successful restore. Archives contain unencrypted database content, `.env`, passwords, logs and possibly certificate keys. Restrict access, encrypt before off-site transfer and follow privacy rules.

Use the exact backup directory printed by the script:

```bash
# Replace the example path with the actual directory from the uninstall output.
sudo bash -c 'cd "$1" && sha256sum -c SHA256SUMS && gzip -t laravel.tar.gz' \
  _ /backup/laravel-uninstall-REPLACE-WITH-ACTUAL-NAME
```

To inspect archive paths without restoring, use `sudo tar -tzf /actual/backup/directory/laravel.tar.gz`. For recovery, restore only into an isolated staging location first. Match MySQL and other data formats, preserve owners, ACLs, extended attributes and SELinux contexts, and test database startup with a compatible MySQL build. Do not extract the entire archive over `/` on a live or shared machine. The cold archive does not include an OS image or automatically restore external media, DNS or provider settings. Use the bundled restore helper for Restic backups; cold tar archives still require manual staged recovery.

### Uninstaller option reference

| Flag | Effect |
|---|---|
| `--dry-run` | Read-only plan; default when no `--uninstall` is specified. |
| `--uninstall` | Execute stop, backup and removal. Cannot combine with `--dry-run`. |
| `--purge-data` | Delete local application/data and dedicated accounts only after backup; use with `--uninstall` to apply. |
| `--remove-shared-tools` | Also remove Node.js/npm, Composer, GoAccess, Certbot and its DNS plugin. |
| `--purge-certificate` | Delete the recorded local Certbot lineage and copied token; requires `--purge-data`. |
| `--allow-partial` | Permit trusted state without completion marker. |
| `--backup-dir DIR` | Existing secure absolute destination directory (default `/backup`, mounted). |
| `--clean-reset` | Explicit disposable-host reset, no new archive, delete known local backups. Requires typed confirmation. |
| `--backup-uuid UUID` | Supply verified backup filesystem identity only for clean reset when no recorded UUID exists. |
| `--yes` | Skip DNF confirmation; does not remove the other safety checks. |
| `-h`, `--help` | Print usage. |

### What is not rolled back

SSH, firewalld, SELinux enforcement and the OS are preserved. The custom origin nftables guard is removed when detected, but existing firewalld rules (including web ingress rules), network configuration, broad SELinux booleans, OS updates, repository/module changes and some dependency packages can remain. Live sysctl values may persist until reboot. Vendor system accounts may remain. Review provider firewall and SSH access before any manual network changes. Disable/repoint DNS and CDN settings, revoke unused scoped DNS tokens and handle any retained certificate renewal manually. The script does not delete your original external credentials file. V1 records a version marker but not a complete pre-install inventory, so exact rollback is not possible. Restore a pre-install provider snapshot or reinstall the OS for a guaranteed clean starting point, after verifying backups.

## Troubleshooting and verification

### AlmaLinux 10.3 MySQL RPM conflict (v1.2.0)

When DNF aborts at the transaction test with `mysql8.4*` versus `mysql-community-*` file conflicts, v1.2.1 and later exclude the native AppStream MySQL family and retain the signed official 8.4 LTS packages and `mysql-selinux`. The targeted AppStream exclusion is persistent, including for subsequent DNF updates. Other AppStream packages remain available. Review the exclusion manually if changing database vendors; the uninstaller does not revert repository policies.

If and only if the earlier installation stopped at the exact known v1.2.0 line-375 RPM transaction-test failure, use the new release checkout and run:

```bash
sudo bash tools/retry-rpm-conflict.sh --check
# Only after the check passes and you have a provider snapshot:
sudo bash tools/retry-rpm-conflict.sh --archive-state
sudo bash install.sh
```

The helper archives the incomplete marker and copies the failed log into a private directory in `/var/lib`; it refuses a completed/later-stage installation, installed application packages, existing application paths, unknown state, or any other failure. It never removes RPMs or database files. Enter the domain and TLS email again (the old preparation settings were consumed when app provisioning started). If it refuses, do not force it: inspect the actual state or restore the pre-install snapshot. Do not use `rpm --replacefiles`, `--nodeps`, or disable signature/SELinux checks.


| Symptom | First checks |
|---|---|
| Installer refuses existing files or packages | Read `/var/log/laravel-install.log` if present and inspect installer state. Use a fresh VPS or restore a snapshot; do not bypass checks. |
| Wrong AlmaLinux version or insufficient memory/disk | `cat /etc/os-release`, `free -h`, `df -h /var`; use a supported host or disable optional modules. |
| Package/URL unavailable | Check vendor repo availability, current signing keys and security advisories. This bundle retains existing pins. Never disable signature or integrity checks to force installation. |
| SELinux reboot/resume | Reconnect after reboot, run `bash preflight.sh --resume` for prepare-only or `bash install.sh --resume` for full installation; inspect `getenforce`, `sestatus` and audit records if blocked. Do not bypass enforcement. |
| PHP missing during pre-install lint | `python3 tests/validate_embedded.py --allow-missing-php`; strict lint runs automatically once PHP is installed. |
| HTTP-01 validation fails | Confirm public DNS A/AAAA, TCP 80/443 provider access and ACME route; never bypass TLS or blindly rerun after partial provisioning. |
| Nginx 502/503 | `sudo nginx -t`, `sudo systemctl status php-fpm`, `sudo journalctl -u php-fpm -n 100 --no-pager`; inspect app logs and SELinux denials. |
| Cloudflare 521/522/525/526 | Verify proxied DNS, origin listeners, cert validity, firewall/Cloudflare ranges, AOP configuration and Full (strict) mode. |
| Certificate renewal fails | `sudo certbot renew --dry-run`; verify DNS token scope, renewal timer, DNS and network reachability without exposing the token. |
| Traffic reports stale or incomplete | `sudo journalctl -u laravel-traffic-report.service -n 100 --no-pager`; check timer, disk, log sizes, sample flags and resource ceilings. |
| Unexpected 429s | Check client IP restoration, actual logs and dry-run/enforcement policy. Adjust for shared networks and route usage. |
| Optional monitoring crashes | Inspect `systemd-cgtop`, service logs, `MemoryPeak`, query load and disk retention; increase headroom or move monitoring elsewhere. |
| Uninstall stops midway | Preserve backup directory, inspect error and service status, and review remaining packages/paths. Do not assume the site is running or the backup is complete. Use verified backups/snapshot for recovery. |

## Bundle verification and limitations

See [TESTING.md](TESTING.md) for inherited and release-specific validation and known limitations. Verify [SHA256SUMS](SHA256SUMS) before using the bundle. No live installation, end-to-end backup with real MySQL/Valkey/Restic, restore drill, network enforcement or website capacity benchmark is claimed. The ZIP contains no credentials, site data, repository password or real backups. Use on a fresh dedicated server only. Take a provider snapshot first and retain emergency console access. This release is not an upgrade for the previous private installer or any existing Laravel server. Names, state markers, backup tags and paths have changed. Use the matching original tools to recover legacy data, then migrate through a validated backup on a fresh staging host. Never run this installer or uninstaller over a legacy deployment.


## Repository maintenance and update reports

v1.2.7 retains GitHub Actions workflows for Bash syntax, embedded code validation, ShellCheck, AlmaLinux 10.3 CLI smoke tests, Gitleaks and a weekly upstream version report. These are repository automation, not additional services on the Laravel host. ShellCheck errors block CI; warnings are advisory until reviewed and addressed. GitHub-hosted CI does not perform a privileged server installation. Gitleaks scans the fetched history and checkout with findings redacted; no credentials or report artifacts are intentionally published. The checkout action is pinned to a commit, while the AlmaLinux and Gitleaks containers are version-tagged, not digest-pinned. See [TESTING.md](TESTING.md) for execution status and limitations.

```bash
bash check-updates.sh
bash check-updates.sh --json
bash install.sh --check-updates
```

The report checks the selected upstream version branches without installing or updating anything. GitHub API unavailability, rate limits or an unpublished project release are reported as incomplete (exit 2). A newer tag is a candidate only, not proof of vendor RPM availability or a security audit. To check what is actually installed on a running host, use package and application version commands in the operational guide. Do not rerun `install.sh` to upgrade an existing installation.

Review [release and GitHub security setup](docs/RELEASE.md) and [disposable-VM integration testing](docs/INTEGRATION.md). Enable repository protections and publish release tags yourself. For reviewed source changes, including Dependabot workflow updates, regenerate and verify the manifest with `python3 tools/checksums.py` and `python3 tools/checksums.py --check`.

The v1 state marker, service namespace and backup tags are unchanged from v1.0.0. Existing deployments are not automatically migrated; keep their reviewed original tools unless you validate a compatible maintenance change on staging.

## Contributing, security and licensing

- Report reproducible, non-sensitive bugs at [GitHub Issues](https://github.com/masharif46/Laravel-Production-Stack/issues). Include the version, OS, sanitized command output and steps to reproduce. Do not attach credentials, customer data, private access logs or backup archives.
- Review [CONTRIBUTING.md](CONTRIBUTING.md) before submitting changes. Review [SECURITY.md](SECURITY.md) for the private vulnerability reporting procedure rather than publicly disclosing exploitable details.
- See [CHANGELOG.md](CHANGELOG.md) and [Releases](https://github.com/masharif46/Laravel-Production-Stack/releases) for version information. Update `SHA256SUMS` when release files change.
- **License:** [MIT](LICENSE) for the project source and documentation, subject to the copyright-holder's authority to license them. Third-party software retains its respective licenses.

### Node.js 26 runtime

Fresh installations use the official Node.js v26.15.0 archive with architecture-specific pinned SHA-256 from the upstream release announcement, not the distro Node 22 RPM. Before extracting the verified archive, the installer installs AlmaLinux `libatomic`, `libgcc` and `libstdc++` RPMs. It checks dynamic linking and runs Node/npm before publishing the managed links. These shared libraries are retained by clean reset. The dedicated `/opt/laravel-node` directory and managed links in `/usr/local/bin` are removed by `--remove-shared-tools` or `--clean-reset`. Node is used for frontend builds; review new security patches and refresh the pinned version and digests manually. Historical checkpoint recovery retains its original Node runtime. PHP remains on the tested 8.5 branch; moving to 8.6 requires extension and application compatibility testing.
