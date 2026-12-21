# Docs tooling

> **What:** deterministic checks for the `.agents` structure. **Read when:** a docs check fails, or you add a contract page/control and need its stub and index row.

| Command | Does |
|---|---|
| `python3 .agents/_tools/check_docs.py` | Checks routers, links, contract coverage, platform mixing, headers, skill names and descriptions, generated tables, unique pattern rule numbers; exit 1 on errors |
| `python3 .agents/_tools/check_docs.py --fix` | Scaffolds missing `spec.md` stubs from `contracts/*.json`, regenerates the `pages/` and `controls/` tables, then checks; conflicting pattern rules still fail and require an authoritative manual merge |
| `python3 -m unittest discover -s .agents/_tools` | Self-tests for the checker |

Skill descriptions are single-line YAML strings. Quote a description containing `: ` or ending with a colon so skill discovery doesn't parse it as a mapping.

Rules it enforces: [workflow/docs-conventions.md](../workflow/docs-conventions.md). Source: `check_docs.py` (stdlib only).
