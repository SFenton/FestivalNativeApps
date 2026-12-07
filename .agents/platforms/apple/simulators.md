# Apple simulators

> **What:** the product simulators and the rules for sharing them. **Read when:** choosing a device for `tools/ios_sim.py` or a test run. Keep the table in sync with `DEVICES` in `tools/ios_sim.py`.

| Alias | UDID | Device / OS | Use |
|---|---|---|---|
| `iphone` (default) | `4E9F2A49-127D-40BC-A909-08AF3D4BE6A5` | FST iPhone 17 Pro, iOS 26.5 (Liquid Glass) | Current phase |
| `iphone27` | `32DF9891-BCDB-46FB-9317-35EC1239267E` | FST iOS 27 Fresh iPhone 17 Pro | Newer-runtime checks |
| `ipad` | `11E2F7B2-DE32-4466-8A97-04B37F559086` | FST Native iPad Pro 11, iPadOS 26.5 | iPadOS phase; runs the universal FestivalMobile app with the `FestivalMobileIPadUITests` journeys (`--app` overrides). Screenshots are in the portrait framebuffer: rotate landscape captures (`sips -r 270` after `rotate:landscapeLeft`) |
| `duo` | `BC8A530D-805F-45FD-9D32-71B838C7A05F` | iPhone Duo (FST), iOS 27.1 | Duo phase ([duo.md](duo.md)); poses only via Device Hub, verify with `ios_sim.py pose` |

## Rules

- **One product simulator at a time per host**, only through `tools/ios_sim.py` (global `flock` on `~/.fst-sim.lock`, then a machine-wide `devcap` simulator slot shared with other repos: [capacity](capacity.md)). Never call `simctl` directly while lanes run.
- `python3 tools/ios_sim.py unittest --only <SuiteStruct>` runs prebuilt app-hosted Swift Testing suites in `FestivalMobileUnitTests` under the same boot, slim and five-minute bounded lock policy. Add `--rebuild` only when the caller must also regenerate and build for testing; use repeated `--only` flags for several suites. The `drive` driver supports `hinge:<radians>` on iOS 27.3 so one script can unfold, navigate, fold and verify a Duo state transition in the same running app.
- Every FST simulator boot is slimmed with simslim inside its hold (`tools/simslim/ui.json`; `FST_SIM_SLIM=0` opts one run out): [capacity](capacity.md#slim-simulators).
- Never stop, reset, erase or repurpose another project's devices (e.g. the Home Assistant simulators), booted or not. Never erase product simulators to fix a test; clean only the product's DerivedData build output.
- Runtimes on this Mac (2026-09-24): iOS 26.5 / 27.0 / 27.1. **No iOS 17 or iOS 18 runtime**: iOS 17 is compile-checked only until Wave 4 ([PROGRESS.md](../../../PROGRESS.md)).
- **Host override.** When a Mac no longer has a shared UDID (an Xcode update removed its runtime, so `bootstatus` exits 148), create replacement FST devices on an installed runtime and map the aliases in `~/.fst-sim-devices.json` (`{"iphone": "<UDID>", "duo": "<UDID>", …}`; `FST_SIM_DEVICES_FILE` overrides the path). Name the Duo `iPhone Duo (FST)` so Device Hub pose scripting finds it. `ios_sim.py` refuses a missing UDID with this hint instead of waiting on a dead boot. The operator Mac (Xcode 27.3, iOS 27.3 only, 2026-12-06) uses this file.
- Unavailable runtimes and posture controls are gaps, not passes.
- CI runners have none of these devices: `apple-ci` uses `python3 tools/ios_sim.py ci-device`, which creates (or reuses) its own "FST CI iPhone" on the runner's newest iOS runtime and prints the UDID for `uitest --device`. It refuses to run outside CI (`CI`/`GITHUB_ACTIONS`); never use it on a mesh Mac.
