# Skills router

> **What:** repeatable step-by-step procedures, stored as agent skills (`<name>/SKILL.md` with `name`/`description` frontmatter, so Copilot CLI loads them on demand from `.agents/skills`). **Read when:** doing one of these tasks; follow the steps rather than re-deriving them.

| Skill | Use for |
|---|---|
| [fix-reported-issue](fix-reported-issue/SKILL.md) | Any tracker issue: intent → precedent → reproduce → fix the pattern → sweep → test → docs → report |
| [consistency-sweep](consistency-sweep/SKILL.md) | Finding every place a behavior lives (all platforms + web) and the canonical one |
| [design-decision](design-decision/SKILL.md) | Making a design call knowingly: options, evidence, choice, documented rationale (owner may override with `/choose`) |
| [web-parity-check](web-parity-check/SKILL.md) | Reading the web as the behavior reference: states, constants, copy, timings |
| [port-page](port-page/SKILL.md) | Bringing a web route to a native platform |
| [add-control](add-control/SKILL.md) | Adding or porting a control with states and test IDs |
| [add-endpoint](add-endpoint/SKILL.md) | Adding a keyless service read to the Apple client |
| [appkit-architecture](appkit-architecture/SKILL.md) | Native Mac renderer, shell and feature seams, lifecycle, performance and fixture-backed verification; pinned HIG and source rights |
| [appkit-design](appkit-design/SKILL.md) | Native Mac windows, sidebar, toolbar, menus, split, controls and AppKit accessibility |
| [uikit-architecture](uikit-architecture/SKILL.md) | Native iPhone/iPadOS/Duo shell, route adapters, mobile lifecycle, reuse and fixture-backed verification |
| [uikit-design](uikit-design/SKILL.md) | Native mobile layout, system chrome, focus, accessibility and Duo adaptations |
| [screenshot-compare](screenshot-compare/SKILL.md) | Visual smoke check of a native screen against the web app |
| [tandem-delegation](tandem-delegation/SKILL.md) | Operator-requested four-phase design, cross-review, implementation and validation |
| [deploy-app](deploy-app/SKILL.md) | Resolve, preview and execute a policy-checked local app install |
| [pr-app](pr-app/SKILL.md) | Prepare the product app pull request |
| [pr-service](pr-service/SKILL.md) | Prepare the service pull request from an owned worktree |
| [pr-code](pr-code/SKILL.md) | Coordinate idempotent multi-repository pull requests |

TODO(orchestrator): add `add-route` once the `AppRoute` / `AppRouteDestination` seam workflow is settled.
