#!/bin/bash
# Build, zip, tag and publish a GitHub release.
#   ./scripts/release.sh 1.0.4 "One-line summary of what's new"
set -euo pipefail

VERSION="${1:?usage: release.sh <version> [summary]}"
SUMMARY="${2:-}"
TAG="v$VERSION"
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes first."; exit 1; }
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && { echo "$TAG already exists."; exit 1; }

# Keep the source plist in step with the release
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
                        -c "Set :CFBundleVersion $VERSION" ScreenSlice/Sources/Info.plist
if ! git diff --quiet; then
  git commit -qam "chore: release $TAG"
  git push -q
fi

VERSION="$VERSION" ./scripts/build-app.sh

ZIP=".build/release/ScreenSlice.zip"
rm -f "$ZIP"
ditto -c -k --keepParent .build/release/ScreenSlice.app "$ZIP"

git tag -a "$TAG" -m "ScreenSlice $TAG"
git push -q origin "$TAG"

NOTES_FILE=$(mktemp)
trap 'rm -f "$NOTES_FILE"' EXIT
cat > "$NOTES_FILE" <<NOTES
${SUMMARY:+$SUMMARY

}## Install

1. Download \`ScreenSlice.zip\`
2. Unzip and move \`ScreenSlice.app\` to \`/Applications/\`
3. Open it. macOS will block it the first time because it isn't notarized: go to **System Settings → Privacy & Security**, click **Open Anyway**, and open it again
4. Grant **Screen Recording** permission when prompted, then quit and relaunch
NOTES

gh release create "$TAG" "$ZIP" --title "ScreenSlice $TAG" --notes-file "$NOTES_FILE" --generate-notes
echo "Released $TAG"
