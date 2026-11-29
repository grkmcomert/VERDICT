#!/usr/bin/env bash
set -euo pipefail

bash tool/check_shorebird.sh
mode="${1:-}"
# Require the dependency snapshots used for the target release.
test -f pubspec.lock && test -f ios/Podfile.lock || {
  echo 'Missing dependency lockfiles. Restore the target release lockfiles.' >&2
  exit 1
}
case "$mode" in
  release|validate-release)
    BUILD_NAME="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)(\+[0-9]+)?[[:space:]]*$/\1/p' pubspec.yaml)"
    [[ "$BUILD_NAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid version in pubspec.yaml'; exit 1; }
    [[ "${SHOREBIRD_BUILD_NUMBER:-}" =~ ^[1-9][0-9]*$ ]] || { echo 'Enter a positive integer build number.'; exit 1; }
    target_version="$BUILD_NAME+$SHOREBIRD_BUILD_NUMBER"
    FULL_ICON_FONT=true
    ;;
  patch|validate-patch)
    [[ "${RELEASE_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] || { echo 'Enter the exact release_version, including +build number.'; exit 1; }
    [[ "${PATCH_TRACK:-}" == staging || "${PATCH_TRACK:-}" == stable ]] || { echo 'Invalid patch track'; exit 1; }
    dry_run_value="${PATCH_DRY_RUN:-}"
    dry_run_value="${dry_run_value#"${dry_run_value%%[![:space:]]*}"}"
    dry_run_value="${dry_run_value%"${dry_run_value##*[![:space:]]}"}"
    case "$dry_run_value" in
      [Tt][Rr][Uu][Ee]) PATCH_DRY_RUN=true ;;
      [Ff][Aa][Ll][Ss][Ee]) PATCH_DRY_RUN=false ;;
      *) echo 'Invalid dry_run value: select true or false.' >&2; exit 1 ;;
    esac
    # Build 38 predates the current native setCookies implementation.
    if [[ "$RELEASE_VERSION" == "38.0.0+38" ]]; then
      echo '38.0.0+38 is incompatible with current native code. Create a new release without reverting cookie support.' >&2
      exit 1
    fi
    PATCH_ALLOW_BUILD_FLAG_DIFFS="${PATCH_ALLOW_BUILD_FLAG_DIFFS:-false}"
    case "$PATCH_ALLOW_BUILD_FLAG_DIFFS" in
      true|false) ;;
      *) echo 'Invalid allow_build_flag_diffs value.' >&2; exit 1 ;;
    esac
    FULL_ICON_FONT="${PATCH_FULL_ICON_FONT:-auto}"
    case "$FULL_ICON_FONT" in
      auto)
        FULL_ICON_FONT=true
        if [[ "$RELEASE_VERSION" == 38.0.1+39 ]]; then
          FULL_ICON_FONT=false
        fi
        ;;
      true|false) ;;
      *) echo 'Invalid full_icon_font value.' >&2; exit 1 ;;
    esac
    target_version="$RELEASE_VERSION"
    ;;
  *) echo 'Usage: bash tool/shorebird_codemagic.sh release|validate-release|patch|validate-patch'; exit 1 ;;
esac

# Keep RevenueCat overrides identical to the release; never print their values.
if [[ -n "${REVENUECAT_IOS_API_KEY:-}" && "$REVENUECAT_IOS_API_KEY" != appl_* ]]; then
  echo 'REVENUECAT_IOS_API_KEY must be a production App Store SDK key.' >&2
  exit 1
fi

echo "Target: $target_version; full icon font: $FULL_ICON_FONT"
if [[ "$mode" == validate-* ]]; then
  if [[ "$mode" == validate-patch ]]; then
    echo "Track: $PATCH_TRACK; dry run: $PATCH_DRY_RUN"
  fi
  exit 0
fi

# New releases keep all MaterialIcons glyphs. Existing releases must use the
# same font option they were originally built with.
dart_args=(--)
if [[ "$FULL_ICON_FONT" == true ]]; then
  dart_args+=(--no-tree-shake-icons)
fi
# New iOS releases only need the iOS override.
if [[ "$mode" == patch && "$target_version" == 38.0.1+39 ]]; then
  # Build 39 recorded an empty Android override and an explicit iOS key.
  dart_args+=(--dart-define=REVENUECAT_ANDROID_API_KEY=)
  if [[ -z "${REVENUECAT_IOS_API_KEY:-}" ]]; then
    REVENUECAT_IOS_API_KEY="$(sed -nE "/'REVENUECAT_IOS_API_KEY',/{n;s/^  defaultValue: '(appl_[[:alnum:]]+)',\$/\1/p;}" lib/main.dart)"
    if [[ -z "$REVENUECAT_IOS_API_KEY" ]]; then
      echo 'Build 39 requires the same RevenueCat iOS SDK key used by the release.' >&2
      exit 1
    fi
  fi
fi
for key_name in REVENUECAT_IOS_API_KEY; do
  if [[ -n "${!key_name:-}" ]]; then
    dart_args+=("--dart-define=$key_name=${!key_name}")
  fi
done

mkdir -p shorebird-build-info/ios
cp pubspec.lock shorebird-build-info/pubspec.before.lock
cp ios/Podfile.lock shorebird-build-info/ios/Podfile.before.lock
save_build_info() {
  cp pubspec.lock shorebird-build-info/pubspec.lock || true
  cp ios/Podfile.lock shorebird-build-info/ios/Podfile.lock || true
  cp shorebird.yaml shorebird-build-info/shorebird.yaml || true
  diff -u shorebird-build-info/pubspec.before.lock pubspec.lock > shorebird-build-info/pubspec.diff || true
  diff -u shorebird-build-info/ios/Podfile.before.lock ios/Podfile.lock > shorebird-build-info/ios/Podfile.diff || true
}
trap save_build_info EXIT
{
  echo "Mode: $mode"
  echo "Release: $target_version"
  echo "Source commit: ${CM_COMMIT:-unknown}"
  echo "Full icon font: $FULL_ICON_FONT"
  if [[ "$mode" == patch ]]; then
    echo "Track: $PATCH_TRACK; dry run: $PATCH_DRY_RUN"
  fi
  xcodebuild -version
  pod --version
  shorebird --version
} > shorebird-build-info/build.txt

if [[ "$mode" == release ]]; then
  shorebird release ios \
    --build-name="$BUILD_NAME" --build-number="$SHOREBIRD_BUILD_NUMBER" \
    --export-options-plist="$HOME/export_options.plist" "${dart_args[@]}"
else
  patch_args=()
  if [[ "$PATCH_DRY_RUN" == true ]]; then
    patch_args+=(--dry-run)
  fi
  # Only on request: accept a --dart-define difference from the release.
  if [[ "$PATCH_ALLOW_BUILD_FLAG_DIFFS" == true ]]; then
    patch_args+=(--allow-build-flag-diffs)
  fi
  # Build 39 was produced on a different CI image. Allow rebuilt native
  # binaries on staging only when the toolchain, sources from ad33bb5,
  # and lockfiles from the release artifacts are in use. The two excluded
  # files are edited by the shared localization and signing steps.
  if [[ "$target_version" == 38.0.1+39 && "$PATCH_TRACK" == staging ]] &&
      grep -qx 'Build version 17F113' shorebird-build-info/build.txt &&
      grep -qx '1\.17\.0' shorebird-build-info/build.txt &&
      [[ "$(git ls-tree HEAD -- ios pubspec.yaml pubspec.lock | git hash-object --stdin)" == 9d8968a1c54c9b6961ff5c8dc581bb0cd25997c5 ]] &&
      git diff --quiet HEAD -- ios pubspec.yaml pubspec.lock \
        ':(exclude)ios/Runner/Info.plist' ':(exclude)ios/Runner.xcodeproj/project.pbxproj'; then
    echo 'Build 39: release sources and locks match. Staging will keep the release native binaries.'
    patch_args+=(--allow-native-diffs)
  fi
  shorebird patch ios \
    --release-version="$RELEASE_VERSION" --track="$PATCH_TRACK" \
    --export-options-plist="$HOME/export_options.plist" \
    ${patch_args[@]+"${patch_args[@]}"} "${dart_args[@]}"
fi

echo "Shorebird $mode completed for $target_version."
