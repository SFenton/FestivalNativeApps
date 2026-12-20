# Card Background Opacity (`fst.settings.card-background-opacity`): spec

> **What:** the native UIKit App Settings control for card opacity, its state transitions and accessibility. **Read when:** changing the card opacity or its propagation. Platform notes: [ios.md](ios.md).

Source: native-only addition; the web App Settings anchor is `FortniteFestivalWeb/src/pages/settings/SettingsPage.tsx:560` (after Show Instrument Icons), which has no equivalent opacity slider. The shared material is [surface-materials](../../patterns/surface-materials.md) R4/R11.

## Rules

1. The preference is `fst.settings.cardBackgroundOpacity`: a normalized `Double` in `0...1`, default `0` (the platform's current minimum); `1` means the solid `cardBackground` and `borderSubtle`.
2. The native slider follows Show Instrument Icons and precedes Enable Independent Song Row Visual Order. It reads title → subtitle → slider; the current value is the slider's accessible value, not a second interactive target. Endpoint captions are decorative.
3. Tracking previews mounted cards without writing `UserDefaults`, invalidating card layout, adding masks or blur, or changing view/layer alpha. Release commits only a changed value; a non-tracking assistive adjustment commits immediately. Reset and external settings changes discard any preview.
4. System Reduce Transparency and in-app Reduce Transparency or Increase Contrast disable the slider at `Opaque` and explain the override. System Increase Contrast alone keeps it enabled and strengthens the translucent tint floor.
5. Use native `UISlider`, a 44 pt target, and a vertical title/value stack at accessibility text sizes. The title and subtitle wrap; captions remain hidden from accessibility.

## States

| State | Acceptance |
|---|---|
| default | `0`, `Default`; platform minimum tint |
| preview | In-memory update; no general settings broadcast or defaults write |
| committed | Release or assistive change persists; `50%` at `0.5` |
| opaque | `1`, `Opaque`; solid card and subtle rim |
| relaunch-persisted | Stored value survives reopening |
| reset | Reset App Settings or visual launch reset restores `0` and `Default` |
| system-reduce-transparency / app-reduce-transparency / app-increase-contrast | Disabled, `Opaque, managed by accessibility settings`; opaque card |
| system-increase-contrast | Enabled; translucent alpha at least `0.88` |
| largest-text | Header stacks, labels wrap, target remains at least 44 pt |
