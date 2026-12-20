#!/bin/bash
set -euo pipefail
script=$(realpath scripts/publish.sh)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir bin stage indexes
touch mikesolar.pub
pkg=app-1-1-x86_64.pkg.tar.zst
echo test > "stage/$pkg"
echo signature > "stage/$pkg.sig"
for kind in db files; do
    for suffix in '' .sig .tar.gz .tar.gz.sig; do
        echo fixture > "indexes/mikesolar.$kind$suffix"
    done
done
cat > bin/rclone <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$LOG"
if [[ "${FAIL_PAYLOAD:-0}" == 1 && "$1" == copy ]]; then exit 5; fi
STUB
chmod +x bin/rclone
export PATH="$tmp/bin:$PATH" LOG="$tmp/calls" R2_BUCKET=fixture
bash "$script" stage indexes
test "$(wc -l < "$LOG")" -eq 10
head -1 "$LOG" | grep -F 'copy --checksum stage/ r2:fixture/pacman/x86_64'
tail -1 "$LOG" | grep -F 'copyto --checksum indexes/mikesolar.db r2:fixture/pacman/x86_64/mikesolar.db'
! grep -Eq '^sync ' "$LOG"
: > "$LOG"
if FAIL_PAYLOAD=1 bash "$script" stage indexes; then exit 1; fi
test "$(wc -l < "$LOG")" -eq 1
: > "$LOG"
rm "stage/$pkg.sig"
if bash "$script" stage indexes; then exit 1; fi
test ! -s "$LOG"
