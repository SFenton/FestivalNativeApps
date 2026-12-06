# Songs Sort — iPad notes

> **What:** iPad-specific Sort findings. **Read when:** the iPadOS phase or changing the Sort sheet. Spec: [spec.md](spec.md).

- Centered sheet; Reset starts partly below the visible Form: tests scroll the Form until Reset is above the pinned footer.
- The full R4 mode list and `UKSortDirectionControl` are shared with iPhone; the extra seven instrument rows make the sheet scroll. VoiceOver order and selected states remain Mode → Direction arrows → Reset.
- Full `.all` audit reports unnamed "Potentially inaccessible text" (open).
- Grouped Shop headers report full-window accessibility frames although they render in the detail pane: measure contrast at the search field's detail-pane X; VoiceOver focus rectangles remain unverified.
