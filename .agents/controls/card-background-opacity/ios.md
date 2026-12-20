# Card Background Opacity — iPhone notes

> **What:** UIKit's App Settings slider and its native accessibility behavior. **Read when:** changing the control or its mounted-card preview. Spec: [spec.md](spec.md).

## Rules

1. `UKSettingsCardOpacityBlock` uses the system `UISlider` and the existing `UKSettingsSection` responsive layout; its title/value stacks at accessibility sizes and subtitle uses `UKFont.swiftUILeading`. The shared UIKit layout also serves iPad and Duo.
2. The HIG Sliders (`sliders.md`) and Typography (`typography.md`) guidance used for the neighboring leeway slider applies: native slider direction and a 44 pt target; test legibility and stack text when Dynamic Type needs it. The installed `apple-hig` helper is unavailable on this host; the existing routed clauses are recorded in [Settings](../../pages/settings/ios.md).
3. `UKCardOpacity` posts only `liveDidChange` for previews; `UKCardView` updates its tint colour and rim only. `UKSettings.didChange` clears previews on external changes. `SettingsRegistry` and `FestivalLaunchResets` own the reset paths.
4. The native card remains opaque under the accessibility overrides; system Increase Contrast is an alpha floor, not an override. The slider's active track is blue normally and white under either Increase Contrast setting.
5. `UKControlScrollView` still scrolls from ordinary controls but does not cancel a touch on a native slider or its descendants, so tracking a thumb previews without the parent taking the gesture.
