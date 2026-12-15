#!/bin/bash
# Build SuperNotch.app (universal: Mac chip Apple + Mac Intel) và file cài .dmg.
#   ./build.sh       → build/SuperNotch.app
#   ./build.sh dmg   → build + build/SuperNotch-X.Y.dmg
set -euo pipefail
export LC_ALL=en_US.UTF-8
cd "$(dirname "$0")"

APP="build/SuperNotch.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"

echo "→ Đang build Super Notch ${VERSION}…"
xcrun swiftc --version 2>&1 | head -1
rm -rf build
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" build/obj

SWIFT_SOURCES=()
while IFS= read -r f; do SWIFT_SOURCES+=("$f"); done < <(find Sources -name '*.swift' | LC_ALL=C sort)

for ARCH in arm64 x86_64; do
  xcrun swiftc -O \
    -target "${ARCH}-apple-macos14.0" \
    "${SWIFT_SOURCES[@]}" \
    -o "build/obj/SuperNotch-${ARCH}" \
    -swift-version 5 -parse-as-library \
    -framework Cocoa -framework SwiftUI -framework AVFoundation -framework CoreAudio \
    -framework IOKit -framework Carbon -framework ServiceManagement -framework UniformTypeIdentifiers -framework QuickLookThumbnailing -framework QuickLookUI \
    -framework Vision -framework CoreImage -framework PDFKit -framework Network -framework NaturalLanguage -framework LinkPresentation \
    -framework LocalAuthentication -framework CryptoKit -framework Security \
    -framework Charts -framework CoreBluetooth -framework IOBluetooth -framework ApplicationServices -framework AudioToolbox \
    -framework ScreenCaptureKit -framework CoreMedia -framework VideoToolbox -framework Metal -framework MetalKit -framework QuartzCore \
    -framework EventKit -framework CoreMediaIO -framework CoreServices \
    -Xfrontend -disable-autolink-framework -Xfrontend Translation \
    -Xlinker -weak_framework -Xlinker Translation
done
lipo -create build/obj/SuperNotch-arm64 build/obj/SuperNotch-x86_64 -output "${APP}/Contents/MacOS/SuperNotch"
# Bộ dịch (Translation) chỉ có từ macOS 15: phải nối kiểu "weak" thì máy macOS 14 mới mở được app.
if otool -l "${APP}/Contents/MacOS/SuperNotch" | grep -B3 "Translation.framework" | grep -q "LC_LOAD_DYLIB$"; then
  echo "❌ Translation.framework đang nối kiểu bắt buộc, macOS 14 sẽ không mở được app"; exit 1
fi
otool -l "${APP}/Contents/MacOS/SuperNotch" | grep -B3 "Translation.framework" | grep cmd || true
cp Info.plist "${APP}/Contents/Info.plist"

# Icon app
iconutil -c icns assets/AppIcon.iconset -o "${APP}/Contents/Resources/AppIcon.icns"

# Trình đọc "Đang phát" (chạy qua /usr/bin/perl, xem Helper/supermedia.m)
xcrun clang -dynamiclib -fobjc-arc -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 \
  -framework Foundation Helper/supermedia.m -o "${APP}/Contents/Resources/libsupermedia.dylib"
cp Helper/supermedia.pl "${APP}/Contents/Resources/supermedia.pl"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  # Ưu tiên chứng chỉ phát hành (scripts/setup_release_cert.sh): bản trên máy cùng chữ ký với bản phát hành.
  # Nó nằm trong keychain riêng, chưa được tin cậy (tự ký) nên ký theo mã SHA-1.
  RELEASE_KC="${HOME}/Library/Keychains/supernotch-release.keychain-db"
  RELEASE_HASH=""
  if [[ -f "${RELEASE_KC}" ]] \
    && RELEASE_KCPW="$(security find-generic-password -s "Super Notch release keychain" -w 2>/dev/null)" \
    && security unlock-keychain -p "${RELEASE_KCPW}" "${RELEASE_KC}" 2>/dev/null; then
    RELEASE_HASH="$(security find-certificate -c "Super Notch Release" -Z "${RELEASE_KC}" 2>/dev/null \
      | awk '/SHA-1/ && !f {print $3; f=1}' || true)"
  fi
  if [[ -n "${RELEASE_HASH}" ]]; then
    SIGN_IDENTITY="${RELEASE_HASH}"
    SIGN_KEYCHAIN="${RELEASE_KC}"
    echo "→ Ký bằng chứng chỉ phát hành \"Super Notch Release\""
  elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Super Notch Local Dev"'; then
    SIGN_IDENTITY="Super Notch Local Dev"
  else
    SIGN_IDENTITY="-"
  fi
fi

codesign --force --sign "${SIGN_IDENTITY}" ${SIGN_KEYCHAIN:+--keychain "${SIGN_KEYCHAIN}"} "${APP}/Contents/Resources/libsupermedia.dylib"

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "⚠ Ký ad-hoc (bản thử). Để giữ ổn định quyền macOS qua các lần build, chạy: ./scripts/setup_release_cert.sh (hoặc ./scripts/setup_dev_cert.sh)"
  codesign --force --sign - --identifier com.hungnguyen719.supernotch "${APP}"
else
  echo "✓ Ký bằng chứng chỉ: ${SIGN_IDENTITY}"
  codesign --force --timestamp=none --sign "${SIGN_IDENTITY}" \
    ${SIGN_KEYCHAIN:+--keychain "${SIGN_KEYCHAIN}"} \
    --identifier com.hungnguyen719.supernotch "${APP}"
fi
codesign --verify --strict "${APP}"
codesign -d -r- "${APP}" 2>&1 | grep -i designated || true
echo "✓ Xong: ${APP}"

make_dmg() {
  DMG="build/SuperNotch-${VERSION}.dmg"
  echo "→ Đang tạo file cài .dmg…"
  local PY="python3"
  for candidate in python3.13 python3.12 python3.11 python3.10; do
    if command -v "${candidate}" >/dev/null 2>&1; then
      PY="${candidate}"
      break
    fi
  done
  "${PY}" -m venv build/.venv
  local DMGBUILD_PKGS=("dmgbuild==1.6.7" "ds-store==1.3.3" "mac-alias==2.2.3")
  if ! "${PY}" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)'; then
    DMGBUILD_PKGS=("dmgbuild==1.6.5" "ds-store==1.3.1" "mac-alias==2.2.2")
  fi
  # Gói ngoài chạy không kèm khoá bí mật trong biến môi trường, và cố định phiên bản.
  env -u UPDATE_KEY -u P12_PASSWORD build/.venv/bin/pip install --quiet --disable-pip-version-check \
    "${DMGBUILD_PKGS[@]}"
  env -u UPDATE_KEY -u P12_PASSWORD build/.venv/bin/dmgbuild -s dmg_settings.py -D app="${APP}" "Super Notch" "${DMG}"
  echo "✓ File cài: ${DMG}"
}

# Gói cho bộ tự cập nhật trong app (.zip + chữ ký ed25519 .sig nếu có UPDATE_KEY).
make_update_zip() {
  ZIP="build/SuperNotch-${VERSION}.zip"
  ditto -c -k --keepParent "${APP}" "${ZIP}"
  echo "✓ Gói cập nhật: ${ZIP}"
  if [[ -n "${UPDATE_KEY:-}" ]]; then
    env -u UPDATE_KEY -u P12_PASSWORD build/.venv/bin/pip install --quiet --disable-pip-version-check "cryptography==46.0.7"
    ZIP="${ZIP}" build/.venv/bin/python - <<'PY'
import base64, os
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
key = Ed25519PrivateKey.from_private_bytes(base64.b64decode(os.environ["UPDATE_KEY"]))
path = os.environ["ZIP"]
open(path + ".sig", "w").write(base64.b64encode(key.sign(open(path, "rb").read())).decode())
PY
    echo "✓ Chữ ký gói cập nhật: ${ZIP}.sig"
  else
    echo "⚠ Không có UPDATE_KEY: gói cập nhật chưa được ký, app sẽ không tự cài gói này."
  fi
}

case "${1:-}" in
  dmg) make_dmg ;;
  release) make_dmg; make_update_zip ;;
esac
