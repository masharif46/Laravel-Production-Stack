# Changelog

## [1.0.0] - 2026-12-14

Initial versioned release of Laravel Production Stack, adapted from the earlier private V4 deployment bundle.

- Fresh AlmaLinux 10.3 provisioning for Nginx, PHP 8.5, MySQL 8.4 LTS, Valkey 9.2 and Laravel 13.
- Hardware-aware resource sizing, traffic-first GoAccess and bot analytics, optional resource-limited monitoring.
- Standard Cloudflare CDN/WAF origin protection, Let's Encrypt, SELinux, rate-limit and Turnstile integration scaffolding.
- Encrypted Restic backups, staged recovery, and data-preserving or explicitly destructive uninstall modes.
- Unified `laravel-*` service, configuration, reporting and CLI namespace; application and database name `laravel`.
- Version marker, backup tags, README, and checksum manifest updated to match the renamed scripts. Legacy installation guard added.

This is not an upgrade for an existing host or a new upstream security audit. See TESTING.md and README.md before deployment.
