#!/usr/bin/env bash
# Sign an unsigned HAP with the user's HarmonyOS signing material using the
# bundled hap-sign-tool.jar.
#
# Provide material via signing/signing.env (copied from signing.env.template) or
# environment variables:
#   HM_SIGN_KEYSTORE   path to .p12 keystore
#   HM_SIGN_CERT       path to app signing certificate (.cer / .pem)
#   HM_SIGN_PROFILE    path to provisioning profile (.p7b)
#   HM_SIGN_KEYALIAS   key alias inside the keystore
#   HM_SIGN_STOREPWD   keystore password
#   HM_SIGN_KEYPWD     key password
#   HM_SIGN_ALG        signature algorithm (default SHA256withECDSA)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

# Load signing.env if present.
if [[ -f "$HM_SIGNING_DIR/signing.env" ]]; then
  # shellcheck disable=SC1090
  source "$HM_SIGNING_DIR/signing.env"
fi

IN_HAP="${1:-$(find "$HM_DEVICE_DIR/entry/build" -name '*-unsigned.hap' | head -1)}"
OUT_HAP="${2:-$HM_PROJECT_ROOT/build/HarmonyMirror-signed.hap}"
ALG="${HM_SIGN_ALG:-SHA256withECDSA}"

for v in HM_SIGN_KEYSTORE HM_SIGN_CERT HM_SIGN_PROFILE HM_SIGN_KEYALIAS HM_SIGN_STOREPWD HM_SIGN_KEYPWD; do
  if [[ -z "${!v:-}" ]]; then
    echo "ERROR: $v is not set. Create $HM_SIGNING_DIR/signing.env from signing.env.template." >&2
    exit 1
  fi
done

hm_require "$HAP_SIGN_TOOL" "hap-sign-tool.jar"
hm_require "$IN_HAP" "unsigned HAP"
mkdir -p "$(dirname "$OUT_HAP")"

echo "==> Signing $IN_HAP"
java -jar "$HAP_SIGN_TOOL" sign-app \
  -mode localSign \
  -keyAlias "$HM_SIGN_KEYALIAS" \
  -signAlg "$ALG" \
  -appCertFile "$HM_SIGN_CERT" \
  -profileFile "$HM_SIGN_PROFILE" \
  -keystoreFile "$HM_SIGN_KEYSTORE" \
  -keystorePwd "$HM_SIGN_STOREPWD" \
  -keyPwd "$HM_SIGN_KEYPWD" \
  -inFile "$IN_HAP" \
  -outFile "$OUT_HAP" \
  -profileSigned 1

echo "==> Signed HAP: $OUT_HAP"
echo "$OUT_HAP"
