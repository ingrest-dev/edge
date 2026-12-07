#!/bin/bash
set -euo pipefail

groups=(
	"lua LUA:openresty/lua-nginx-module STREAM_LUA:openresty/stream-lua-nginx-module RESTY_CORE:openresty/lua-resty-core"
	"luajit LUAJIT:openresty/luajit2"
	"ndk NDK:openresty/ngx_devel_kit"
	"lrucache RESTY_LRUCACHE:openresty/lua-resty-lrucache"
	"resty-string RESTY_STRING:openresty/lua-resty-string"
	"cjson CJSON:openresty/lua-cjson"
	"ngx-brotli BROTLI:google/ngx_brotli"
	"brotli BROTLI_LIB:google/brotli"
	"zstd ZSTD:GetPageSpeed/zstd-nginx-module"
	"geoip2 GEOIP2:leev/ngx_http_geoip2_module"
	"modsecurity MODSECURITY:owasp-modsecurity/ModSecurity-nginx LIBMODSECURITY:owasp-modsecurity/ModSecurity"
)

ids='CVE-[0-9]{4}-[0-9]+|GHSA-[0-9a-z]{4}-[0-9a-z]{4}-[0-9a-z]{4}'
words='\bsecurity\b|vulnerab|overflow|out[- ]of[- ]bounds|use[- ]after[- ]free|double[- ]free|memory corruption|uninitiali|null[- ]pointer|null deref|\bNULL dereference|use of freed|\bleaks?\b|segfault|segmentation fault|crash|memory leak|\bheap\b|\brace\b|bypass|smuggl|denial of service|\bDoS\b|infinite loop'
skip='^(docs|ci|style)(\(.*\))?!?:'
quiet='^(test|tests|chore)(\(.*\))?!?:'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
	echo "$*" >&2
	: >"$work/failed"
}

api() {
	local err path
	for path; do
		[[ $path == -* ]] || break
	done
	err=$(mktemp -p "$work")
	gh api "$@" 2>"$err" && return
	if grep -qE 'HTTP (404|422)' "$err"; then
		return 2
	fi
	fail "gh api $path: $(head -c 200 "$err")"
	return 1
}

pattern() {
	case $1 in
	BROTLI | GEOIP2) echo HEAD ;;
	LUAJIT) echo '^v2\.1-[0-9]{8}$' ;;
	CJSON) echo '^2\.1\.0\.[0-9]+$' ;;
	BROTLI_LIB | MODSECURITY) echo '^v[0-9]+\.[0-9]+\.[0-9]+$' ;;
	LIBMODSECURITY) echo '^v3\.[0-9]+\.[0-9]+$' ;;
	ZSTD) echo '^[0-9]+\.[0-9]+\.[0-9]+$' ;;
	*) echo '^v[0-9]+(\.[0-9]+)+(rc[0-9]+)?$' ;;
	esac
}

newest() {
	local refs tag sha p
	p=$(pattern "$1")
	if [ "$p" = HEAD ]; then
		sha=$(git ls-remote "https://github.com/$2" HEAD | awk '{print $1}') || return 1
		echo "HEAD $sha"
		return
	fi
	refs=$(git ls-remote --tags "https://github.com/$2") || return 1
	printf '%s\n' "$refs" >"$work/refs"
	tag=$(printf '%s\n' "$refs" | sed -n 's|.*refs/tags/\([^^]*\)$|\1|p' | grep -E "$p" | sed 's/rc/~rc/' | sort -V | tail -n 1 | sed 's/~rc/rc/')
	[ -n "$tag" ] || return 1
	sha=$(printf '%s\n' "$refs" | awk -v t="refs/tags/$tag^{}" '$2 == t {print $1}')
	[ -n "$sha" ] || sha=$(printf '%s\n' "$refs" | awk -v t="refs/tags/$tag" '$2 == t {print $1}')
	echo "$tag $sha"
}

pinned_tag() {
	[ -s "$work/refs" ] || return 0
	awk -v s="$1" '$1 == s {sub("refs/tags/", "", $2); sub("\\^\\{\\}$", "", $2); print $2}' "$work/refs" | grep -E "$2" | sort -V | tail -n 1 || true
}

status_of() {
	local s rc=0
	s=$(api "repos/$1/compare/$2...$3" --jq .status) || rc=$?
	case $rc in
	0) echo "$s" ;;
	2) echo unrelated ;;
	*) echo unknown ;;
	esac
}

commits() {
	api --paginate "repos/$1/compare/$2...$3?per_page=100" \
		--jq '.commits[] | [(.parents | length > 1), (.commit.message | split("\n")[0] | if . == "" then "-" else . end), (.commit.message | gsub("[\t\n]"; " "))] | @tsv'
}

review() {
	local merge subject msg found
	while IFS=$'\t' read -r merge subject msg; do
		! grep -qiE "$skip" <<<"$subject" || continue
		found=$(grep -oiE "$ids" <<<"$msg" | sed -E 's/^(cve|ghsa)/\U\1/I' | sort -u | tr '\n' ' ' | sed 's/ $//' || true)
		subject=${subject:0:160}
		if [ -n "$found" ]; then
			printf '%s (%s)\n' "$subject" "$found"
		elif [ "$merge" = false ] && ! grep -qiE "$quiet" <<<"$subject" && grep -qiE "$words" <<<"$subject"; then
			printf '%s\n' "$subject"
		fi
	done
}

untagged() {
	local repo=$1 cur=$2 tag=$3 head base list hits
	head=$(git ls-remote "https://github.com/$repo" HEAD | awk '{print $1}') || { fail "git ls-remote $repo failed"; return 1; }
	[[ "$head" =~ ^[0-9a-f]{40}$ ]] && [ "$head" != "$tag" ] && [ "$head" != "$cur" ] || return 1
	base=$tag
	[ "$(status_of "$repo" "$tag" "$cur")" != ahead ] || base=$cur
	[ "$(status_of "$repo" "$base" "$head")" = ahead ] || return 1
	list=$(commits "$repo" "$base" "$head") || return 1
	hits=$(printf '%s\n' "$list" | review | grep -c .) || return 1
	echo "$head $hits"
}

covered() {
	local pin=${1#v} major p pm same= newer= older=
	major=${pin%%.*}
	[[ $major =~ ^[0-9]+$ ]] || return 1
	for p in $2; do
		[ "$p" != - ] || continue
		p=${p#v}
		[[ $p =~ ^[0-9][0-9.]*$ ]] || return 1
		pm=${p%%.*}
		if [ "$pm" -eq "$major" ]; then
			same=1
			[ "$(printf '%s\n%s\n' "$p" "$pin" | sort -V | tail -n 1)" = "$pin" ] || return 1
		elif [ "$pm" -gt "$major" ]; then
			newer=1
		else
			older=1
		fi
	done
	[ -z "$same" ] || return 0
	[ -z "$newer" ] && [ -n "$older" ]
}

advisories() {
	local repo=$1 cur=$2 pin=$3 list since rc=0 text patched published
	list=$(api --paginate "repos/$repo/security-advisories?state=published&per_page=100" \
		--jq '.[] | ["\(.ghsa_id) \(.cve_id // "") \(.severity): \(.summary)", ([.vulnerabilities[]?.patched_versions // empty | split(",")[] | gsub("^\\s+|\\s+$"; "") | select(test("^v?[0-9][0-9.]*$"))] | join(" ") | if . == "" then "-" else . end), .published_at] | @tsv') || rc=$?
	if [ "$rc" = 2 ]; then
		echo "note: advisories not read"
		return
	fi
	[ "$rc" = 0 ] && [ -n "$list" ] || return 0
	since=$(api "repos/$repo/commits/$cur" --jq .commit.committer.date) || {
		echo "note: advisories not checked, the pinned commit was not found"
		return
	}
	while IFS=$'\t' read -r text patched published; do
		[ "$published" \> "$since" ] || continue
		[ -z "$pin" ] || ! covered "$pin" "$patched" || continue
		echo "advisory published after the pin: \`${text//\`/}\`"
	done <<<"$list"
}

bodies=${BODIES:-$work/bodies}
mkdir -p "$bodies"
for g in "${groups[@]}"; do
	read -r name mods <<<"$g"
	held=
	for m in $mods; do
		if [ -f tools/watch/hold ] && grep -qE "^${m%%:*}( |$)" tools/watch/hold; then
			held=${m%%:*}
		fi
	done
	if [ -n "$held" ]; then
		echo "$held is held in tools/watch/hold: group $name kept" >&2
		continue
	fi
	changed=false
	edits=()
	tags=()
	body=$bodies/$name.md
	: >"$body"
	for m in $mods; do
		arg=${m%%:*}
		repo=${m#*:}
		: >"$work/refs"
		cur=$(sed -n "s/^ARG $arg=//p" Dockerfile)
		out=$(newest "$arg" "$repo") || { echo "no release ref for $repo" >&2; exit 1; }
		read -r tag sha <<<"$out"
		[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "bad sha '$sha' for $repo $tag" >&2; exit 1; }
		[ "$tag" != HEAD ] || tag=${sha:0:12}
		pin=$(pinned_tag "$cur" "$(pattern "$arg")")
		untagged=
		if [ "$tag" != "${sha:0:12}" ] && fixes=$(untagged "$repo" "$cur" "$sha"); then
			read -r head hits <<<"$fixes"
			tag="${head:0:12} (default branch: untagged fixes)"
			sha=$head
			untagged=$hits
		fi
		if [ "$sha" = "$cur" ]; then
			tags+=("${repo#*/} $tag")
			continue
		fi
		status=$(status_of "$repo" "$cur" "$sha")
		if [ "$status" = behind ] || [ "$status" = unknown ]; then
			echo "$repo $tag is $status against the pinned $cur: kept" >&2
			tags+=("${repo#*/} ${cur:0:12}")
			continue
		fi
		tags+=("${repo#*/} $tag")
		edits+=("s/^ARG $arg=.*/ARG $arg=$sha/")
		changed=true
		echo "- [$repo $tag](https://github.com/$repo/compare/$cur...$sha) ($status)" >>"$body"
		[ -z "$untagged" ] || echo "  - no release has these fixes yet; commits that name a CVE, an advisory or a security fix: $untagged" >>"$body"
		advisories "$repo" "$cur" "$pin" | sed 's/^note: /  - note: /; t; s/^/  - check: /' >>"$body"
		rc=0
		list=$(commits "$repo" "$cur" "$sha") || rc=$?
		case $rc in
		0) printf '%s\n' "$list" | review | tr -d '`' | sed 's/^/  - check: `/; s/$/`/' >>"$body" ;;
		2) echo "  - note: commits not listed, the pin and the new commit share no history" >>"$body" ;;
		esac
	done
	$changed || continue
	label=none
	! grep -q '^  - check: ' "$body" || label=security-triage
	printf '%s\t%s\t%s\t' "$name" "$(IFS=,; echo "${tags[*]}" | sed 's/,/, /g')" "$label"
	(IFS=';'; echo "${edits[*]}")
done
if [ -e "$work/failed" ]; then
	echo "GitHub calls failed: no pull request from this run" >&2
	exit 1
fi
