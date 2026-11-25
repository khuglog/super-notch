#!/bin/bash
# Tạo chứng chỉ ký mã local "Super Notch Local Dev" trong login keychain để macOS giữ quyền TCC
# (Trợ năng, Ghi màn hình, Micro...) ổn định qua các lần build và cài lại Super Notch.
set -euo pipefail

CERT_NAME="Super Notch Local Dev"

if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${CERT_NAME}\""; then
  echo "✓ Đã có chứng chỉ \"${CERT_NAME}\" trong keychain."
  exit 0
fi

TMPDIR_CERT="$(mktemp -d)"
trap 'rm -rf "${TMPDIR_CERT}"' EXIT

cat > "${TMPDIR_CERT}/openssl.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no

[ dn ]
CN = ${CERT_NAME}

[ ext ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
  -config "${TMPDIR_CERT}/openssl.cnf" \
  -keyout "${TMPDIR_CERT}/dev.key" \
  -out "${TMPDIR_CERT}/dev.crt"

/usr/bin/openssl pkcs12 -export \
  -in "${TMPDIR_CERT}/dev.crt" \
  -inkey "${TMPDIR_CERT}/dev.key" \
  -out "${TMPDIR_CERT}/dev.p12" \
  -passout pass:supernotch

security import "${TMPDIR_CERT}/dev.p12" \
  -k "${HOME}/Library/Keychains/login.keychain-db" \
  -P supernotch \
  -T /usr/bin/codesign

security add-trusted-cert -p codeSign -k "${HOME}/Library/Keychains/login.keychain-db" "${TMPDIR_CERT}/dev.crt"

echo "✓ Đã tạo và tin cậy chứng chỉ \"${CERT_NAME}\"."
echo "  Từ giờ ./build.sh sẽ tự ký bằng chứng chỉ này để không bị mất quyền khi build lại."
