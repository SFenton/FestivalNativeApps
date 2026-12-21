#!/usr/bin/env bash
# Archive FestivalDesktop for generic macOS and upload to App Store Connect.
# --dry-run never reads credentials, calls ASC or uploads. stdout is one JSON marker.
set -euo pipefail

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,3p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RELEASE="$ROOT/tools/release"
PINNED=/Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR="${DEVELOPER_DIR:-$PINNED}"
if [ "$DEVELOPER_DIR" != "$PINNED" ]; then echo "DEVELOPER_DIR must be $PINNED" >&2; exit 2; fi
if [ "${FST_RELEASE_MACOS_ENABLED:-}" != true ]; then
  echo '{"blocked":"macos_release_disabled"}'; exit 4
fi
TEAM_ID="${FST_TEAM_ID:-3Q9X8JX23S}"
if [ "$TEAM_ID" != 3Q9X8JX23S ]; then echo "invalid Mac development team" >&2; exit 2; fi
BUILD_DIR="${FST_RELEASE_BUILD_DIR:-$ROOT/build/release-macos}"
ARCHIVE="$BUILD_DIR/FestivalDesktop.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
BUILD_LOCK="$HOME/.fst-build.lock"

run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '+' >&2; printf ' %q' "$@" >&2; printf '\n' >&2
  else
    "$@" >&2
  fi
}
run_locked() {
  if [ "$DRY_RUN" = 1 ]; then run "$@";
  elif [ -x /usr/bin/lockf ]; then run /usr/bin/lockf -k "$BUILD_LOCK" "$@";
  else echo "shared compile lock /usr/bin/lockf unavailable" >&2; exit 2; fi
}
blocked() { echo "[macos_appstore_build] blocked: $1" >&2; echo '{"blocked":"missing_signing"}'; exit 4; }
json_get() { python3 -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print("" if v is None else v)' "$1"; }

TAG="${FST_VERSION_TAG:-}"
if [ -z "$TAG" ]; then
  TAG="$(python3 "$RELEASE/versioning.py" --repo "$ROOT" latest-tag --platform macos | json_get tag)"
fi
if [ -z "$TAG" ]; then echo "no macos/v* version tag" >&2; exit 2; fi
VALIDATED="$(cd "$ROOT" && python3 -m tools.release.macos_tag --repo "$ROOT" --tag "$TAG")" || exit 2
TAG_SHA="$(printf '%s' "$VALIDATED" | json_get sha)"
HEAD_SHA="$(git -C "$ROOT" rev-parse HEAD)"
if [ -n "${FST_VERSION_SHA:-}" ] && [ "$FST_VERSION_SHA" != "$TAG_SHA" ]; then
  echo "validated SHA differs from the requested immutable SHA" >&2; exit 2
fi
if [ "$TAG_SHA" != "$HEAD_SHA" ]; then
  if [ "$DRY_RUN" = 1 ]; then echo "dry-run: $TAG is $TAG_SHA, HEAD is $HEAD_SHA" >&2;
  else echo "$TAG points at $TAG_SHA but HEAD is $HEAD_SHA; check out the immutable tag SHA" >&2; exit 2; fi
fi
if [ "$DRY_RUN" = 0 ] && [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "distribution checkout is dirty" >&2; exit 2
fi
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-}}"
if [ -z "$BUILD_NUMBER" ]; then BUILD_NUMBER="$(date -u +%Y%m%d%H%M)"; fi
case "$BUILD_NUMBER" in ''|*[!0-9]*) echo "BUILD_NUMBER must be numeric" >&2; exit 2 ;; esac
DESCRIBE="$(python3 "$RELEASE/versioning.py" --repo "$ROOT" describe --tag "$TAG" --build "$BUILD_NUMBER")"
VERSION="$(printf '%s' "$DESCRIBE" | json_get version)"

KEY_ID="" ; ISSUER_ID="" ; KEY_PATH=""
if [ "$DRY_RUN" = 1 ]; then
  KEY_ID="<ASC_KEY_ID>"; ISSUER_ID="<ASC_ISSUER_ID>"; KEY_PATH="<ASC_KEY_PATH>"
else
  if CREDS="$(python3 "$RELEASE/fst_release.py" macos creds 2>/dev/null)"; then
    KEY_ID="$(printf '%s' "$CREDS" | json_get key_id)"
    ISSUER_ID="$(printf '%s' "$CREDS" | json_get issuer_id)"
    KEY_PATH="$(printf '%s' "$CREDS" | json_get key_path)"
  else blocked "missing ASC credentials"; fi
  if [ -n "${MACOS_DIST_P12_BASE64:-}" ] || [ -n "${MACOS_DIST_P12_PASSWORD:-}" ]; then
    if [ -z "${MACOS_DIST_P12_BASE64:-}" ] || [ -z "${MACOS_DIST_P12_PASSWORD:-}" ]; then
      blocked "Mac distribution P12 and password must be supplied together"
    fi
    if [ -z "${FST_SIGNING_KEYCHAIN:-}" ] || [ -z "${FST_SIGNING_KEYCHAIN_PASSWORD_FILE:-}" ] \
        || [ ! -r "$FST_SIGNING_KEYCHAIN_PASSWORD_FILE" ]; then
      blocked "Mac signing keychain/password unavailable"
    fi
    security unlock-keychain -p "$(cat "$FST_SIGNING_KEYCHAIN_PASSWORD_FILE")" "$FST_SIGNING_KEYCHAIN" >&2
    existing="$(security list-keychains -d user | tr -d '"' | tr '\n' ' ')"
    # shellcheck disable=SC2086
    security list-keychains -d user -s "$FST_SIGNING_KEYCHAIN" $existing
    security find-identity -v -p codesigning "$FST_SIGNING_KEYCHAIN" 2>/dev/null | grep -q "Apple Distribution" \
      || blocked "no Apple Distribution identity in Mac signing keychain"
  elif [ "${FST_MACOS_ALLOW_CLOUD_SIGNING:-}" != true ]; then
    blocked "Mac P12 or explicit cloud-signing approval is required"
  fi
fi

NOTES_DIR="$BUILD_DIR/notes"
if [ "$DRY_RUN" = 1 ]; then
  NOTES_DIR="$(mktemp -d)"
  trap 'rm -f "$NOTES_DIR/WhatsNew.json" "$NOTES_DIR/store-notes.txt" "$NOTES_DIR/testflight-notes.txt"; rmdir "$NOTES_DIR"' EXIT
fi
mkdir -p "$NOTES_DIR"
RELEASED_ARGS=()
if [ -n "${FST_RELEASED_VERSIONS:-}" ]; then
  RELEASED_ARGS=(--released "$FST_RELEASED_VERSIONS")
elif [ "$DRY_RUN" = 1 ]; then
  RELEASED_ARGS=(--released-from-tags)
else
  RELEASED_JSON="$(python3 "$RELEASE/fst_release.py" macos released-versions --json)" || {
    echo "cannot read Mac released versions from ASC" >&2; exit 1; }
  RELEASED="$(printf '%s' "$RELEASED_JSON" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)["released"]))')"
  RELEASED_ARGS=(--released "$RELEASED")
fi
python3 "$RELEASE/versioning.py" --repo "$ROOT" whats-new --tag "$TAG" "${RELEASED_ARGS[@]}" \
  --out "$NOTES_DIR/WhatsNew.json" --store-notes-out "$NOTES_DIR/store-notes.txt" >&2
TF_ARGS=(--tag "$TAG" --build "$BUILD_NUMBER" "${RELEASED_ARGS[@]}" --out "$NOTES_DIR/testflight-notes.txt")
if [ -n "${FST_REBUILD_REASON:-}" ]; then TF_ARGS+=(--rebuild-reason "$FST_REBUILD_REASON"); fi
python3 "$RELEASE/versioning.py" --repo "$ROOT" testflight-notes "${TF_ARGS[@]}" >&2

if [ "$DRY_RUN" = 0 ]; then
  if [ -e "$ARCHIVE" ] || [ -e "$EXPORT_DIR" ]; then
    echo "refusing to reuse an existing Mac archive or export directory" >&2; exit 2
  fi
  mkdir -p "$BUILD_DIR"
fi
(cd "$ROOT/apple" && run xcodegen generate -q)
run python3 "$RELEASE/macos_bundle.py" --resources
if [ "$DRY_RUN" = 0 ]; then
  SDK="$(xcrun --sdk macosx --show-sdk-version)"
  echo "macOS SDK $SDK" >&2
  if [ "$(printf '%s\n14.0\n' "$SDK" | sort -V | head -1)" != "14.0" ]; then
    echo "macOS SDK is older than deployment target 14.0" >&2; exit 2
  fi
fi
AUTH=(-authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID")
run_locked xcodebuild archive -project "$ROOT/apple/FestivalNativeApple.xcodeproj" -scheme FestivalDesktop \
  -configuration Release -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
  -derivedDataPath "$BUILD_DIR/DerivedData" -allowProvisioningUpdates "${AUTH[@]}" -quiet \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_IDENTITY='Apple Development' CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=YES \
  CODE_SIGN_ENTITLEMENTS="$ROOT/apple/Apps/macOS/FestivalDesktop.entitlements" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" FST_GIT_SHA="$TAG_SHA"
run python3 "$RELEASE/macos_bundle.py" --archive --app "$ARCHIVE/Products/Applications/FestivalDesktop.app" \
  --version "$VERSION" --build "$BUILD_NUMBER" --sha "$TAG_SHA"
run_locked xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$RELEASE/ExportOptions-macos.plist" -allowProvisioningUpdates "${AUTH[@]}"
run python3 "$RELEASE/fst_release.py" macos record-build --build "$BUILD_NUMBER" --version "$VERSION" --sha "$TAG_SHA"

python3 - "$DRY_RUN" "$VERSION" "$BUILD_NUMBER" "$TAG_SHA" "$TAG" "$NOTES_DIR" "${FST_REBUILD_REASON:-}" <<'PY'
import json, sys
from pathlib import Path
dry, version, build, sha, tag, notes, reason = sys.argv[1:]
root = Path(notes)
doc = json.loads((root / "WhatsNew.json").read_text())
print(json.dumps({"platform": "macos", "built": True, "dry_run": dry == "1", "version": version,
                  "build": build, "sha": sha, "version_tag": tag, "whats_new_baseline": doc.get("baseline"),
                  "store_notes": (root / "store-notes.txt").read_text().strip(),
                  "testflight_notes": (root / "testflight-notes.txt").read_text().strip(),
                  "rebuild_reason": reason or None}, ensure_ascii=False))
PY
