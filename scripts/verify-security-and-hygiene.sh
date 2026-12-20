#!/usr/bin/env bash
set -euo pipefail

ENTITLEMENTS_FILE="App/LocalPlan.entitlements"
APP_BUNDLE="${1:-}"

echo "==> Checking entitlements file: ${ENTITLEMENTS_FILE}"
test -f "${ENTITLEMENTS_FILE}"
grep -q "com.apple.security.app-sandbox" "${ENTITLEMENTS_FILE}"
if grep -q "com.apple.security.network.client" "${ENTITLEMENTS_FILE}"; then
  echo "ERROR: ${ENTITLEMENTS_FILE} must not contain com.apple.security.network.client" >&2
  exit 1
fi
if grep -q "com.apple.security.network.server" "${ENTITLEMENTS_FILE}"; then
  echo "ERROR: ${ENTITLEMENTS_FILE} must not contain com.apple.security.network.server" >&2
  exit 1
fi

if [[ -n "${APP_BUNDLE}" ]]; then
  echo "==> Checking signed entitlements on app bundle: ${APP_BUNDLE}"
  test -d "${APP_BUNDLE}"
  CODESIGN_OUT="$(codesign -dvvv --entitlements - "${APP_BUNDLE}" 2>&1)"
  for required in \
    "com.apple.security.app-sandbox" \
    "com.apple.security.files.user-selected.read-write" \
    "com.apple.security.files.bookmarks.app-scope"; do
    if ! printf '%s\n' "${CODESIGN_OUT}" | grep -q "${required}"; then
      echo "ERROR: Missing required entitlement '${required}' in ${APP_BUNDLE}" >&2
      exit 1
    fi
  done
  for forbidden in \
    "com.apple.security.network.client" \
    "com.apple.security.network.server"; do
    if printf '%s\n' "${CODESIGN_OUT}" | grep -q "${forbidden}"; then
      echo "ERROR: Forbidden entitlement '${forbidden}' found in ${APP_BUNDLE}" >&2
      exit 1
    fi
  done
fi

echo "==> Checking source & architecture constraints"
if grep -rnE "WKWebView|import[[:space:]]+WebKit" App Packages/LocalPlanKit/Sources; then
  echo "ERROR: WKWebView / WebKit must not be used in LocalPlan sources" >&2
  exit 1
fi
if grep -rnE "import[[:space:]]+(SwiftUI|AppKit)" Packages/LocalPlanKit/Sources/LocalPlanCLICore Packages/LocalPlanKit/Sources/LocalPlanCLI; then
  echo "ERROR: CLI targets must not depend on SwiftUI or AppKit" >&2
  exit 1
fi

echo "==> Checking repository hygiene"
if git ls-files --error-unmatch Local.xcconfig >/dev/null 2>&1; then
  echo "ERROR: Local.xcconfig must not be tracked in Git" >&2
  exit 1
fi
if git grep -nE "DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}"; then
  echo "ERROR: Hardcoded DEVELOPMENT_TEAM found in tracked files" >&2
  exit 1
fi

echo "PASS: Security entitlements and repository hygiene checks succeeded."
