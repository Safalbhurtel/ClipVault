#!/usr/bin/env bash
# From the repository root, after flutter pub get in apps/clipvault.
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || fail 'Expected Linux x64'
[[ -f apps/clipvault/.dart_tool/package_config.json ]] || fail 'Run flutter pub get in apps/clipvault first'

dist="$PWD/dist"
archive="$dist/ClipVault-linux-x64.tar.xz"
mkdir -p "$dist"
rm -f "$archive"
work=$(mktemp -d "$dist/.linux.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd apps/clipvault
symbols="$PWD/build/symbols/linux-x64"
flutter build linux --release --no-pub --target-platform=linux-x64 --split-debug-info="$symbols"
compgen -G "$symbols/*.symbols" >/dev/null || fail "Missing split debug info in $symbols"

# Stage the entire relocatable install tree. Never strip Flutter, Dart AOT,
# plugins or assets; keep even the original CMake executable intact.
bundle="$work/ClipVault"
cp -a build/linux/x64/release/bundle "$bundle"
shopt -s nullglob nocaseglob globstar
runners=("$bundle"/[Cc]lip[Vv]ault)
(( ${#runners[@]} == 1 )) || fail 'Expected one ClipVault runner in the Linux bundle'
runner=${runners[0]}
[[ -f $runner && -x $runner && ! -L $runner ]] || fail "Invalid runner: $runner"
for file in data/icudtl.dat data/flutter_assets/assets/mark.png lib/libapp.so lib/libflutter_linux_gtk.so; do
  [[ -s $bundle/$file ]] || fail "Missing or empty bundle file: $file"
done
readelf -h "$runner" >/dev/null
strip --strip-unneeded "$runner"

# ldd can exit 0 with unresolved libraries. No LD_LIBRARY_PATH workaround:
# the executable's own RUNPATH must find the packaged engine.
unset LD_LIBRARY_PATH
for file in "$runner" "$bundle"/lib/**/*.so*; do
  [[ -f $file ]] || continue
  dynamic=$(LC_ALL=C readelf -d "$file")
  # Some Dart AOT objects have no DT_NEEDED entries and ldd rejects them.
  if [[ $file != "$runner" && $dynamic != *'(NEEDED)'* ]]; then continue; fi
  echo "Checking ${file#"$bundle/"}"
  if ! deps=$(LC_ALL=C ldd "$file" 2>&1) || [[ $deps == *'not found'* ]]; then
    echo "$deps" >&2
    fail "Unresolved dependencies: $file"
  fi
done

# Check the application PID, not the display or D-Bus wrapper's lifetime.
# An early exit (even status 0) or a hung harness must fail the job.
GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a -s '-screen 0 1440x900x24' \
  dbus-run-session -- timeout -k 3s 25s bash -euc '
    "$1" &
    pid=$!
    sleep 8
    kill -0 "$pid" || { echo "::error::Linux runner exited early" >&2; exit 1; }
    kill "$pid"
    wait "$pid" || [[ $? == 143 ]]
  ' smoke "$runner"
echo 'Linux: runner survived 8 seconds under Xvfb.'

tar -C "$work" -cJf "$work/bundle.tar.xz" ClipVault
tar -C "$work" -dJf "$work/bundle.tar.xz"
mv "$work/bundle.tar.xz" "$archive"
echo "Created $archive; split debug info remains in $symbols"
