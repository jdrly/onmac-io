#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

zone=$(cf zones list -q --name onmac.io | jq -er 'select(length == 1) | .[0] | select(.status == "active") | .id')
for setting in ssl:strict always_use_https:on automatic_https_rewrites:on min_tls_version:1.2 tls_1_3:on brotli:on http3:on; do
  value=$(cf zones settings get "${setting%:*}" -q -z "$zone" | jq -er '.value')
  [[ $value == "${setting#*:}" ]] || fail "expected $setting, got $value"
  echo "OK $setting"
done

records=$(cf dns records list -q -z "$zone" --type CNAME --per-page 100)
check_dns() {
  jq -e --arg host "$1" --arg target "$2" '
    any(.[]; .name == $host and .content == $target and .proxied == true)
  ' <<<"$records" >/dev/null || fail "expected proxied CNAME $1 -> $2"
}

cf rulesets entrypoint get http_request_dynamic_redirect -q -z "$zone" |
  jq -e 'any(.rules[]; .enabled and .action == "redirect" and .expression == "http.host eq \"www.onmac.io\"" and
    (.action_parameters.from_value | .status_code == 301 and .preserve_query_string))' >/dev/null ||
  fail "missing www redirect rule"

request() {
  curl -sS --max-time 20 --doh-url https://cloudflare-dns.com/dns-query "$@"
}

probe() {
  request -o /dev/null -w '%{response_code}|%header{location}|%header{x-robots-tag}' "$1"
}

check_dns www.onmac.io onmac.io
for uri in '/' '/preview/check?a=1&b=2'; do
  result=$(probe "https://www.onmac.io$uri")
  [[ $result == "301|https://onmac.io$uri|" ]] || fail "www$uri returned $result"
done
echo "OK www redirect preserves path and query"

access_login='^302\|https://[a-zA-Z0-9-]+\.cloudflareaccess\.com/cdn-cgi/access/login/'
for site in hub quake quake1 quake2 quake3 quake4 quakelive; do
  host=$site.onmac.io
  if [[ $site == hub ]]; then host=onmac.io; fi
  check_dns "$host" "onmac-$site.pages.dev"
  cf pages get "onmac-$site" -q |
    jq -e --arg host "$host" '.production_branch == "main" and (.domains | index($host) != null)' >/dev/null ||
    fail "Pages project or custom domain for $host"

  result=$(probe "https://$host/")
  if [[ $site == hub ]]; then
    [[ $result == '200||' ]] || fail "$host returned $result"
  elif [[ $result =~ $access_login"$host"[?\|] ]]; then
    echo "OK $host redirects to Access"
    continue
  elif [[ $result == '200||noindex, nofollow' ]]; then
    robots=$(request -f "https://$host/robots.txt")
    awk '
      tolower($1) == "user-agent:" { all = ($2 == "*") }
      all && tolower($1) == "disallow:" && $2 == "/" { blocked = 1 }
      END { exit !blocked }
    ' <<<"${robots//$'\r'/}" || fail "$host lacks Disallow: / for User-agent: *"
  elif [[ $result != '302|https://onmac.io/|noindex, nofollow' ]]; then
    fail "$host returned $result"
  fi
  echo "OK $host $result"
done
