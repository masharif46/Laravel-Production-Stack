# Security policy

## Scope

Laravel Production Stack v1.2.7 installs and configures root-level services on a dedicated AlmaLinux host. Review every script and deploy to an isolated staging VPS before production. No live production verification or ongoing maintenance commitment is implied by this release. Review upstream security advisories and patch installed dependencies regularly, especially source-built Valkey.

## Reporting vulnerabilities

Use the repository's private vulnerability reporting feature if its owner has enabled it. Otherwise, contact the repository owner privately and request a secure reporting channel. Do not disclose credentials, private keys, actual customer data, or exploitable details in public issues. Include affected release, relevant configuration, sanitized reproduction steps and possible mitigation. The repository owner should configure private reporting and publish contact instructions before accepting public contributions.

## Safe operation

- Keep real `.env` files, API tokens, database dumps, TLS keys, and repository passwords out of Git. The ignore file is a convenience, not a guarantee. Review staged files before every commit.
- Use direct HTTPS or, if opting into DNS-01, a scoped Cloudflare DNS API token; protect SSH with verified keys and restricted management access, and keep SELinux enforcing.
- Never expose MySQL, Valkey, private reports or monitoring services to the public internet.
- Preserve durable database settings. Verify backup recovery and keep encrypted, independent off-site copies. Backup staging and cold uninstall archives contain plaintext data; protect them separately.
- Avoid piping remote code directly to a privileged shell. Download, inspect and verify checksums before running. Checksums are not signed provenance.

See README.md for full configuration and deployment limitations.

## Repository checks

CI scans with Gitleaks and runs Bash/embedded syntax checks. ShellCheck errors block CI; warnings remain advisory. Enable GitHub Secret Protection/push protection and Dependabot separately where available. These checks do not establish absence of vulnerabilities. If a secret is discovered, revoke or rotate it immediately; deleting it from Git alone is not enough. Review [release setup](docs/RELEASE.md).

The explicit `--clean-reset` uninstall mode permanently discards selected local data and backups without creating a new archive. Use only for disposable dedicated hosts after reviewing the read-only plan. It requires the full deletion phrase even with `--yes` and refuses mismatched backup UUIDs, unsafe targets and missing trusted state. It is not secure disk erasure or OS rollback.
