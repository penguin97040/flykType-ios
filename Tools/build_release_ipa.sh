#!/usr/bin/env bash
# Builds the unsigned, stripped Release IPA for a GitHub release:
#   build/flykType-<MARKETING_VERSION>-unsigned.ipa
#
# The IPA is never signed: a signing certificate and provisioning profile carry the owner's
# name and team ID. Source paths are remapped so the binaries hold no home-folder paths.
# The script fails (and removes the IPA) if the package holds a provisioning profile or a code
# signature, or if a binary contains "/Users/" or the current user name.
#
# Usage: Tools/build_release_ipa.sh   (from anywhere; needs Xcode and XcodeGen)
set -euo pipefail
USER="${USER:-}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

VERSION="$(sed -n 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*//p' Config/Base.xcconfig | tr -d '[:space:]')"
if [[ -z "$VERSION" ]]; then
    echo "error: MARKETING_VERSION not found in Config/Base.xcconfig" >&2
    exit 1
fi
OUT="$ROOT/build/flykType-$VERSION-unsigned.ipa"
DERIVED="$ROOT/build/Release"
APP="$DERIVED/Build/Products/Release-iphoneos/FlykType.app"

if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --quiet
elif [[ ! -d FlykType.xcodeproj ]]; then
    echo "error: FlykType.xcodeproj is missing and XcodeGen isn't installed" >&2
    exit 1
fi

echo "Building flykType $VERSION (Release, unsigned)..."
xcodebuild \
    -project FlykType.xcodeproj \
    -scheme FlykType \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    -quiet \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEPLOYMENT_POSTPROCESSING=YES \
    STRIP_INSTALLED_PRODUCT=YES \
    STRIP_STYLE=non-global \
    COPY_PHASE_STRIP=YES \
    DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
    "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $ROOT=. -file-prefix-map $HOME=~" \
    "OTHER_CFLAGS=\$(inherited) -ffile-prefix-map=$ROOT=. -ffile-prefix-map=$HOME=~" \
    build

if [[ ! -d "$APP" ]]; then
    echo "error: the build didn't produce FlykType.app" >&2
    exit 1
fi

# Package in a temporary folder under build/, removed afterwards.
mkdir -p "$ROOT/build"
STAGE="$(mktemp -d "$ROOT/build/ipa.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/FlykType.app"
rm -f "$OUT"
(cd "$STAGE" && zip -qry -X "$OUT" Payload)

fail() {
    echo "error: $1" >&2
    rm -f "$OUT"
    exit 1
}

# No signing material.
# (The listing is read in full first: with pipefail, an early-exiting grep could hide a match.)
LISTING="$(zipinfo -1 "$OUT")"
if grep -qE '(^|/)(embedded\.mobileprovision|_CodeSignature)(/|$)' <<<"$LISTING"; then
    fail "the IPA contains a provisioning profile or code signature"
fi

# No home-folder paths or user name in any binary.
BINARIES=()
while IFS= read -r -d '' file; do
    if [[ "$(file -b "$file")" == *Mach-O* ]]; then BINARIES+=("$file"); fi
done < <(find "$STAGE/Payload" -type f -print0)
if [[ ${#BINARIES[@]} -eq 0 ]]; then
    fail "no binaries found in the IPA"
fi
for binary in "${BINARIES[@]}"; do
    name="${binary#"$STAGE"/}"
    if LC_ALL=C grep -a -q -F '/Users/' "$binary"; then
        fail "$name contains a /Users/ path"
    fi
    # Short names (such as "dev") match ordinary text, so only longer ones are searched for.
    if [[ ${#USER} -ge 5 ]] && LC_ALL=C grep -a -q -i -F "$USER" "$binary"; then
        fail "$name contains the current user name"
    fi
done

echo "Checked ${#BINARIES[@]} binaries: no signing files, home-folder paths or user name."
echo "Built build/$(basename "$OUT")"
echo "SHA-256: $(shasum -a 256 "$OUT" | cut -d ' ' -f 1)"
