# Integration and screenshot checklist

The GitHub `CI` workflow has three jobs: Bash/embedded code/checksums and ShellCheck, a non-privileged AlmaLinux 10.3 container CLI smoke test, and Gitleaks scanning of the checkout and fetched Git history. The container does not run systemd, configure SELinux, change the firewall or install the stack. It is not a full AlmaLinux integration test.

## Full installation test (disposable VM only)

Prepare a NEW isolated AlmaLinux 10.3 VM with systemd, SELinux enforcing, at least 8 GB nominal RAM, at least two vCPUs, sufficient root storage, a separate persistent `/backup` filesystem with a UUID and 20 GiB free, outbound package access, and provider firewall blocking public inbound web traffic. Use a snapshot and emergency management console. Do not use actual customer data, production Cloudflare tokens, shared databases, or a public-facing HTTP origin. Read the installer before proceeding. The test uses a reserved `.test` hostname and explicit HTTP-only configuration.

```bash
sudo env LPS_DISPOSABLE_VM=YES bash tests/vm-integration.sh --run
```

It installs the stack, checks the local `/up` response and blocked `.env` request, verifies systemd services and configurations, runs an additional encrypted backup, checks the Restic repository including its data, stages a completed snapshot on `/backup`, and previews the matching uninstaller. It leaves the installed VM and staged data in place. Review any failures, retain sanitized diagnostics, then revert or destroy the disposable VM. No full SQL/RDB import, destructive uninstall or actual production TLS/AOP test is automated. Exercise these separately in an isolated recovery environment before launch. A full restore and uninstall test remains a separate required operator action.

## Optional screenshots for GitHub

Capture actual screens from the disposable staging VM only, after successful tests. Do not use illustrative images as test evidence. Suggested screenshots:

- Installation completion (remove domain, public IP and credentials).
- Laravel welcome/health page over the intended HTTPS configuration in a separate TLS-enabled staging deployment.
- GoAccess traffic summary with synthetic test requests and anonymized IPs.
- Redacted `systemctl status` output for the services and backup timer.
- Restic snapshot list and successful verification (no paths/usernames or private identifiers).
- GitHub Actions CI results.

Add reviewed screenshots to `docs/screenshots/`, link them in README and avoid customer logs or visible access tokens. Screenshots have not been captured in this release because no live VM or GitHub workflow run is available here. Images added separately later are not part of the source checksum manifest; review them before publishing.
