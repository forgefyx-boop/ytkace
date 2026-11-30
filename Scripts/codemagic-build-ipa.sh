#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: codemagic-build-ipa.sh ios16-ipa-url [ios17-ipa-url]" >&2
  exit 2
fi

IOS16_URL="$1"
IOS17_URL="${2:-}"
if [[ -z "$IOS16_URL" ]]; then
  echo "The iOS 16 YouTube IPA URL is required." >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "==> Running project tests"
python3 -m unittest discover -s Tests -v

echo "==> Preparing macOS build tools"
if ! command -v brew >/dev/null 2>&1; then
  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    echo "Homebrew was not found on this Mac runner." >&2
    exit 1
  fi
fi
HOMEBREW_NO_AUTO_UPDATE=1 brew install make ldid xz

export THEOS="${THEOS:-$HOME/theos}"
export CI=true

echo "==> Installing Theos source without the SDK API installer"
if [[ ! -f "$THEOS/makefiles/common.mk" ]]; then
  rm -rf "$THEOS"
  git clone --depth 1 --recurse-submodules https://github.com/roothide/theos.git "$THEOS"
else
  git -C "$THEOS" submodule update --init --recursive
fi

if [[ ! -f "$THEOS/makefiles/common.mk" ]]; then
  echo "Theos source is missing makefiles/common.mk." >&2
  exit 1
fi

echo "==> Installing patched iOS SDK with sparse Git checkout"
mkdir -p "$THEOS/sdks"
if [[ ! -f "$THEOS/sdks/iPhoneOS16.5.sdk/SDKSettings.plist" ]]; then
  rm -rf "$THEOS/sdks/iPhoneOS16.5.sdk"
  SDK_TMP="$(mktemp -d)"
  trap 'rm -rf "$SDK_TMP"' EXIT

  # Sparse checkout retrieves only the iOS 16.5 SDK and preserves its symlinks.
  git -c core.symlinks=true clone --depth 1 --filter=blob:none --sparse \
    https://github.com/theos/sdks.git "$SDK_TMP/theos-sdks"
  git -C "$SDK_TMP/theos-sdks" sparse-checkout set iPhoneOS16.5.sdk

  SDK_SOURCE="$SDK_TMP/theos-sdks/iPhoneOS16.5.sdk"
  if [[ ! -d "$SDK_SOURCE" ]]; then
    echo "iPhoneOS16.5.sdk was not found in the Theos SDK repository." >&2
    exit 1
  fi
  cp -a "$SDK_SOURCE" "$THEOS/sdks/iPhoneOS16.5.sdk"
  rm -rf "$SDK_TMP"
  trap - EXIT
fi

if [[ ! -f "$THEOS/sdks/iPhoneOS16.5.sdk/SDKSettings.plist" ]]; then
  echo "The patched iOS SDK is missing or incomplete." >&2
  exit 1
fi

echo "==> Checking Xcode tools"
xcode-select -p
xcrun --sdk iphoneos --show-sdk-version

echo "==> Compiling the rootless YTKACE tweak"
gmake clean
gmake -j2 FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless

DYLIB="$ROOT/dist/YTKACE.dylib"
if [[ ! -f "$DYLIB" ]]; then
  echo "The build did not produce dist/YTKACE.dylib." >&2
  exit 1
fi
lipo -info "$DYLIB" | grep -q arm64

echo "==> Building the Safari extension"
rm -rf "$ROOT/safari-extension"
bash Scripts/build-safari-extension.sh safari-extension iphoneos
EXTENSION="$ROOT/safari-extension/OpenInYTKACE.appex"
test -f "$EXTENSION/Info.plist"
test -f "$EXTENSION/OpenInYTKACE"

TWEAK_VERSION="$(awk '/^Version:/ { print $2; exit }' control)"
if [[ -z "$TWEAK_VERSION" ]]; then
  echo "Could not read the YTKACE version from control." >&2
  exit 1
fi

mkdir -p output
rm -f output/*.ipa
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

build_ipa() {
  local url="$1"
  local label="$2"
  local input="$WORK/YouTube-$label.ipa"
  local youtube_version
  local output_name
  local output_path

  echo "==> Downloading the $label YouTube IPA"
  curl --fail --location --retry 3 --retry-all-errors \
    --connect-timeout 30 "$url" --output "$input"

  echo "==> Checking the downloaded IPA"
  unzip -tq "$input"

  youtube_version="$(python3 - "$input" <<'PY'
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    info_path = next(
        (
            name for name in archive.namelist()
            if name.startswith("Payload/") and name.endswith(".app/Info.plist")
        ),
        None,
    )
    if info_path is None:
        raise SystemExit("No YouTube app Info.plist was found in the IPA.")
    info = plistlib.loads(archive.read(info_path))
    print(info["CFBundleShortVersionString"])
PY
)"

  if [[ "$label" == "ios16" ]]; then
    output_name="YTKACE_${TWEAK_VERSION}_YouTube_iOS16_${youtube_version}.ipa"
  else
    output_name="YTKACE_${TWEAK_VERSION}_YouTube_${youtube_version}.ipa"
  fi
  output_path="$ROOT/output/$output_name"

  echo "==> Injecting YTKACE into YouTube $youtube_version"
  SAFARI_EXTENSION_APPEX="$EXTENSION" \
    bash Scripts/sideload-repack.sh "$input" "$DYLIB" "$output_path"

  echo "==> Verifying $output_name"
  bash Tools/verify-artifacts.sh "$DYLIB" "$output_path"
  unzip -tq "$output_path"
  ls -lh "$output_path"
}

build_ipa "$IOS16_URL" ios16
if [[ -n "$IOS17_URL" ]]; then
  build_ipa "$IOS17_URL" ios17
else
  echo "==> No iOS 17+ URL supplied; skipping that IPA."
fi

echo "==> IPA build completed. Files are in output/"
ls -lh output/*.ipa
