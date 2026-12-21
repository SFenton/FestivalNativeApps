# home-redirect (`/`) — spec

> **What:** the root and unknown-route redirect to Songs. **Read when:** changing startup, deep links or navigation history on any platform.

## Rules

1. **R1. Guard `none`.** The root and unmatched routes render `RedirectToSongs`; it returns a `replace` navigation to `Routes.songs`, not a push. There is no page content, input, network call or separate accessibility stop for this route. The destination owns loading and initial focus. Source: `FortniteFestivalWeb/src/App.tsx:47-61,135`; `FortniteFestivalWeb/src/components/page/RouteGuards.tsx:1-7`.
2. **R2. Preserve navigation ownership.** The native root opens Songs; an invalid or unknown web deep link has the same replacement semantics and must not leave an extra Back entry. The shell may show startup chrome, but it is not a second home screen. Reading order: no stop for the redirect itself; focus moves to Songs. The native route is still subject to [app-navigation](../../controls/app-navigation/spec.md); there is no independent test ID in the contract.
3. **R3. Pinned delta.** The redirect and route guard are unchanged from `47090ef1`; `c9e5fba` adds a dedicated Settings privacy route and startup entrance, and assigns navigation ownership to the page route (`FortniteFestivalWeb/src/App.tsx:130-135,368,456-459,790-807,1005-1019`). None changes the root destination or replacement behavior.

## Test matrix

Root launch, unknown path, deep-link history/Back, and destination focus: Songs is the only content route. This spec is not platform certification.
