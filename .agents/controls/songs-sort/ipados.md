# Songs Sort — iPad notes

> **What:** iPad-specific Sort findings. **Read when:** the iPadOS phase or changing the Sort sheet. Spec: [spec.md](spec.md).

- Centered sheet; Reset starts partly below the visible Form: tests scroll the Form until Reset is above the pinned footer.
- The full R4 mode list and `UKSortDirectionControl` are shared with iPhone; the extra seven instrument rows make the sheet scroll. VoiceOver order and selected states remain Mode → Direction arrows → Reset.
- A regular iPad form sheet leaves the dimmed page visible around the modal. XCTest's full-app `elementDetection` pass can flag that painted page text without an element even when the sheet hierarchy is complete; keep the category enabled and isolate the sheet content with the Debug `FST_UI_TEST_FULL_SCREEN_SHEETS=1` coverage override in `UKSheet.make` for the component audit. Do not waive an attributed sheet finding or any sheet-content issue.
- Grouped Shop headers report full-window accessibility frames although they render in the detail pane: measure contrast at the search field's detail-pane X; VoiceOver focus rectangles remain unverified.
