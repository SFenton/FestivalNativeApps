# Offline verification

- `e96f67e26b2e72c79e705ea9c54fe05c6b2153b8`: exact app-source base for
  `instrumentation.patch`.
- `d73040d2ee410a845af1a1f93a885a353fc91b62`: exact runner/tool base for
  `runner.patch`.
- `git apply --check` passed for both patches against fresh exact-base copies.
- The applied runner copy passed 31 offline capture, coast and unchanged drag-scorer
  tests.
- Changed Swift files and the changed runner parsed with
  `xcrun swiftc -frontend -parse`.
- No device, simulator, service, URL, signing account, build, install or recording
  was used. The existing unrelated worktree changes were not edited.

## SHA-256

```text
1595ea67e7ace597aaf419208d4321e48d7666c3db0a806b533dd919c37db6e4  instrumentation.patch
5d213ce439aa305f7e2b46a5c6cc72a82ef13ff2122151b19105b798faea8788  runner.patch
baec74841472a79cd16644180b687cbbd72ebfa62f63cbec1a1ce7824212d2f2  HOST-CONTRACT.md
```

The existing `live_suggestions_score.py` is byte-identical to `d73040d2e` and is
not included in either patch.
