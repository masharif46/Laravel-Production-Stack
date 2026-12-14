# Integration and screenshot checklist

The GitHub `CI` workflow has three jobs: Bash/embedded code/checksums and ShellCheck, a non-privileged AlmaLinux 10.3 container CLI smoke test, and Gitleaks scanning of the checkout and fetched Git history. The container does not run systemd, configure SELinux, change the firewall or install the stack. It is not a full AlmaLinux integration test.

## Full installation test (disposable VM only)

Prepare a NEW isolated AlmaLinux 10.3 VM with systemd, SELinux enforcing, at least 8 GB nominal RAM, at least two vCPUs, sufficient root storage, a separate persistent `/backup` filesystem with a UUID and 20 GiB free, outbound package access, and provider firewall blocking public inbound web traffic. Use a snapshot and emergency management console. Do not use actual customer data, production Cloudflare tokens, shared databases, or a public-facing HTTP origin. Read the installer before proceeding. The test uses a reserved `.test` hostname and explicit HTTP-only configuration.

```bash
sudo env LPS_DISPOSABLE_VM=YES bash tests/vm-integration.sh --run
```

It installs the stack, checks the local `/up` response and blocked `.env` request, verifies systemd services and configurations, runs an additional encrypted backup, checks the Restic repository including its data, stages a completed snapshot on `/backup`, and previews the matching uninstaller. It leaves the installed VM and staged data in place. Review any failures, retain sanitized diagnostics, then revert or destroy the disposable VM. No full SQL/RDB import, destructive uninstall or actual production TLS/AOP test is automated. Exercise these separately in an isolated recovery environment before launch. A full restore and uninstall test remains a separate required operator action.

## Test the new preparation paths separately

The full integration runner above intentionally starts from enforcing SELinux. On additional **disposable** VMs, exercise these v1.2.2 preparation scenarios with provider console access and a fresh snapshot for each:

- Already enforcing + Firewalld active: no unnecessary SELinux reboot, SSH policy preserved, Cockpit inactive, no new web openings in HTTP-only tests.
- Permissive: forced relabel, reboot, `bash install.sh --resume`, enforcing after labels and audit review.
- Disabled (`selinux=0`): permissive boot, resume, forced relabel and resume, enforcing only when verified. Try a resume before reboot to ensure no premature app installation.
- Custom SSH port, source-restricted active firewall, inactive firewall with SSH assigned to a different zone, and existing independent nftables service. Verify no loss of SSH or unrelated firewall rules; ambiguous/conflicting cases must halt safely.
- Configured but unmounted backup filesystem, missing fstab entry, non-empty unmounted backup directory, and wrong filesystem mounted. The last three must halt rather than write to the root disk or format storage.
- Direct publicly resolvable DNS and real HTTP-01 certificate/renewal on a separate test hostname without Cloudflare credentials. Test incorrect A/AAAA, blocked provider port 80, and public HTTPS reachability from an independent machine.

Use `DOMAIN=lps-integration.test ALLOW_HTTP_TEST=1` on isolated no-TLS VMs; keep provider ingress blocked. Also test `bash preflight.sh --check` before and after preparation, verify no changes in check mode, then use `bash preflight.sh --prepare` and `bash preflight.sh --resume` across reboots. Confirm there are no application packages or state until `bash install.sh --resume` is invoked. For one-command installation reboots, reconnect and use `bash install.sh --resume` rather than rerunning the integration wrapper. These scenarios are an operator test plan, not claims of executed VM tests.

## Optional screenshots for GitHub

Capture actual screens from the disposable staging VM only, after successful tests. Do not use illustrative images as test evidence. Suggested screenshots:

- Installation completion (remove domain, public IP and credentials).
- Laravel welcome/health page over the intended HTTPS configuration in a separate TLS-enabled staging deployment.
- GoAccess traffic summary with synthetic test requests and anonymized IPs.
- Redacted `systemctl status` output for the services and backup timer.
- Restic snapshot list and successful verification (no paths/usernames or private identifiers).
- GitHub Actions CI results.

Add reviewed screenshots to `docs/screenshots/`, link them in README and avoid customer logs or visible access tokens. Screenshots have not been captured in this release because no live VM or GitHub workflow run is available here. Images added separately later are not part of the source checksum manifest; review them before publishing.
