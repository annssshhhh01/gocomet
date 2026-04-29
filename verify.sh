#!/usr/bin/env bash
# verify.sh — fire test cases at a candidate's local server, check the math.
#
# Field-naming agnostic: numeric values are searched recursively in the
# response, so the candidate can use `base_cost`, `baseCost`, `principal`
# — doesn't matter. Only the math is graded.
#
# Usage:
#   ./verify.sh                                   # prompts for endpoint
#   ./verify.sh http://localhost:3000/settlement  # non-interactive
#
# Requires: bash, curl, jq.

set -u

# --------------------------------------------------------------------------
# Endpoint
# --------------------------------------------------------------------------
if [[ $# -ge 1 && -n "$1" ]]; then
  ENDPOINT="$1"
else
  printf '\nEnter the candidate'\''s full settlement-creation endpoint URL.\n'
  printf 'Examples:\n'
  printf '  http://localhost:3000/settlement\n'
  printf '  http://localhost:8080/api/cargo\n'
  printf '  http://127.0.0.1:5000/procurement\n\n'
  printf 'Endpoint: '
  read -r ENDPOINT
fi
[[ -z "${ENDPOINT:-}" ]] && { echo "No endpoint provided. Exiting." >&2; exit 1; }

command -v jq   >/dev/null || { echo "jq is required" >&2; exit 1; }
command -v curl >/dev/null || { echo "curl is required" >&2; exit 1; }

# --------------------------------------------------------------------------
# Style
# --------------------------------------------------------------------------
if [[ -t 1 ]]; then
  NC=$'\033[0m'; RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'
  DIM=$'\033[2m'; BOLD=$'\033[1m'; CYN=$'\033[36m'
else
  NC=""; RED=""; GRN=""; YEL=""; DIM=""; BOLD=""; CYN=""
fi

PASS=0; FAIL=0
FAILED_CASES=()

ppjson() { echo "$1" | jq . 2>/dev/null || echo "$1"; }
indent()  { sed 's/^/  /'; }

# --------------------------------------------------------------------------
# jq helpers (field-naming agnostic)
# --------------------------------------------------------------------------
has_number() {
  local body="$1" expected="$2"
  jq --argjson e "$expected" \
     '[.. | numbers] | any(. == $e)' \
     <<<"$body" 2>/dev/null | grep -q true
}

has_array_of_len() {
  local body="$1" len="$2"
  jq --argjson L "$len" \
     '[.. | arrays | length] | any(. == $L)' \
     <<<"$body" 2>/dev/null | grep -q true
}

# Return the sum of all numbers found in the LARGEST array-of-objects in
# the response — that's almost certainly the installments array. Falls back
# to any array of numbers.
installment_sum() {
  local body="$1"
  jq -r '
    def numeric_sum: [.. | numbers] | add // 0;
    [.. | arrays | select(length > 0)] as $arrs
    | if ($arrs | length) == 0 then "null"
      else
        ($arrs | map(select(.[0] | type == "object"))) as $objarrs
        | if ($objarrs | length) > 0
          then ($objarrs | max_by(length) | numeric_sum | tostring)
          else ($arrs | max_by(length) | numeric_sum | tostring)
          end
      end
  ' <<<"$body" 2>/dev/null
}

approx_eq() {
  awk -v a="$1" -v b="$2" -v t="${3:-0.011}" 'BEGIN{
    d=a-b; if(d<0) d=-d; print (d<t) ? "1":"0"
  }'
}

# --------------------------------------------------------------------------
# Test runner
# --------------------------------------------------------------------------

# Args: name | payload | expect_status (201 or 400) | label=value...
# Labels supported: margin, profit, total, len, sum
run_case() {
  local name="$1" payload="$2" expect_status="$3"; shift 3

  local resp_file code body
  resp_file=$(mktemp)
  code=$(curl -s -o "$resp_file" -w '%{http_code}' \
    -X POST "$ENDPOINT" -H 'Content-Type: application/json' \
    --connect-timeout 5 --max-time 15 \
    -d "$payload")
  body=$(cat "$resp_file"); rm -f "$resp_file"

  local -a expected_facts=()
  local -a findings=()
  local ok=1

  # Status check first
  if [[ "$expect_status" == "400" ]]; then
    expected_facts+=("HTTP 400 (validation error)")
    if [[ "$code" == "400" ]]; then
      findings+=("ok: rejected with 400")
    else
      ok=0
      findings+=("got HTTP $code, expected 400")
    fi
  else
    expected_facts+=("HTTP 201 (or 200) Created")
    if [[ "$code" != "201" && "$code" != "200" ]]; then
      ok=0
      findings+=("got HTTP $code, expected 201/200")
    fi
  fi

  # Math assertions only when status was 2xx
  if [[ $ok -eq 1 && "$expect_status" != "400" ]]; then
    for spec in "$@"; do
      local label="${spec%%=*}" val="${spec#*=}"
      case "$label" in
        margin)
          expected_facts+=("effective margin %: $val (any field name)")
          if has_number "$body" "$val"; then
            findings+=("ok: found $val (margin %)")
          else
            findings+=("missing: $val (effective margin %)"); ok=0
          fi ;;
        profit)
          expected_facts+=("profit amount: $val SAR (any field name)")
          if has_number "$body" "$val"; then
            findings+=("ok: found $val (profit amount)")
          else
            findings+=("missing: $val (profit amount)"); ok=0
          fi ;;
        total)
          expected_facts+=("total payable: $val SAR (any field name)")
          if has_number "$body" "$val"; then
            findings+=("ok: found $val (total payable)")
          else
            findings+=("missing: $val (total payable)"); ok=0
          fi ;;
        len)
          expected_facts+=("installments array of length $val")
          if has_array_of_len "$body" "$val"; then
            findings+=("ok: found array of length $val")
          else
            findings+=("missing: array of length $val (installments)"); ok=0
          fi ;;
        sum)
          expected_facts+=("installments sum exactly to $val")
          local actual_sum
          actual_sum=$(installment_sum "$body")
          if [[ -z "$actual_sum" || "$actual_sum" == "null" ]]; then
            findings+=("could not locate installments array"); ok=0
          elif [[ "$(approx_eq "$actual_sum" "$val")" == "1" ]]; then
            findings+=("ok: installments sum to $actual_sum")
          else
            findings+=("installments sum to $actual_sum, expected $val"); ok=0
          fi ;;
      esac
    done
  fi

  # Output
  if [[ $ok -eq 1 ]]; then
    printf '%sPASS%s  %s\n' "$GRN" "$NC" "$name"
    PASS=$((PASS+1))
  else
    printf '%sFAIL%s  %s\n' "$RED" "$NC" "$name"
    FAIL=$((FAIL+1))
    FAILED_CASES+=("$name")

    printf '\n%s┌── diagnostic: %s ──┐%s\n' "$DIM" "$name" "$NC"

    printf '%sRequest:%s\n' "$BOLD" "$NC"
    printf '  %sPOST %s%s\n' "$CYN" "$ENDPOINT" "$NC"
    ppjson "$payload" | indent

    printf '%sExpected (key-agnostic — values must appear somewhere):%s\n' "$BOLD" "$NC"
    for f in "${expected_facts[@]}"; do
      printf '  %s-%s %s\n' "$GRN" "$NC" "$f"
    done

    printf '%sActual response:%s  %s(HTTP %s)%s\n' "$BOLD" "$NC" "$DIM" "$code" "$NC"
    if [[ -z "$body" ]]; then
      printf '  %s(empty body)%s\n' "$DIM" "$NC"
    else
      ppjson "$body" | indent
    fi

    printf '%sFindings:%s\n' "$BOLD" "$NC"
    for fnd in "${findings[@]}"; do
      if [[ "$fnd" == ok:* ]]; then
        printf '  %s✓%s %s\n' "$GRN" "$NC" "${fnd#ok: }"
      else
        printf '  %s✗%s %s\n' "$RED" "$NC" "$fnd"
      fi
    done
    printf '%s└%s\n\n' "$DIM" "$NC"
  fi
}

# --------------------------------------------------------------------------
# Test cases
# --------------------------------------------------------------------------
echo
printf '%sEndpoint:%s %s\n' "$BOLD" "$NC" "$ENDPOINT"
echo

run_case "1. gold / 4 installments → total 1080" \
  '{"customer_id":"CUST001","base_cost":1000.00,"type":"gold","no_of_installments":4}' \
  201 "margin=8" "profit=80" "total=1080" "len=4" "sum=1080"

run_case "2. wheat / 3 installments → total 345" \
  '{"customer_id":"CUST002","base_cost":300.00,"type":"wheat","no_of_installments":3}' \
  201 "margin=15" "profit=45" "total=345" "len=3" "sum=345"

run_case "3. electronics → default 12% → total 1120" \
  '{"customer_id":"CUST003","base_cost":1000.00,"type":"electronics","no_of_installments":5}' \
  201 "margin=12" "profit=120" "total=1120" "len=5" "sum=1120"

run_case "4. metals + SAVE10 → effective 10.8% → total 1108 (THE TRAP)" \
  '{"customer_id":"CUST004","base_cost":1000.00,"type":"metals","no_of_installments":4,"promotional_code":"SAVE10"}' \
  201 "margin=10.8" "profit=108" "total=1108" "len=4" "sum=1108"

run_case "5. wheat + SAVE20 → effective 12% → total 560" \
  '{"customer_id":"CUST005","base_cost":500.00,"type":"wheat","no_of_installments":6,"promotional_code":"SAVE20"}' \
  201 "margin=12" "profit=60" "total=560" "len=6" "sum=560"

run_case "6. rounding: gold 99.99 / 7 → sum exactly 107.99" \
  '{"customer_id":"CUST007","base_cost":99.99,"type":"gold","no_of_installments":7}' \
  201 "len=7" "sum=107.99"

run_case "7a. negative base_cost → 400" \
  '{"customer_id":"X","base_cost":-100,"type":"gold","no_of_installments":4}' 400

run_case "7b. zero base_cost → 400" \
  '{"customer_id":"X","base_cost":0,"type":"gold","no_of_installments":4}' 400

run_case "7c. base_cost is a string → 400" \
  '{"customer_id":"X","base_cost":"one thousand","type":"gold","no_of_installments":4}' 400

run_case "7d. installments=13 → 400" \
  '{"customer_id":"X","base_cost":1000,"type":"gold","no_of_installments":13}' 400

run_case "7e. installments=1 → 400" \
  '{"customer_id":"X","base_cost":1000,"type":"gold","no_of_installments":1}' 400

run_case "7f. unknown promo code → 400" \
  '{"customer_id":"X","base_cost":1000,"type":"gold","no_of_installments":4,"promotional_code":"FREELUNCH"}' 400

run_case "7g. missing customer_id → 400" \
  '{"base_cost":1000,"type":"gold","no_of_installments":4}' 400

# --------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------
echo
printf '%s════════════════════════════════════════%s\n' "$DIM" "$NC"
printf '%sPASS:%s %d   %sFAIL:%s %d\n' "$GRN" "$NC" "$PASS" "$RED" "$NC" "$FAIL"
if [[ $FAIL -gt 0 ]]; then
  printf '\n%sFailed cases:%s\n' "$BOLD" "$NC"
  for c in "${FAILED_CASES[@]}"; do
    printf '  %s•%s %s\n' "$RED" "$NC" "$c"
  done
  exit 1
fi
exit 0
