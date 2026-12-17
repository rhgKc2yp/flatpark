#!/usr/bin/env bash
set -euo pipefail

release="$(curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
  https://api.github.com/repos/freedomofpress/dangerzone/releases/latest)"
version="$(jq -er '.tag_name | ltrimstr("v") | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<< "$release")"
repo=https://packages.freedom.press/apt-tools-prod
url="$repo/pool/main/d/dangerzone/dangerzone_${version}_amd64.deb"
curl -fsSIL "$url" >/dev/null
jq -e --arg version "$version" --arg url "$url" '{
  version: $version, releaseDate: (.published_at | split("T")[0]), releaseUrl: .html_url,
  sources: [{filename: "dangerzone.deb", arch: "x86_64", url: $url}]
}' <<< "$release"
