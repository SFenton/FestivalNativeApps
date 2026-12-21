# Licenses — macOS notes

> **What:** native AppKit license navigation and accessibility. Shared behavior: [spec.md](spec.md).

## Rules

1. `AKLicensesController` lists only `LicenseManifest.thirdPartySoftware`. The Settings About pane hides its Licenses row when the manifest is empty; a direct route still shows `fst.licenses.empty`. No first-party artwork or package is listed.
2. The native Mac Settings window opens Licenses inside About and provides Back to About. The main-window route remains available for direct navigation; it never changes the Settings pane selection.
3. A license row opens a native sheet with selectable verbatim text and its package URL when available. Close and Escape return focus to the originating row. HIG `modality.md`: provide an obvious, platform-conventional dismissal; `focus-and-selection.md`: return focus to the surviving opener.
4. Keep the native window title and visible in-sheet heading as `package name · license type`. The in-sheet `fst.licenses.close.title` uses `AKLayout.heading`: its accessible name is the package and its actual native value is only the license type, once, not the full visible title. Override the native text field's value getter because its default returns the entire displayed string. Keep it separate from the existing Close and URL controls so neither overlaps the title. HIG `modality.md`: “Make it easy to identify a modal view’s task” (should); `voiceover.md`: “Use titles and headings to convey hierarchy” (should).
