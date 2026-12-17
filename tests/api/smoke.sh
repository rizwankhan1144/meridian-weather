#!/usr/bin/env bash
# API smoke tests. Usage: tests/api/smoke.sh http://host:port
set -u
BASE="${1:-http://localhost:8081}"
pass=0; fail=0
check() { # name expected_code actual_code
  if [ "$2" = "$3" ]; then echo "PASS  $1 ($3)"; pass=$((pass+1));
  else echo "FAIL  $1 (expected $2, got $3)"; fail=$((fail+1)); fi
}
code() { curl -s -o /dev/null -w "%{http_code}" "$@"; }
J=(-H "Accept: application/json" -H "Content-Type: application/json")

check "frontend serves index.html"         200 "$(code "$BASE/")"
check "frontend SPA fallback (/login)"     200 "$(code "$BASE/login")"
check "frontend health endpoint"           200 "$(code "$BASE/healthz")"
check "weather requires JWT"               401 "$(code "${J[@]}" "$BASE/api/weather?city=Lahore")"
check "profile requires JWT"               401 "$(code "${J[@]}" "$BASE/api/profile")"
check "401 (not 500) without Accept header" 401 "$(code "$BASE/api/profile")"
check "login validates input"              422 "$(code "${J[@]}" -X POST -d '{}' "$BASE/api/login")"
check "register validates input"           422 "$(code "${J[@]}" -X POST -d '{"email":"bad"}' "$BASE/api/register")"
check "login rejects bad credentials"      401 "$(code "${J[@]}" -X POST -d '{"email":"nobody@gmail.com","password":"Wrong#Pass1"}' "$BASE/api/login")"
check "unknown API route returns 404"      404 "$(code "${J[@]}" "$BASE/api/does-not-exist")"

echo "----"; echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
