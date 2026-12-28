#!/bin/sh
# Inspect the actual app before notarization and again on the mounted public DMG.
set -eu
fail() { echo "Google release check failed: $1" >&2; exit 1; }
plist="${1:?expected Matry.app path}/Contents/Info.plist"
client="${MATRY_GOOGLE_MAC_CLIENT_ID:-}"
[ -n "$client" ] && [ "$client" = "${MATRY_GOOGLE_VERIFIED_CLIENT_ID:-}" ] ||
  fail "missing or unconfirmed Apple client"
printf '%s' "$client" | grep -Eq '^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$' ||
  fail "invalid client format"
read_key() { plutil -extract "$1" raw -o - "$plist"; }
[ "$(read_key CFBundleIdentifier)" = ai.freefall.app ] || fail "bundle ID mismatch"
[ "$(plutil -type MatryGoogleNative "$plist")" = bool ] && [ "$(read_key MatryGoogleNative)" = true ] || fail "native sign-in disabled"
[ "$(read_key MatryGoogleClientID)" = "$client" ] || fail "client mismatch"
[ "$(read_key CFBundleURLTypes.0.CFBundleURLSchemes.0)" = "com.googleusercontent.apps.${client%%.*}" ] ||
  fail "incorrect callback scheme"
echo "Google native client and callback match the release configuration"
