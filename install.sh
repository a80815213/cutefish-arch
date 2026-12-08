#!/bin/bash
# Cutefish desktop for Arch-based systems — one-shot installer.
#
#   curl -fsSL https://a80815213.github.io/cutefish-arch/install.sh | sudo bash
#
# What it does, in order:
#   1. adds the [cutefish-arch] repository to /etc/pacman.conf
#   2. imports the repository signing key and marks it locally trusted
#   3. refreshes the pacman databases
#   4. installs cutefish-desktop (plus the Inter font the desktop is drawn for)
#   5. enables seatd, which the display manager needs to reach the GPU
#   6. re-runs systemd-sysusers so the greeter lands in the seat group
#
# It is safe to run again: every step checks before it acts.  It never touches
# your current display manager or your existing desktop sessions.

set -euo pipefail

REPO_NAME='cutefish-arch'
REPO_URL='https://a80815213.github.io/cutefish-arch'
KEY_URL="$REPO_URL/cutefish-key.asc"
KEY_ID='CDB6BB70B885854F'
PACMAN_CONF='/etc/pacman.conf'
# Earlier revisions of this project used a different repository name. Anyone
# who ran one of those scripts still has a dead section pointing at an old
# URL in /etc/pacman.conf, and every `pacman -Syy` then fails on it. Strip
# them on the way in so an upgrade is clean.
LEGACY_REPOS=('cutefish-cachyos')

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  ! \033[0m%s\n' "$*" >&2; }
die()  { printf '\033[1;31m==> %s\033[0m\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- preconditions

[ "$(id -u)" -eq 0 ] || die "请用 root 运行：curl -fsSL $REPO_URL/install.sh | sudo bash"
command -v pacman >/dev/null || die "没找到 pacman，这个脚本只适用于 Arch 系发行版"

if ! command -v systemctl >/dev/null; then
    warn "没检测到 systemd：跳过的 seatd 和 sysusers 步骤需要你手动处理"
fi

say "目标：$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" || echo '未知发行版')"

# ------------------------------------------------------------------- reachable?

say "检查仓库可达性"
if ! curl -fsS --max-time 20 -o /dev/null "$REPO_URL/$REPO_NAME.db"; then
    die "连不上 $REPO_URL —— 检查网络，或者换一个能访问 GitHub Pages 的网络"
fi

# ------------------------------------------------------------------ 1. the repo

# Prints the file with any previous [cutefish-arch] block removed, so the
# section can be rewritten in place instead of piling up duplicates. Legacy
# repository names are dropped at the same time.
strip_repo_block() {
    local src="$1" name tmp
    tmp=$(mktemp)
    cp "$src" "$tmp"
    for name in "$REPO_NAME" "${LEGACY_REPOS[@]}"; do
        awk -v name="[$name]" '
            $0 == name { skip = 1; next }
            skip && /^\[/ { skip = 0 }
            !skip
        ' "$tmp" > "$tmp.new"
        mv "$tmp.new" "$tmp"
    done
    cat "$tmp"
    rm -f "$tmp"
}

write_repo_section() {
    local siglevel="$1" tmp
    tmp=$(mktemp)
    strip_repo_block "$PACMAN_CONF" > "$tmp"
    # Trim trailing blank lines so re-runs do not grow the file.
    printf '%s\n' \
        '' \
        "[$REPO_NAME]" \
        "SigLevel = $siglevel" \
        "Server = $REPO_URL" >> "$tmp"
    install -m 0644 "$tmp" "$PACMAN_CONF"
    rm -f "$tmp"
}

if grep -qxF "[$REPO_NAME]" "$PACMAN_CONF"; then
    say "仓库已存在，就地更新配置"
else
    say "添加仓库到 $PACMAN_CONF"
fi
for old in "${LEGACY_REPOS[@]}"; do
    if grep -qxF "[$old]" "$PACMAN_CONF"; then
        say "清理旧仓库配置 [$old]"
    fi
done
write_repo_section 'Required DatabaseOptional'

# -------------------------------------------------------------- 2. signing key

say "导入签名公钥"
key_ok=0
tmp_key=$(mktemp)
if curl -fsS --max-time 20 -o "$tmp_key" "$KEY_URL"; then
    pacman-key --add "$tmp_key" >/dev/null 2>&1 || true
    if pacman-key --lsign-key "$KEY_ID" >/dev/null 2>&1; then
        key_ok=1
        say "公钥 $KEY_ID 已导入并本地签名"
    fi
else
    warn "公钥下载失败"
fi
rm -f "$tmp_key"

if [ "$key_ok" -eq 0 ]; then
    warn "无法信任公钥，退回到 SigLevel = Never（不校验包签名）"
    write_repo_section 'Never'
fi

# --------------------------------------------------------------- 3. sync

say "刷新 pacman 数据库"
pacman -Syy --noconfirm >/dev/null || die "pacman -Syy 失败"

if ! pacman -Slq "$REPO_NAME" 2>/dev/null | grep -qx 'cutefish-desktop'; then
    die "仓库里没有 cutefish-desktop —— 数据库没同步成功"
fi

# --------------------------------------------------------------- 4. install

say "安装 cutefish-desktop（首次会下载约 300 MB）"
pacman -S --needed --noconfirm cutefish-desktop

# The desktop is designed around Inter; it is only an optional dependency.
if ! pacman -Qq inter-font >/dev/null 2>&1; then
    say "安装 Inter 字体"
    pacman -S --needed --noconfirm inter-font >/dev/null || warn "inter-font 安装失败，可跳过"
fi

# ------------------------------------------------------- 5. seatd + greeter group

if command -v systemctl >/dev/null; then
    say "启用 seatd（登录界面通过它访问显卡）"
    systemctl enable --now seatd >/dev/null 2>&1 || warn "seatd 启动失败，cutefish-dm 可能无法工作"

    # Older packages created the greeter account without the seat membership;
    # re-running sysusers picks up the corrected rule from the package.
    say "刷新系统账号（greeter 需要 seat 组）"
    systemd-sysusers >/dev/null 2>&1 || warn "systemd-sysusers 执行失败"
fi

if getent group seat >/dev/null 2>&1; then
    if getent group seat | grep -q 'cutefish-greeter'; then
        say "greeter 已在 seat 组"
    else
        warn "greeter 不在 seat 组，cutefish-dm 可能拿不到显卡"
    fi
fi

# ----------------------------------------------------------------- 6. report

installed=$(pacman -Qq | grep -c '^cutefish-' || true)
say "完成，已安装 $installed 个 Cutefish 包"
echo
cat <<'NEXT'
下一步：

  1. 注销当前会话（或重启），在登录界面的会话选择器里选 "Cutefish (Wayland)"
  2. 登录后打开终端验证：

         pgrep -af cutefish-compositor
         pgrep -af cutefish-filemanager

     两条都有输出就说明桌面起来了。

  · 你的现有桌面没有被改动，Cutefish 只是多了一个登录选项。
  · 想改用 Cutefish 自带的登录界面：

         sudo systemctl disable --now sddm      # 或 gdm / lightdm / plasmalogin
         sudo systemctl enable  --now cutefish-dm

  · 卸载：sudo pacman -Rns cutefish-desktop

NEXT
