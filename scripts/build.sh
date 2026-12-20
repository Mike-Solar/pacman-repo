#!/bin/bash
# 在 archlinux 容器中：上游版本检查（不碰 AUR）→ vendored PKGBUILD 构建 → GPG 签名 → 同步 R2
set -euo pipefail
export PACKAGER="sunyu (mikesolar pacman repo) <Mike-Solar@users.noreply.github.com>"
KEYID=62D63E707B5BA921

pacman -Syu --noconfirm --needed base-devel git python sudo rclone gnupg pacman-contrib >/dev/null
: > failed.txt
: > published-list.txt
if [ "${RESIGN_ALL:-0}" != "true" ]; then
    python3 scripts/update.py
    if [ ! -s build-list.txt ]; then
        echo "全部最新，无事发生"
        exit 0
    fi
fi
useradd -m builder
echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder

# GPG：导入私钥到 builder 和 root，预设口令到 gpg-agent（makepkg --sign 和 repo-add -s 非交互用）
import_key() {  # $1 = 以谁的身份执行
    echo "$GPG_PRIVATE_KEY" | runuser -u "$1" -- gpg --batch --import 2>/dev/null || \
      { [ "$1" = root ] && echo "$GPG_PRIVATE_KEY" | gpg --batch --import; }
    runuser -u "$1" -- bash -c '
        echo allow-preset-passphrase >> ~/.gnupg/gpg-agent.conf
        gpgconf --reload gpg-agent 2>/dev/null || true
        grip=$(gpg --list-secret-keys --with-keygrip --with-colons | awk -F: "/^grp/{print \$10; exit}")
        /usr/lib/gnupg/gpg-preset-passphrase --preset "$grip" <<< "$GPG_PASSPHRASE"
    '
}
import_key builder
GPG_PASSPHRASE="$GPG_PASSPHRASE" bash -c '
    echo "$GPG_PRIVATE_KEY" | gpg --batch --import
    echo allow-preset-passphrase >> ~/.gnupg/gpg-agent.conf
    gpgconf --reload gpg-agent 2>/dev/null || true
    grip=$(gpg --list-secret-keys --with-keygrip --with-colons | awk -F: "/^grp/{print \$10; exit}")
    /usr/lib/gnupg/gpg-preset-passphrase --preset "$grip" <<< "$GPG_PASSPHRASE"
'
echo "GPGKEY=$KEYID" >> /etc/makepkg.conf

# 拉取现有仓库（首次为空）
mkdir -p repo/x86_64 out
export RCLONE_CONFIG_R2_TYPE=s3
export RCLONE_CONFIG_R2_PROVIDER=Cloudflare
export RCLONE_CONFIG_R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID"
export RCLONE_CONFIG_R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_R2_ENDPOINT="$R2_ENDPOINT"
rclone copy "r2:$R2_BUCKET/pacman/x86_64" repo/x86_64/
if python3 -c 'import json, sys; from pathlib import Path; p = Path("versions.json"); sys.exit(0 if p.exists() and json.loads(p.read_text()) else 1)'; then
    # A nonempty ledger means a missing DB is not a legitimate first publish.
    if [ ! -s repo/x86_64/mikesolar.db.tar.gz ]; then
        test -s repo/x86_64/mikesolar.db
    fi
fi
# Separate S3 objects cannot be updated atomically. Use a verified pair if the
# preceding run stopped between uploading one name and its signature or alias.
verify_downloaded_index() (
    cd repo/x86_64
    local base="mikesolar.$1"
    if gpg --verify "$base.tar.gz.sig" "$base.tar.gz"; then
        cp "$base.tar.gz" "$base"
        cp "$base.tar.gz.sig" "$base.sig"
    elif gpg --verify "$base.sig" "$base"; then
        cp "$base" "$base.tar.gz"
        cp "$base.sig" "$base.tar.gz.sig"
    else
        return 1
    fi
)

if [ -f repo/x86_64/mikesolar.db.tar.gz ] || [ -f repo/x86_64/mikesolar.db ]; then
    verify_downloaded_index db
    verify_downloaded_index files
fi

activate_local_repo() {
    if ! grep -Fxq '[mikesolar]' /etc/pacman.conf; then
        printf '[mikesolar]\nSigLevel = Never\nServer = file://%s/repo/x86_64\n' "$PWD" >> /etc/pacman.conf
    fi
    pacman -Sy >/dev/null
}

materialize_indexes() (
    cd repo/x86_64
    for kind in db files; do
        gpg --verify "mikesolar.$kind.tar.gz.sig" "mikesolar.$kind.tar.gz"
        rm -f "mikesolar.$kind" "mikesolar.$kind.sig"
        cp "mikesolar.$kind.tar.gz" "mikesolar.$kind"
        cp "mikesolar.$kind.tar.gz.sig" "mikesolar.$kind.sig"
    done
)

if [ -f repo/x86_64/mikesolar.db ]; then
    activate_local_repo
fi

# 一次性模式：重签全部存量包
if [ "${RESIGN_ALL:-0}" = "true" ]; then
    cd repo/x86_64
    for f in *.pkg.tar.zst; do
        [ -f "$f.sig" ] || gpg --batch --yes --detach-sign --local-user $KEYID "$f"
    done
    repo-add --sign --key $KEYID mikesolar.db.tar.gz ./*.pkg.tar.zst
    cp ./*.pkg.tar.zst ./*.pkg.tar.zst.sig ../../out/
    cd - >/dev/null
    materialize_indexes
    bash scripts/publish.sh out repo/x86_64
    echo "RESIGNED_ALL"
    exit 0
fi

while read -r pkg; do
    echo "=== 构建 $pkg ==="
    # 运行时依赖在 AUR（如 aeroshell-*）的包，容器里无法用 makepkg -s 解析：
    # ci-deps 列出官方构建依赖，ci-nodeps 表示跳过依赖解析。
    if [ -f "pkgs/$pkg/ci-deps" ]; then
        # shellcheck disable=SC2046
        pacman -S --noconfirm --needed --asdeps $(cat "pkgs/$pkg/ci-deps") >/dev/null
    fi
    extra_opts=()
    [ -f "pkgs/$pkg/ci-nodeps" ] && extra_opts+=(--nodeps)
    rm -rf /home/builder/build
    cp -r "pkgs/$pkg" /home/builder/build
    chown -R builder:builder /home/builder/build
    # Recalculate only for selected packages and do not build with stale hashes.
    if ! runuser -u builder -- bash -c 'cd /home/builder/build && updpkgsums'; then
        echo "CHECKSUM_FAIL $pkg" >> failed.txt
        continue
    fi
    build_ok() { (cd /home/builder/build && runuser -u builder -- makepkg -s "${extra_opts[@]}" --noconfirm --sign --key $KEYID) 2>&1 | tee /tmp/mk.log; }
    if ! build_ok; then
        # 上游 PGP 签名验证失败：自动导入缺失公钥重试一次
        key=$(grep -oP 'unknown public key \K[0-9A-F]+' /tmp/mk.log | head -1 || true)
        if [ -n "$key" ]; then
            echo "导入上游 PGP 公钥 $key 后重试"
            runuser -u builder -- gpg --keyserver keyserver.ubuntu.com --recv-keys "$key" || true
            build_ok || { echo "BUILD_FAIL $pkg" >> failed.txt; continue; }
        else
            echo "BUILD_FAIL $pkg" >> failed.txt; continue
        fi
    fi
    shopt -s nullglob
    artifacts=(/home/builder/build/*.pkg.tar.zst)
    if (("${#artifacts[@]}" == 0)); then
        echo "NO_PKG $pkg" >> failed.txt
        continue
    fi
    new_pkgs=()
    for f in "${artifacts[@]}"; do
        test -s "$f.sig"
        cp "$f" "$f.sig" repo/x86_64/
        new_pkgs+=("$(basename "$f")")
    done
    # Abort immediately if the signed local index cannot be updated.
    (cd repo/x86_64 && repo-add --sign --key "$KEYID" mikesolar.db.tar.gz "${new_pkgs[@]}")
    for f in "${artifacts[@]}"; do
        cp "$f" "$f.sig" out/
    done
    activate_local_repo
    printf '%s\n' "$pkg" >> published-list.txt
done < build-list.txt

if [ -s published-list.txt ]; then
    materialize_indexes
    bash scripts/publish.sh out repo/x86_64
    python3 scripts/finalize.py
    echo "REPO_UPDATED"
fi
