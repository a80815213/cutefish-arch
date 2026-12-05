# cutefish-cachyos

Cutefish 桌面环境移植到 **CachyOS / Arch Linux** 的打包仓库。

目标很简单：让一个已经在跑 CachyOS 的人，加一个仓库、`pacman -S cutefish-desktop`，
重启后就能在登录界面选到 Cutefish。不需要重装系统，不需要 ISO。

这与 [`a80815213/cutefish-arch`](https://github.com/a80815213/cutefish-arch) 的分工：

| 仓库 | 负责什么 |
|---|---|
| `cutefish-cachyos`（本仓库） | 把 Cutefish 编成 pacman 包，发布成仓库 |
| `cutefish-arch` | 用 archiso 把「CachyOS 基础 + 本仓库」烧成可安装 ISO |

有了本仓库，ISO 那边就可以把「从 Beta1 ISO 里提取预编译二进制」那套移植手法整段删掉，
`packages.x86_64` 里只写 `cutefish-desktop` 一行。

## 包清单

23 个包，顺序即依赖顺序。上游是 22 个独立 CMake 工程，这里按上游仓库一对一拆，
唯一例外是 `lzfse`（见下）。

| 包 | 来源 | 说明 |
|---|---|---|
| `lzfse` | lzfse/lzfse | Arch 官方仓库没有，`filemanager` 又要链它，只能自带 |
| `cutefish-toolkit` | cutefishos/cutefish-toolkit | QML 控件库，**从源码编 Skia**，最慢的一个 |
| `cutefish-framework` | cutefishos/cutefish-framework | 系统服务框架，**从源码编 PDFium** |
| `cutefish-ghostty-vt` | ghostty 1.0.1 发布包 | `terminal` 的静态依赖，需要固定版本 Zig 0.17.1 |
| `cutefish-icon-theme` / `-wallpapers` / `-plymouth-theme` | icons / wallpapers / plymouth-theme | 纯数据 |
| `cutefish-core` | cutefish-core | 会话服务、DBus |
| `cutefish-qt-plugins` | qt-plugins | Qt 6 平台主题插件 |
| `cutefish-compositor` | cutefish-compositor | Wayland 合成器，装 `wayland-sessions/cutefish-wayland.desktop` |
| `cutefish-dm` | cutefish-dm | 自带登录器，PAM 与 sysusers 由本仓库提供 |
| `cutefish-filemanager` / `-terminal` / `-settings` / `-system-monitor` / `-text-editor` / `-calculator` / `-clock` / `-disk-utility` / `-preview` / `-video-player` / `-calendar` | 各自仓库 | 应用 |
| `xdg-desktop-portal-cutefish` | xdg-desktop-portal-cutefish | 文件选择框、截图、屏幕共享 |
| `cutefish-desktop` | 本仓库 | 元包，装它等于装整套 |
| `cutefish-computer-use` | cutefish-computer-use | MCP server，agent 操控桌面（Rust） |
| `cutefish-installer` | cutefish-installer | 系统安装器 |

## 构建

在 Arch 容器里跑，不需要特权，也不需要本机装 Arch：

```bash
mkdir -p out
docker run --rm -v "$PWD":/src -v "$PWD/out":/out -w /src \
  archlinux:latest bash -c \
  "pacman -Sy --noconfirm --needed archlinux-keyring && bash /src/ci/build-packages.sh"
```

产物在 `out/repo`：`.pkg.tar.zst` 加 `cutefish-local.db.tar.zst`，已经是一个可直接
`Server = file://...` 或丢到任意静态空间的 pacman 仓库。

只构建某几个包（前提是它们的依赖已经在 `out/repo` 里）：

```bash
ci/build-packages.sh cutefish-icon-theme cutefish-wallpapers
```

GitHub Actions 里也是同一套：`build packages` 工作流手动触发，产物作为 artifact 上传。
没有配 push 触发——一次全量要编 Skia 和 PDFium，约一小时，不该每个提交都跑。

## 安装

```
# /etc/pacman.conf
[cutefish-cachyos]
SigLevel = Never
Server = https://a80815213.github.io/cutefish-cachyos/$arch
```

```bash
sudo pacman -Syu
sudo pacman -S cutefish-desktop
```

> **签名状态**：GPG 密钥已生成（Key ID `CDB6BB70B885854F`），makepkg 已配置
> `PkgSign = yes`，包内含 PGP 签名。公钥在 `ci/cutefish-key.asc`。
> 数据库签名（`repo-add --sign`）待配置，当前用 `SigLevel = Never`。

装完不会动你现在的桌面：`cutefish-dm` 装了但不 enable，现有的 sddm/gdm 照常工作，
Cutefish 只是多出一个登录选项。想换成 Cutefish 自己的登录器，看包的安装提示。

## 几个刻意的选择

**为什么不用 `-march=native`。** CachyOS 的 `makepkg.conf` 默认优化到 v3/v4，这样打出来的包
`arch` 是 `x86_64_v3`，老机器直接 `package architecture is not valid`。桌面环境对指令集不敏感，
所以这里一律 baseline（`archlinux:latest` 容器的默认 `-march=x86-64`），一份包所有 x86_64 都能装。

**为什么 `plymouth` 不是硬依赖。** plymouth 在 Arch 是 AUR 包。主题文件本身不需要它，
所以 `cutefish-plymouth-theme` 只把它列成 optdepends，元包里也不强拉——否则装个桌面还要先开 AUR。

**为什么 `cutefish-dm` 自带 PAM 文件。** 上游的 PAM 读 `/etc/default/locale`，Arch 用
`/etc/locale.conf`；greeter 用户靠 `sysusers.d` 建，而不是 `useradd` 写在脚本里。
这些文件标了 `backup=`，升级不会静默覆盖用户改过的版本。

**为什么 `cutefish-desktop` 是 `arch=any`。** 它只有依赖和一个 Firefox 策略文件，没有架构相关的产物。

**为什么所有 `build()` 都带 `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`。** CMake 4 移除了对
`cmake_minimum_required()` 低于 3.5 的兼容，而 `lzfse 1.0`（2017）还在声明 3.0。抬高策略下限
对本来就要求 3.22 的项目毫无影响，却让老式数据包也能配置。

## 待办

- [x] 流水线跑通：`lzfse`、`cutefish-icon-theme`、`cutefish-wallpapers`、`cutefish-plymouth-theme` 四个包在 CI 容器里构建成功（2026-12-04）
- [x] 全量构建跑通：24 个包全部构建成功，12 项验证检查通过（2026-12-05）
- [x] 缓存持久化：构建缓存命中后二次构建从 ~50 分钟降至 ~53 秒
- [x] 发布到 GitHub Pages：`https://a80815213.github.io/cutefish-cachyos/`
- [x] GPG 密钥已生成（Key ID `CDB6BB70B885854F`），makepkg 包签名已配置
- [ ] 数据库签名（`repo-add --sign`）待配置，当前 `SigLevel = Never`
- [x] `cutefish-computer-use`（Rust MCP server）已打包
- [x] `cutefish-installer`（系统安装器）已打包
- [ ] `cutefish-webkit` 尚未打包：完整 WebKit 移植需 13 CPU 小时构建，不适合 CI，待后续处理
- [x] `cutefish-arch` 仓库已创建，ISO 构建改用本仓库的 pacman 包，删掉二进制移植步骤
- [x] 每次上游提交自动 bump pin 的脚本：`bump-pins.yml` 工作流每日检查上游仓库，自动更新 PKGBUILD 中的 commit pin

## 许可

各包跟随上游。打包脚本本身 MIT。
