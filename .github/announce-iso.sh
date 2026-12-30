#!/bin/bash
# Announces the newest ISO on the download server to Discord, once.
# The GitHub release of each ISO is how we know it was already announced.
set -euo pipefail

DOWNLOAD_URL="${DOWNLOAD_URL:-https://download.unios-project.eu}"
: "${DISCORD_WEBHOOK:?The DISCORD_ANNOUNCEMENTS_WEBHOOK secret is not set}"

# Only release names, so test ISOs are ignored. The 10 minutes are for an ISO
# that is still being copied.
iso=$(curl -fsS --retry 3 -H "Accept: application/json" "$DOWNLOAD_URL/" | jq -c '
    [.[] | select(.name | test("^UniOS-[0-9]{4}\\.[0-9]{2}\\.[0-9]{2}-x86_64\\.iso$"))
         | select((.mod_time | sub("\\.[0-9]+"; "") | fromdateiso8601) < now - 600)]
    | max_by(.name) // empty')

if [ -z "$iso" ]; then
    echo "No ISO found"
    exit 0
fi

name=$(jq -r .name <<< "$iso")
version=${name#UniOS-}
version=${version%-x86_64.iso}
size=$(jq -r '.size / 1073741824 * 10 | round / 10' <<< "$iso")
link="$DOWNLOAD_URL/$name"

# post <title> [ping], with "everyone" as the ping it mentions @everyone
post() {
    jq -n --arg title "$1" --arg ping "${2:-}" --arg link "$link" --arg size "$size" '{
        content: (if $ping == "everyone" then "@everyone" else "" end),
        allowed_mentions: {parse: (if $ping == "everyone" then ["everyone"] else [] end)},
        embeds: [{
            title: $title,
            url: $link,
            color: 11432870,
            description: ([
                "**New release!** A new UniOS ISO is out.",
                "**[Download](\($link))** (\($size) GB) · [Install guide](https://docs.unios-project.eu/install-guide/)",
                "",
                "**Νέα έκδοση!** Κυκλοφόρησε νέο ISO του UniOS.",
                "**[Λήψη](\($link))** (\($size) GB) · [Οδηγός εγκατάστασης](https://docs.unios-project.eu/el/install-guide/)"
            ] | join("\n"))
        }]
    }' | curl -fsS -o /dev/null -H "Content-Type: application/json" -d @- "$DISCORD_WEBHOOK"
}

if [ "${TEST:-false}" = true ]; then
    post "[Test] UniOS $version"
    echo "Posted a test for $version"
    exit 0
fi

# Listing instead of "gh release view", so a GitHub error stops the script
# and doesn't look like a missing release.
releases=$(gh release list --limit 1000 --json tagName --jq '.[].tagName')
if grep -qxF "$version" <<< "$releases"; then
    echo "$version is already announced"
    exit 0
fi

gh release create "$version" --title "UniOS $version" --notes "[Download $name]($link)"
if ! post "UniOS $version" everyone; then
    # Next run tries again
    gh release delete "$version" --yes --cleanup-tag
    exit 1
fi
echo "Announced $version"
