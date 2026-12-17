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

team=$(cf zero-trust organization get -q | jq -er '.auth_domain')
otp=$(cf zero-trust identity-providers list -q | jq -er '.[] | select(.type == "onetimepin") | .id')
protected=$(cf zero-trust access applications list -q |
  jq -er --arg otp "$otp" '.[] | select(.type == "self_hosted" and .allowed_idps == [$otp]
    and (.policies | length) == 1 and .policies[0].decision == "allow"
    and .policies[0].include == [{"email":{"email":"jd@jandrly.cz"}}])
    | .destinations[].uri')

check_access() {
  local host=$1 path=${2:-/} result
  result=$(probe "https://$host$path")
  [[ $result == "302|https://$team/cdn-cgi/access/login/$host?"* ]] || fail "$host$path lacks Access redirect"
  if [[ $host == *.onmac.io ]]; then
    [[ $result == *'|noindex, nofollow' ]] || fail "missing noindex on $host$path"
  fi
}

for site in hub quake quake1 quake2 quake3 quake4 quakelive; do
  host=$site.onmac.io
  if [[ $site == hub ]]; then host=onmac.io; fi
  pages=onmac-$site.pages.dev
  check_dns "$host" "$pages"
  project=$(cf pages get "onmac-$site" -q)
  jq -e --arg host "$host" '.production_branch == "main" and (.domains | index($host) != null)
    and .canonical_deployment.latest_stage.status == "success"' <<<"$project" >/dev/null ||
    fail "Pages deployment or domain for $host"

  if [[ $site == hub ]]; then
    [[ $(probe https://onmac.io/) == '200||' ]] || fail "unexpected apex response"
    echo "OK onmac.io 200"
    continue
  fi

  for destination in "$host" "$pages" "*.$pages"; do
    grep -Fxq "$destination" <<<"$protected" || fail "missing Jan-only PIN policy for $destination"
  done
  deployment=$(jq -er '.canonical_deployment.url' <<<"$project")
  [[ $deployment == https://*."$pages" ]] || fail "unexpected deployment URL for $site"
  check_access "$host"
  check_access "$host" /robots.txt
  check_access "$pages"
  check_access "${deployment#https://}"
  echo "OK $host Access, Pages and noindex"
done

cf r2 buckets domains custom get media.onmac.io --bucket-name onmac-media -q |
  jq -e '.enabled and .status.ownership == "active" and .status.ssl == "active"' >/dev/null ||
  fail "R2 domain for onmac-media"
cf r2 buckets cors get onmac-media -q |
  jq -e '(.rules | length) == 1 and (.rules[0].allowed |
    (.methods | sort) == ["GET","HEAD"] and (.origins | sort) == ["https://*.onmac.io","https://onmac.io"])' >/dev/null ||
  fail "R2 CORS policy"
for origin in https://onmac.io https://quake.onmac.io; do
  result=$(request -X OPTIONS -H "Origin: $origin" -H 'Access-Control-Request-Method: HEAD' \
    -o /dev/null -w '%{response_code}|%header{access-control-allow-origin}' https://media.onmac.io/check)
  [[ $result == "204|$origin" ]] || fail "media.onmac.io CORS preflight for $origin"
done
echo "OK media.onmac.io R2 and CORS"
