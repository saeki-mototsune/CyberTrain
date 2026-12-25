# script/auth-e2e's agent-tokens scenario, sourced after auth_served.sh:
# `generate agent_tokens` over the served scenarios' app, then its page, a
# program's requests with the token it shows, an MCP client's (mcp_client.sh),
# and its commands on the served binary. The functions share
# run_agent_tokens's locals ($raw is the page's token), as auth_served.sh's do.

# shellcheck shell=bash

# The second generator, whose second run and whose `generate
# authentication` again change nothing.
tokens_generate() {
  step "generate agent_tokens"
  cybertrain generate agent_tokens > tokens.log || { cat tokens.log >&2; fail "generate agent_tokens"; }
  # Beside the scaffold's actions, one for admins, which the token's user is
  # not.
  awk '$0 == "  resources :products" {
    print "  resources :products, agent: true"
    print "  namespace :admin do |admin|"
    print "    admin.resources :products, only: [:index], agent: [:index]"
    print "  end"
    next
  } { print }' config/routes.rb > routes.new
  mv routes.new config/routes.rb
  grep -q '^  resources :products, agent: true$' config/routes.rb || fail "no products route to open"
  mkdir -p app/controllers/admin
  cat > app/controllers/admin/products_controller.rb <<'RUBY'
module Admin
  class ProductsController < ApplicationController
    before_action :require_admin

    def index
      render json: Product.all.to_a.map(&:as_json)
    end
  end
end
RUBY
  cp -R . ../before
  cybertrain generate agent_tokens > /dev/null || fail "generate agent_tokens again"
  cybertrain generate authentication --force > /dev/null || fail "generate authentication after agent_tokens"
  diff -r ../before . || fail "running the generators again changed the app"
  rm -r ../before
}

# A user signs in, and gets a token for the password alone; the page shows
# it once and the log never has it.
tokens_page() {
  local page token status
  step "/account/agent_tokens"
  ./shop user ann@example.com pw-pw-pw-pw > /dev/null || fail "./shop user"
  jar="$PWD/cookies.txt"
  page=$(curl -fsS -c "$jar" -b "$jar" "$base/session/new")
  token=$(form_token "$page")
  expect_equal "POST /session" "303 $base/" \
    "$(post_status "$jar" "$base/session" "authenticity_token=$token" "email_address=ann@example.com" "password=pw-pw-pw-pw")"
  page=$(curl -fsS -c "$jar" -b "$jar" "$base/account/agent_tokens")
  expect_contains "GET /account/agent_tokens" "You have no tokens." "$page"
  token=$(form_token "$page")
  status=$(curl -sS -D tokens.h -o tokens.html -w '%{http_code}' -c "$jar" -b "$jar" \
    --data-urlencode "authenticity_token=$token" --data-urlencode "agent_token[name]=laptop" \
    --data-urlencode "agent_token[days]=30" --data-urlencode "agent_token[current_password]=pw-pw-pw-pw" \
    "$base/account/agent_tokens")
  expect_equal "POST /account/agent_tokens" "201" "$status"
  expect_header "POST /account/agent_tokens" '^cache-control: no-store' tokens.h
  raw=$(grep -o 'ctat_[1-9A-HJ-NP-Za-km-z]\{32\}' tokens.html | head -n 1)
  [ -n "$raw" ] || fail "POST /account/agent_tokens: the page shows no token"
  if grep -qF "$raw" tokens.h; then fail "the token is in the answer's headers"; fi
  page=$(curl -fsS -c "$jar" -b "$jar" "$base/account/agent_tokens")
  expect_contains "GET /account/agent_tokens" "laptop" "$page"
  case "$page" in *"$raw"*) fail "the page shows the token a second time" ;; esac
  if grep -qF "$raw" "$SERVER_LOG"; then fail "the token is in the server log"; fi
}

# A program's request: METHOD PATH TOKEN [JSON], its status printed, its
# answer left in agent.h and agent.json. No cookie goes with it.
agent_status() {
  local args=(-H "Authorization: Bearer $3")
  if [ $# -gt 3 ]; then args+=(-H "Content-Type: application/json" --data-binary "$4"); fi
  curl -sS -X "$1" -D agent.h -o agent.json -w '%{http_code}' "${args[@]}" "$base$2"
}

# What `agent: true` opens to the page's token ($raw), and to no other.
tokens_program() {
  local made
  step "a program's requests"
  expect_equal "POST /products with a token" "201" \
    "$(agent_status POST /products "$raw" '{"product":{"name":"Made by a program"}}')"
  expect_contains "POST /products with a token" '"name":"Made by a program"' "$(cat agent.json)"
  made=$(sed -n 's/^[Ll]ocation: *\(\/products\/[0-9]*\).*/\1/p' agent.h)
  [ -n "$made" ] || fail "POST /products with a token: no Location in $(cat agent.h)"
  expect_equal "GET $made with a token" "200" "$(agent_status GET "$made" "$raw")"
  expect_contains "GET $made with a token" "Made by a program" "$(cat agent.json)"
  expect_equal "POST /products, an unknown argument" "422" \
    "$(agent_status POST /products "$raw" '{"product":{"nom":"x"}}')"
  expect_equal "DELETE $made, which is not open" "404" "$(agent_status DELETE "$made" "$raw")"
  expect_equal "GET /openapi.json with a token" "200" "$(agent_status GET /openapi.json "$raw")"
  expect_contains "GET /openapi.json with a token" '"operationId":"products_create"' "$(cat agent.json)"
  expect_equal "POST /products with a made-up token" "401" \
    "$(agent_status POST /products ctat_11111111111111111111111111111111 '{"product":{"name":"No"}}')"
  expect_header "POST /products with a made-up token" '^www-authenticate: Bearer realm="shop"' agent.h
  expect_equal "GET /openapi.json without a token" "401" \
    "$(curl -sS -o /dev/null -w '%{http_code}' "$base/openapi.json")"
  # Without a token a write is a browser's, whose form token is missing.
  expect_equal "POST /products without a token" "403" \
    "$(curl -sS -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
      --data-binary '{"product":{"name":"No"}}' "$base/products")"
  if grep -qF "$raw" "$SERVER_LOG"; then fail "the token is in the server log"; fi
}

# The same tools at /mcp, called by an official SDK.
tokens_mcp() {
  step "an MCP client's requests"
  expect_equal "GET /mcp" "405" "$(agent_status GET /mcp "$raw")"
  mcp_client_check "$base/mcp" "$raw" '{
    "collection": "products", "create": {"name": "Made in {era}"}, "update": {"name": "Changed in {era}"},
    "others": ["admin_products_list"], "refused": {"tool": "admin_products_list", "text": "Not Found."}
  }'
  if grep -qF "$raw" "$SERVER_LOG"; then fail "the token is in the server log"; fi
}

# list and revoke what the page issued, which ends it, then issue one here.
tokens_command() {
  local out id
  step "./shop agent_token:..."
  out=$(./shop agent_token:list ann@example.com) || fail "agent_token:list"
  expect_contains "agent_token:list" "last used 20" "$out"
  expect_contains "agent_token:list" ": laptop" "$out"
  id=${out%% *}
  expect_equal "agent_token:revoke" "revoked $id: laptop" "$(./shop agent_token:revoke "$id")"
  expect_equal "GET /products with a revoked token" "401" "$(agent_status GET /products "$raw")"
  expect_equal "agent_token:list, revoked" "" "$(./shop agent_token:list ann@example.com)"
  out=$(./shop agent_token:issue ann@example.com "nightly report" 7) || fail "agent_token:issue"
  printf '%s\n' "$out" | tail -n 1 | grep -q '^ctat_[1-9A-HJ-NP-Za-km-z]\{32\}$' || fail "agent_token:issue printed no token"
}
