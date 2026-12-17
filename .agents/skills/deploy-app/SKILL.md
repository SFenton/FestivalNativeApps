---
name: deploy-app
description: Resolve an allowlisted local app target, validate its policy, preview the complete deployment plan, and perform local install or launch through deploy_app.py.
---

# Skill: deploy app

> **What:** the safe local build/install/launch wrapper. **Read when:** the operator asks to put an app on a host, simulator or connected device.

## Target phrases

| Operator phrase | Target |
|---|---|
| "my Duo" or "my folding phone" | `duo-device` |
| "my phone" or "18 Pro" | `iphone18pro` |
| "Duo simulator" | `duo` |
| "Mac" or "desktop" | `mac` |

## Procedure

1. Resolve without mutation:

```bash
python3 tools/deploy_app.py list --json
```

2. Preview the exact target and review policy, artifact, locks and steps:

```bash
python3 tools/deploy_app.py deploy <target> --dry-run --json
```

3. Execute only the reviewed plan:

```bash
python3 tools/deploy_app.py deploy <target> --json
```

4. A device-locked result has exit `6`, installed `true` and launched `false`. Unlock it, then recover without rebuilding:

```bash
python3 tools/deploy_app.py deploy <target> --no-build --json
```

## Boundaries

- This skill is for operator-approved local installation only. It never signs, submits, distributes or publishes a release.
- Physical identifiers and simulator IDs are closed allowlists. Never bypass a refusal with manual provisioning, an arbitrary ID or an alternate launcher.
- Apple commands run with the pinned developer directory and existing build/device locks. Simulator installs retain the product-wide one-device rule.
- Do not pass privileged service keys or selected-profile headers through `--env`. Public HTTPS is the default; loopback overrides are Debug-only on supported virtual or host launches.
- `--dry-run` still performs read-only readiness probes unless `--no-probe`; it executes no build, install or launch.
