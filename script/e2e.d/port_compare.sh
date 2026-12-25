# shellcheck shell=bash
# `cybertrain port --compare` in the application's directory, for
# script/e2e-legs: that the command gets the application running by itself
# (gen, the migrations on a copy of the recorded database, the server) and sees
# what it answers. The recording is written here: the health check, against an
# empty database, answered as the application answers it and then not. What the
# comparison does with real answers is in test/cruby/port_compare.rb and
# port_differ.rb.

# `port_recording DIR BODY`
port_recording() {
  local dir=$1 body=$2
  mkdir -p "$dir"
  : > "$dir/start.sqlite3"
  cat > "$dir/recording.json" <<JSON
{"version":1,"rails":"8.1","asset_prefix":"/assets","session_cookie":"_blog_session","database":"start.sqlite3",
 "database_note":"","routes":[{"verb":"GET","pattern":"/up","action":"rails/health#show"}]}
JSON
  cat > "$dir/exchanges.jsonl" <<JSON
{"n":1,"at":1767225600.5,"client":"a1","overlapped":false,"request":{"method":"GET","path":"/up","query":[],"headers":{"Host":"localhost:3000"},"cookies":[],"body":null},"filtered":[],"route":{"action":"rails/health#show","pattern":"/up"},"error":null,"response":{"status":200,"headers":[["content-type","text/plain; charset=utf-8"],["x-content-type-options","nosniff"],["x-frame-options","SAMEORIGIN"],["cache-control","no-store"],["content-security-policy","default-src 'self'; img-src 'self' data:; script-src 'self' 'nonce-a'; style-src 'self' 'nonce-a'"],["permissions-policy","camera=(), microphone=(), geolocation=()"]],"body":"$body","base64":null,"sha256":null,"size":2}}
JSON
}

port_compare() {
  local dir out status
  dir=$(e2e_workdir port-compare)
  port_recording "$dir/same" ok
  out=$(cybertrain port --compare "$dir/same") || { echo "$out"; fail "port --compare: a difference where there is none"; }
  expect_contains "port --compare" "**No unexplained difference in 1 request.**" "$out"
  port_recording "$dir/other" no
  status=0
  out=$(cybertrain port --compare "$dir/other") || status=$?
  expect_equal "port --compare's exit status for a difference" 1 "$status"
  expect_contains "port --compare" "cybertrain: ok" "$out"
  rm -rf "$dir"
}
