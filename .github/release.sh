#!/usr/bin/env bash
# Releases main when its commits since the last tag call for it (Conventional Commits):
# "feat" bumps the minor version, "fix" and "perf" the patch, and "!" or
# "BREAKING CHANGE" the major. Other types (docs, chore, ci, ...) don't release.
#
# Then: bumps GoldBooks.toc, adds the notes to CHANGELOG.md, commits and tags,
# zips GoldBooks/, makes a GitHub release, and uploads to CurseForge when
# CURSEFORGE_TOKEN and CURSEFORGE_PROJECT_ID are set, tagged with the game version
# the toc's Interface names.
#
# DRY_RUN=1 only prints the next version and its notes.
set -euo pipefail

TOC=GoldBooks/GoldBooks.toc

last=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
if [[ -z $last ]]; then
	echo "No v* tag to count from: tag the current release first." >&2
	exit 1
fi

breaking= features=() fixes=() changes=()
while IFS= read -r -d '' message; do
	subject=${message%%$'\n'*}
	[[ $subject =~ ^([a-z]+)(\([^\)]*\))?(!)?:\ *(.+)$ ]] || continue
	type=${BASH_REMATCH[1]} bang=${BASH_REMATCH[3]} text=${BASH_REMATCH[4]}
	text=${text% (#[0-9]*)} # squash merges end with the PR number
	text=${text^}
	[[ $text == *[.!?] ]] || text+=. # full sentences
	this_breaking=
	[[ -n $bang || $message == *"BREAKING CHANGE"* ]] && this_breaking=1 breaking=1
	case $type in
		feat) features+=("$text") ;;
		fix | perf) fixes+=("$text") ;;
		*) [[ -z $this_breaking ]] || changes+=("$text") ;; # other types only when breaking
	esac
done < <(git log -z --format=%B "$last..HEAD")

IFS=. read -r major minor patch <<< "${last#v}"
if [[ -n $breaking ]]; then
	version=$((major + 1)).0.0
elif ((${#features[@]})); then
	version=$major.$((minor + 1)).0
elif ((${#fixes[@]})); then
	version=$major.$minor.$((patch + 1))
else
	echo "Nothing to release since $last."
	exit 0
fi

# Keep a Changelog sections: a "### title" and its list, then a blank line, when there are items.
section() {
	(($# > 1)) || return 0
	echo "### $1"
	printf -- '- %s\n' "${@:2}"
	echo
}
notes=$(section Added "${features[@]}"; section Changed "${changes[@]}"; section Fixed "${fixes[@]}")

# The game version the toc's Interface names, e.g. 16001 is 1.60.1.
interface=$(sed -n 's/^## Interface: *\([0-9][0-9]*\).*/\1/p' "$TOC")
game_version=$((interface / 10000)).$((interface / 100 % 100)).$((interface % 100))

echo "Releasing $version for game version $game_version (from $last):"
echo "$notes"
[[ -z ${DRY_RUN:-} ]] || exit 0

sed -i "s/^## Version: .*/## Version: $version/" "$TOC"
# The new version goes above the newest one, linked to its changes since the last.
compare="$(gh repo view --json url --jq .url)/compare/$last...v$version"
entry=$(printf '## [%s](%s) - %s\n\n%s' "$version" "$compare" "$(date -u +%Y-%m-%d)" "$notes")
ENTRY=$entry awk '!done && /^## / { print ENVIRON["ENTRY"]; print ""; done = 1 } { print }
	END { if (!done) print ENVIRON["ENTRY"] }' CHANGELOG.md > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md
git add "$TOC" CHANGELOG.md
git commit -m "chore: release $version [skip ci]"
git tag "v$version"
git push --atomic origin HEAD "v$version" # no tag if main moved on meanwhile

# The zip holds GoldBooks/ itself, as tracked in git.
mkdir -p dist
zip=dist/GoldBooks-$version.zip
git archive --format=zip --output="$zip" HEAD GoldBooks

gh release create "v$version" "$zip" --title "$version" --notes "$notes"

if [[ -z ${CURSEFORGE_TOKEN:-} || -z ${CURSEFORGE_PROJECT_ID:-} ]]; then
	echo "::warning::CurseForge settings missing, so $version wasn't uploaded there."
	exit 0
fi
curseforge() {
	curl --fail-with-body --silent --show-error --header "X-Api-Token: $CURSEFORGE_TOKEN" "$@"
}
game_versions=$(curseforge https://wow.curseforge.com/api/game/versions |
	jq --arg name "$game_version" '[.[] | select(.name == $name) | .id]')
if [[ $(jq length <<< "$game_versions") != 1 ]]; then
	echo "::error::CurseForge has no single game version named $game_version."
	exit 1
fi
metadata=$(jq -n --arg notes "$notes" --arg version "$version" --argjson gameVersions "$game_versions" '{
	changelog: $notes,
	changelogType: "markdown",
	displayName: $version,
	gameVersions: $gameVersions,
	releaseType: "release"
}')
curseforge --form-string "metadata=$metadata" --form "file=@$zip" \
	"https://wow.curseforge.com/api/projects/$CURSEFORGE_PROJECT_ID/upload-file"
echo
