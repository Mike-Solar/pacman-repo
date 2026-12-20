# pacman-repo

自托管 Pacman 源（Cloudflare R2 托管，GitHub Actions 自动跟踪**上游官网/GitHub** 更新打包，GPG 签名）。

## 使用

```bash
# 导入签名公钥并本地信任
curl -O https://pacman.rjs04.com/pacman/mikesolar.pub
sudo pacman-key --add mikesolar.pub
sudo pacman-key --lsign-key 62D63E707B5BA921
```

`/etc/pacman.conf` 添加：

```ini
[mikesolar]
SigLevel = Required
Server = https://pacman.rjs04.com/pacman/$arch
```

## 包清单与更新策略

见 `pkgs/` 目录。每个包一个目录：vendored `PKGBUILD`（固化自 AUR 快照，之后**不再从 AUR 拉取**，防投毒）+ `update.json`（上游版本检查方式）：

| type | 来源 | 包 |
|---|---|---|
| `github` | GitHub Releases | httpdirfs, mimalloc2, naps2, nipaplay-reload-bin |
| `npm` | npm registry | deepseek-harness-bin |
| `vscode` | VSCode 更新 API | visual-studio-code-bin |
| `none` | 手动维护 | linux-explorer-zh、linux-minesweeper-zh、linux-devmgmt-zh、linux-control-zh（汉化分支，锁定提交）、libaero-qt-git（固定提交，供上述程序构建）、 kirigami2（上游停更）、pantum-universal-driver（官网无 API）、deepseek-harness-desktop（源码构建，linux 补丁锁定 alpha.2）、aerothemeplasma-desktop-zh（汉化分支，锁定提交） |

## 工作方式

- 每天 05:00（UTC+8）运行，可在 Actions 里手动触发；同一时间只允许一个任务发布。
- `update.py` 根据官方版本和已发布版本筛选，版本没变则不打包、不访问 R2；手动修改配方后请递增 `pkgrel`。
- 普通运行用 `makepkg --sign` 只打包待发布版本。下载现有仓库失败、索引验签或更新失败都会停止发布。
- R2 先复制本次新增的软件包和签名，再更新签名索引；不会用 `sync` 删除远端对象。上传成功后才写入发布记录。手动重签模式不受增量构建限制。
- 运行时依赖在 AUR 的包（如 `aerothemeplasma-desktop-zh` 依赖 `aeroshell-*`）在 `pkgs/<name>/` 放 `ci-deps`（容器内需安装的官方构建依赖）与 `ci-nodeps`（跳过 `makepkg -s` 的依赖解析），AUR 依赖仍保留在 PKGBUILD 的 `depends` 中

## 说明

- S3/R2 不支持符号链接，`mikesolar.db` / `mikesolar.files` 是实体副本
- 签名密钥：ed25519，指纹 `039997D802A98F156F2F501262D63E707B5BA921`，公钥在 `mikesolar.pub`
- 同一 bucket 还托管 Flatpak 源（`repo/` 前缀，见 flatpak.rjs04.com）

## 汉化包

以下包基于上游源码的汉化分支（提交锁定），界面为简体中文，并替换同名 AUR 包：

| 包 | 说明 | 冲突/提供 |
|---|---|---|
| `aerothemeplasma-desktop-zh` | AeroThemePlasma 桌面（Plasma 外壳、小部件、SDDM、设置向导）汉化版 | 取代 `aerothemeplasma-desktop{-git}` |
| `linux-explorer-zh` | Windows 7 资源管理器复刻汉化版（含控制面板） | 取代 `linux-explorer`、`linux-control` |
| `linux-minesweeper-zh` | Windows 7 扫雷复刻汉化版 | 取代 `linux-minesweeper` |
| `linux-devmgmt-zh` | Windows 7 设备管理器复刻汉化版 | 取代 `linux-devmgmt` |
| `linux-control-zh` | 独立控制面板复刻汉化版 | 与 `linux-explorer-zh` 冲突（二选一） |
| `libaero-qt-git` | 上述程序所需的 Aero 风格 Qt 组件库 | 取代 `libaero-qt` |

`aerothemeplasma-desktop-zh` 的运行时依赖是 AUR 中的 `aeroshell-*` 组件，请先装好 AUR 包再安装本包。

```bash
sudo pacman -Sy
sudo pacman -S aerothemeplasma-desktop-zh linux-explorer-zh linux-minesweeper-zh linux-devmgmt-zh
```
