#!/usr/bin/env bash
# [review:need-review] testflight
# summary: archive the iOS app under a paid Apple team and upload it to TestFlight with the App Store Connect API key; names the step it stopped at
set -euo pipefail

IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_DIR="$IOS_DIR/HabitTracker"
BUILD_DIR="${IOS_TESTFLIGHT_DIR:-$PROJECT_DIR/DerivedData/testflight}"
ARCHIVE="$BUILD_DIR/HabitTracker.xcarchive"
# A personal team cannot upload to App Store Connect; this is Alina Aulova's paid team,
# the same one that ships the Talvior apps from this Mac.
TEAM_ID="${IOS_TEAM_ID:-AUTRLPQUY3}"
BUNDLE_ID="${IOS_BUNDLE_ID:-com.daniilbystrov.habittracker.HabitTracker}"
# Every upload needs a build number App Store Connect has not seen; a timestamp always is new.
BUILD_NUMBER="${IOS_BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
# The key ID and issuer ID are not secrets; the .p8 file is, and it stays outside the repo.
ASC_KEY_ID="${ASC_KEY_ID:-R2863UCJ4A}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-a8ab1cd0-c3ea-47ba-94bf-8fef98e6f0e5}"
ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}"
ASC_AUTH=(
    -allowProvisioningUpdates
    -authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
)

STEP=""
step() {
    STEP="$1"
    printf '\n==> %s\n' "$STEP"
}
stop() {
    printf '\nОстановлено на шаге «%s»: %s\n' "$STEP" "$1" >&2
    exit 1
}

step "проверка ключа App Store Connect"
[ -f "$ASC_KEY_PATH" ] || stop "нет ключа $ASC_KEY_PATH"

step "xcodegen generate"
command -v xcodegen >/dev/null || stop "нет xcodegen, поставь: brew install xcodegen"
(cd "$PROJECT_DIR" && xcodegen generate --quiet) || stop "xcodegen не собрал проект из project.yml"

step "архив сборки $BUILD_NUMBER (xcodebuild archive)"
rm -rf "$BUILD_DIR" && mkdir -p "$BUILD_DIR"
xcodebuild archive \
    -project "$PROJECT_DIR/HabitTracker.xcodeproj" \
    -scheme HabitTracker \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE" \
    -quiet \
    "${ASC_AUTH[@]}" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_STYLE=Automatic \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    || stop "xcodebuild не собрал или не подписал архив; «not available» у bundle id — задай свой: IOS_BUNDLE_ID=<id>"

step "загрузка в App Store Connect (xcodebuild -exportArchive)"
plutil -create xml1 "$BUILD_DIR/ExportOptions.plist"
plutil -insert method -string app-store-connect "$BUILD_DIR/ExportOptions.plist"
plutil -insert destination -string upload "$BUILD_DIR/ExportOptions.plist"
plutil -insert signingStyle -string automatic "$BUILD_DIR/ExportOptions.plist"
plutil -insert teamID -string "$TEAM_ID" "$BUILD_DIR/ExportOptions.plist"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$BUILD_DIR/export" \
    -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
    "${ASC_AUTH[@]}" \
    || stop "загрузка не прошла; если нет записи приложения — создай её в App Store Connect → Apps → «+» с bundle id $BUNDLE_ID"

printf '\nГотово: сборка %s (%s) загружена. В TestFlight появится после обработки Apple, обычно 5–30 минут.\n' \
    "$BUILD_NUMBER" "$BUNDLE_ID"
