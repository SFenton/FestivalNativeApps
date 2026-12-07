# Band detail — iPadOS notes

> **What:** iPadOS layout for `/bands/:bandId`. **Read when:** changing Band Detail on iPadOS. Behavior: [spec.md](spec.md); shared Apple policy: [iOS notes](ios.md).

- **Landscape:** adopt the [iOS Layout decision](ios.md) through `UKProfileScrollViewController.setProfileBody`: Members | Band Summary, Band Statistics | Rank History, Five Best | Five Worst in row-major web order.
- **Portrait and text scaling:** use one column in web order. Stage Manager and Split View windows follow `WideColumns.count(layout:size:subPage:)`; a failed Rank History fit stacks every card, including at a regular width.
- The shared scaffold preserves card identity and the visible-card scroll anchor on window resize. The pushed title, Quick Links and Rank By are unchanged.
