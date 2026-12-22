#!/usr/bin/env bash
# usage: spikes/compiled_views/build.sh DIR PROGRAM
# Compiles DIR/blog/bin/PROGRAM.rb (setup.sh) as `spin build` does, to
# DIR/blog/out/PROGRAM; the compiler's own timings go to DIR/PROGRAM.timing and
# the CPU seconds of the whole build (all its processes) to stdout.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
dir=$(cd "$1" && pwd)
cd "$dir/blog"
mkdir -p out
flags=$(spin flags)
[ "$2" = stringnames ] && flags=${flags//-I $repo/-I $dir\/framework}
TIMEFORMAT="$2: %U s user, %S s system, %R s wall"
# shellcheck disable=SC2086
time spinel $flags "bin/$2.rb" -o "out/$2" --timing > "$dir/$2.timing" 2>&1
stat -c '%n %s bytes' "out/$2"
