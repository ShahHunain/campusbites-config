#!/usr/bin/env bash
# End-to-end check of a running CampusBites (local, dev or prod). Needs only bash and curl.
#
#   bash scripts/smoke-test.sh http://localhost:8080
#   ADMIN_PASSWORD='your-terraform-admin-password' bash scripts/smoke-test.sh http://dev.SERVER_IP.sslip.io
#   SMOKE_READONLY=1 bash scripts/smoke-test.sh http://app.SERVER_IP.sslip.io     (prod: only looks, creates nothing)
#
# Logins use the demo accounts, which exist only in local and dev. The admin password defaults to the local demo one.
set -uo pipefail
BASE="${1:-}"
[ -n "$BASE" ] || { echo "Usage: $0 <base-url>   for example: $0 http://localhost:8080"; exit 2; }
BASE="${BASE%/}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-Admin@12345}"
JAR_S=$(mktemp); JAR_A=$(mktemp); OUT=$(mktemp)
trap 'rm -f "$JAR_S" "$JAR_A" "$OUT"' EXIT
FAILED=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAILED: $1"; [ -n "${2:-}" ] && echo "          hint: $2"; FAILED=1; }
# code <curl args...>  -> prints the HTTP status, body goes to $OUT
code() { local c; c=$(curl -s -m 15 -o "$OUT" -w '%{http_code}' "$@" 2> /dev/null); echo "${c:-000}"; }

echo "Smoke test against $BASE"

C=$(code "$BASE/api/info")
if [ "$C" = "200" ]; then
  VER=$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' "$OUT"); ENVN=$(sed -n 's/.*"environment":"\([^"]*\)".*/\1/p' "$OUT")
  ok "API answers (version $VER, environment $ENVN)"
else
  bad "API did not answer (HTTP $C)" "check the address, then run doctor.sh on the server"
  echo "Stopping here: nothing else can work."; exit 1
fi

C=$(code "$BASE/")
if [ "$C" = "200" ] && grep -q "CampusBites" "$OUT"; then ok "frontend page is served"; else bad "frontend page problem (HTTP $C)" "the frontend pod may not be ready"; fi

C=$(code "$BASE/api/menu")
COUNT=$(grep -o '"id":' "$OUT" | wc -l | tr -d ' ')
if [ "$C" = "200" ] && [ "$COUNT" -gt 0 ]; then ok "menu has $COUNT items"; else bad "menu is empty or failed (HTTP $C)" "the setup job may not have run: look at its log with doctor.sh"; fi

if [ "${SMOKE_READONLY:-0}" = "1" ]; then
  echo "(read-only mode: logins and orders skipped)"
else
  C=$(code -c "$JAR_S" -X POST "$BASE/api/auth/login" -H 'Content-Type: application/json' -d '{"email":"student@campusbites.local","password":"Student@12345"}')
  if [ "$C" = "200" ]; then ok "demo student can log in"; else bad "demo student login failed (HTTP $C)" "demo users exist only in local and dev. For prod use SMOKE_READONLY=1"; fi

  C=$(code -b "$JAR_S" -X POST "$BASE/api/orders" -H 'Content-Type: application/json' -d '{"items":[{"menuItemId":1,"quantity":1}]}')
  ID=$(sed -n 's/^{"data":{"id":\([0-9]*\).*/\1/p' "$OUT")
  if [ "$C" = "201" ] && [ -n "$ID" ]; then ok "student placed order #$ID"; else bad "placing an order failed (HTTP $C)" "if the login step passed, send the doctor.sh report"; ID=""; fi

  C=$(code -c "$JAR_A" -X POST "$BASE/api/auth/login" -H 'Content-Type: application/json' -d "{\"email\":\"admin@campusbites.local\",\"password\":\"$ADMIN_PASSWORD\"}")
  if [ "$C" = "200" ]; then
    ok "admin can log in"
    if [ -n "$ID" ]; then
      C=$(code -b "$JAR_A" -X PATCH "$BASE/api/orders/$ID/status" -H 'Content-Type: application/json' -d '{"status":"preparing"}')
      if [ "$C" = "200" ]; then ok "admin moved the order to preparing"; else bad "admin could not change the order (HTTP $C)"; fi
    fi
    C=$(code -b "$JAR_A" "$BASE/api/admin/summary")
    if [ "$C" = "200" ]; then ok "admin summary works"; else bad "admin summary failed (HTTP $C)"; fi
    C=$(code -b "$JAR_S" "$BASE/api/admin/summary")
    if [ "$C" = "403" ]; then ok "student is blocked from admin endpoints"; else bad "student reached an admin endpoint (HTTP $C)" "this would be a real security problem: tell the team"; fi
  else
    bad "admin login failed (HTTP $C)" "the admin password is the one in your terraform.tfvars. Run it again with: ADMIN_PASSWORD='that-password' bash scripts/smoke-test.sh $BASE"
  fi
fi

echo
if [ "$FAILED" = "0" ]; then echo "All checks passed."; else echo "Some checks FAILED (see above)."; fi
exit "$FAILED"
