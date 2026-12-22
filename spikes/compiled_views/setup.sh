#!/usr/bin/env bash
# usage: spikes/compiled_views/setup.sh DIR
# Copies examples/blog to DIR/blog with its views embedded, writes the
# compiled methods, and makes programs from bin/blog.rb there:
# bin/interpreted.rb (hook.rb alone), bin/compiled.rb, bin/handwritten.rb;
# and bin/compiled5.rb, compiled.rb with five times the methods (build cost only).
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
app=$1/blog
mkdir -p "$1"
rm -rf "$app"
cp -a "$repo/examples/blog" "$app"
rm -rf "$app/build" "$app/dist" "$app/tmp" "$app"/storage/*.sqlite3*
mkdir -p "$app/tmp" "$app/spike"
sed -i "s|path = \"../..\"|path = \"$repo\"|" "$app/spin.toml"
cd "$app"
read -r -a flags <<< "$(spin flags | sed 's/--strict-require//')"
ruby -E UTF-8 "${flags[@]}" bin/gen.rb --embed-views > /dev/null
cp "$repo"/spikes/compiled_views/{hook,compiled,compiled_backend,handwritten}.rb spike/
ruby -E UTF-8 "${flags[@]}" "$repo/spikes/compiled_views/emit.rb" "$app" > spike/compiled_views.rb
ruby -E UTF-8 "${flags[@]}" "$repo/spikes/compiled_views/emit.rb" "$app" 5 > spike/compiled_views5.rb
sed 's/"compiled_views"/"compiled_views5"/' spike/compiled.rb > spike/compiled5.rb
for program in interpreted compiled handwritten compiled5; do
  file=$program
  [ "$program" = interpreted ] && file=hook
  sed "s|^require_relative \"../gen/migrations\"|&\nrequire_relative \"../spike/$file\"|" bin/blog.rb > "bin/$program.rb"
  grep -q "spike/$file" "bin/$program.rb"
done
# The fifth program is bin/interpreted.rb against a copy of the framework in
# which one line differs: helper_call's `case` compares a String, not an
# untyped value (`case name.to_s` was tried first and changed nothing).
mkdir -p "$1/framework"
cp -a "$repo/cybertrain" "$repo/cybertrain.rb" "$1/framework/"
ruby -i -pe 'hit ||= $_.include?("def helper_call(name,"); (hit = false; $_.sub!("case name", "case \"\#{name}\"")) if hit && $_ =~ /^\s+case name$/' \
  "$1/framework/cybertrain/template/helpers.rb"
diff -r "$repo/cybertrain" "$1/framework/cybertrain" || true
cp bin/interpreted.rb bin/stringnames.rb
