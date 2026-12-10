#!/bin/bash
# Nạp chứng chỉ ký "Super Notch Release" để ./build.sh ký bản trên máy giống hệt bản phát hành:
# cùng chữ ký thì bản trên máy tự cập nhật được lên bản phát hành, và quyền macOS (Trợ năng, Ghi màn hình...)
# giữ nguyên khi đổi qua lại giữa hai bản.
#
# Chứng chỉ nằm trong keychain riêng (như trên CI), mật khẩu của nó cất trong login keychain:
# codesign dùng được mà macOS không hỏi mật khẩu đăng nhập mỗi lần build.
#
# Lấy chứng chỉ từ mục Keychain "Super Notch release signing (SUPERNOTCH_SIGNING)", hoặc từ tệp chứa giá trị secret
# SUPERNOTCH_SIGNING (dùng trên máy chưa có mục Keychain đó):
#   ./scripts/setup_release_cert.sh [tệp-SUPERNOTCH_SIGNING]
set -euo pipefail

CERT_NAME="Super Notch Release"
ITEM="Super Notch release signing (SUPERNOTCH_SIGNING)"
KC="${HOME}/Library/Keychains/supernotch-release.keychain-db"
KC_ITEM="Super Notch release keychain"

if [[ -f "${KC}" ]] && KCPW="$(security find-generic-password -s "${KC_ITEM}" -w 2>/dev/null)" \
  && security unlock-keychain -p "${KCPW}" "${KC}" 2>/dev/null \
  && security find-certificate -c "${CERT_NAME}" "${KC}" >/dev/null 2>&1; then
  echo "✓ Đã có chứng chỉ \"${CERT_NAME}\" (${KC})."
  exit 0
fi

TMP="$(mktemp -d)"
chmod 700 "${TMP}"
trap 'rm -rf "${TMP}"' EXIT

if [[ $# -ge 1 ]]; then
  tr -d '[:space:]' < "$1" > "${TMP}/bundle"
elif ! security find-generic-password -s "${ITEM}" -w > "${TMP}/bundle" 2>/dev/null; then
  echo "❌ Không thấy mục Keychain \"${ITEM}\". Truyền tệp chứa giá trị SUPERNOTCH_SIGNING làm tham số."
  exit 1
fi

python3 -I - "${TMP}" <<'PY'
import base64, json, os, sys
d = sys.argv[1]
b = json.loads(base64.b64decode(open(os.path.join(d, "bundle")).read().strip()))
open(os.path.join(d, "rel.p12"), "wb").write(base64.b64decode(b["p12"]))
open(os.path.join(d, "pass"), "w").write(b["p12_password"])
PY

KCPW="$(openssl rand -hex 24)"
rm -f "${KC}"
security create-keychain -p "${KCPW}" "${KC}"
security set-keychain-settings "${KC}"   # không tự khoá
security unlock-keychain -p "${KCPW}" "${KC}"
security import "${TMP}/rel.p12" -k "${KC}" -P "$(cat "${TMP}/pass")" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "${KCPW}" "${KC}" >/dev/null
security add-generic-password -U -a super-notch -s "${KC_ITEM}" \
  -j "Mật khẩu keychain ${KC} (chứng chỉ ký Super Notch Release cho ./build.sh)" -w "${KCPW}"

echo "✓ Đã nạp chứng chỉ \"${CERT_NAME}\" vào ${KC}. Từ giờ ./build.sh ký bằng chứng chỉ này."
echo "  Lần đầu mở bản ký mới, macOS sẽ hỏi lại quyền Trợ năng / Ghi màn hình một lần."
