# AUR 引导包

这里放的是**发布到 AUR 的引导包**，不是桌面本身。

## 为什么是引导包，而不是把 26 个包全发到 AUR

把桌面全量发到 AUR 意味着用户 `yay -S cutefish-desktop` 之后要**在本地编译**：

| 包 | 编译内容 | 耗时（8 核） |
|---|---|---|
| `cutefish-toolkit` | Skia（chrome/m156 的一棵子树） | 30–40 分钟 |
| `cutefish-framework` | PDFium | 20–30 分钟 |
| 其余 20 多个 | 各自 CMake 工程 | 各 1–3 分钟 |
| **合计** | | **约 1–1.5 小时** |

而且 AUR 上已经有 8 个同名包被 0.8 老版占用（`cutefish-core`、`-filemanager`、
`-terminal`、`-settings`、`-calculator`、`-wallpapers`、`-qt-plugins`、`lzfse`），
全量发还得先解决命名冲突，用户最终看到的是两套互不兼容的 cutefish。

引导包把这件事反过来：**AUR 上只放一个 `arch=any` 的小包**，它负责把仓库和公钥
配置好，真正的桌面仍然从本项目的二进制仓库安装。用户不编译、不编辑
`/etc/pacman.conf`、不碰 `pacman-key`。

这就是 `archlinuxcn-keyring`、`chaotic-keyring` 的模式。

## 用户视角

```bash
yay -S cutefish-cachyos-repo      # 几秒，无编译
sudo pacman -Syy && sudo pacman -S cutefish-desktop
```

第一条装完，`[cutefish-cachyos]` 段已写入 `/etc/pacman.conf`、公钥已导入并本地
签名；第二条是普通的二进制安装，约 300 MB。

## 发布（维护者一次性操作）

### 1. 注册 AUR 账号并加 SSH key

1. 在 <https://aur.archlinux.org/register> 注册（需要邮箱验证）
2. 生成密钥（如果还没有）：

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/aur -C "aur@$(hostname)"
   ```

3. 把 `~/.ssh/aur.pub` 的内容贴到 <https://aur.archlinux.org/account> 的
   **SSH Public Key** 栏
4. 在 `~/.ssh/config` 里指定这把钥匙：

   ```
   Host aur.archlinux.org
       User aur
       IdentityFile ~/.ssh/aur
       IdentitiesOnly yes
   ```

5. 验证：

   ```bash
   ssh aur@aur.archlinux.org help
   ```

### 2. 首次推送

AUR 的仓库是**首次 push 时自动创建**的，不需要在网页上点"新建"。

```bash
cd aur/cutefish-cachyos-repo
git init -b master
git remote add aur ssh://aur@aur.archlinux.org/cutefish-cachyos-repo.git
git add PKGBUILD cutefish-cachyos-repo.install .SRCINFO
git commit -m "Initial import: cutefish-cachyos repository bootstrap"
git push aur master
```

推送成功后，<https://aur.archlinux.org/packages/cutefish-cachyos-repo> 即可访问，
`yay -S cutefish-cachyos-repo` 生效。

### 3. 后续升级

改了 `PKGBUILD` 之后必须重新生成 `.SRCINFO`，否则 AUR 页面和 `yay` 看到的是旧元数据：

```bash
cd aur/cutefish-cachyos-repo
makepkg --printsrcinfo > .SRCINFO
git add PKGBUILD .SRCINFO
git commit -m "bump pkgver"
git push aur master
```

`.SRCINFO` 也可以用 `makepkg --printsrcinfo` 之外的方式手写，但用 makepkg 生成
最不容易出错（tab 缩进、字段顺序都由它保证）。

## 什么时候需要重新发版

| 变更 | 是否要动 AUR |
|---|---|
| 桌面包出新版本（`cutefish-*` 升 pkgrel） | **不用**，仓库里的包自动可见 |
| 公钥轮换 | 要：更新 `source` 的 sha256sums 和 `pkgver` |
| 仓库地址变化 | 要：改 `install` 脚本里的 `_repo_url` |
| 只改引导包提示文案 | 要：pkgrel+1 |

也就是说，日常的桌面更新**完全不碰 AUR**——CI 构建完推到 gh-pages，用户
`pacman -Syu` 就升级了。这是引导包方案比全量 AUR 省事的地方。

## 校验

发布前本地检查：

```bash
cd aur/cutefish-cachyos-repo
namcap PKGBUILD                      # 依赖和路径检查
makepkg --printsrcinfo | diff - .SRCINFO   # 确认 .SRCINFO 是最新的
```

`makepkg --printsrcinfo | diff - .SRCINFO` 无输出才推——这是 AUR 最常见的退稿原因。
