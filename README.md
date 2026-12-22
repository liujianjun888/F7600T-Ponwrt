<div align="center">

# PonWrt (ImmortalWrt) for ZTE F7600T

**中兴 F7600T（ZX279131，AArch64 Cortex-A53）PON 光猫开源固件**

[![SoC](https://img.shields.io/badge/SoC-ZX279131-blue.svg)](#适配设备)
[![Arch](https://img.shields.io/badge/Arch-AArch64%20(Cortex--A53)-orange.svg)](#内核与工具链)
[![Base](https://img.shields.io/badge/Base-ImmortalWrt%20(apk)-brightgreen.svg)](#编译指南)
[![License](https://img.shields.io/badge/License-GPL--2.0-lightgrey.svg)](#许可协议)

</div>

---

## ⚠️ 免责声明

本项目仅用于开源研究与技术学习。刷写固件或修改 PON 相关参数存在变砖、数据丢失或无法注册的风险，操作前请务必完整备份原厂闪存及校准/身份分区数据。使用者应自行确保相关操作符合当地法律法规及运营商要求，切勿用于未经授权的网络接入或冒用他人设备身份。

---

## 项目简介

本仓库基于 **ImmortalWrt**（Linux `6.18` / `apk` 包管理器），面向 **中兴 F7600T**（ZX279131，ARM64 Cortex-A53 / musl）进行板级适配与维护。

- **默认主机名**：`PonWrt`（管理地址 `http://192.168.1.1`，用户名 `root`，默认无密码）
- **构建分支**：`f7600t-zx279131`

---

## 适配设备

| 品牌 / 型号 | Target Profile | SoC | 架构 | 闪存 | 适配状态 |
| :--- | :--- | :--- | :--- | :--- | :---: |
| **ZTE F7600T** | `zte_f7600t` | ZX279131 | AArch64 Cortex-A53 | SPI-NAND | ✅ 已适配 |

---

## 本分支相对上游的改动

### 1. 板级支持

- `target/linux/zx279131` 板级定义；`dts/zx279131-f7600t.dts`：`model = "ZTE F7600T"`，`compatible = "zte,f7600t", "zte,zx279131"`，512 MiB 内存，SPI-NAND 25 MHz，Reset / Wi-Fi / LED 按键与状态指示灯；`bootargs` 指向 `/dev/mtdblock10`（squashfs）。
- 内置 `/etc/fw_env.config`（单份 U-Boot 环境变量区，128 KiB，无冗余副本）：

  ```text
  /dev/mtd1    0x160000    0x20000    0x20000    1
  ```

### 2. 内置软件包

- **引导环境工具**：`uboot-envtools`（`fw_printenv` / `fw_setenv`）
- **IPTV**：`zte-iptv-msd`、`zte-iptv-omcproxy`、`luci-app-zte-iptv`
- **Mesh**（ZWRT 移植，ucode 实现）：`zte-meshd`、`luci-app-zte-mesh`

### 3. 内核与工具链

- 目标架构 `aarch64_cortex-a53`，libc 为 musl，内核 `6.18`。
- **未启用 `CONFIG_COMPAT`**：不保留 32 位兼容层，恢复上游默认配置。

### 4. 持续集成

- `.github/workflows/build-f7600t.yml`：推送到 `f7600t-zx279131` 分支即触发编译；产物包含 `factory-ubi` / `sysupgrade` / `initramfs` 镜像、`sha256sums` 与完整 `defconfig`。

---

## 编译指南

### 1. 安装编译依赖

建议使用 **Ubuntu 22.04 / 24.04** 或 **Debian 12**（64 位区分大小写文件系统，**请勿使用 `root` 用户直接编译**）：

```bash
sudo apt update -y
sudo apt install -y ack antlr3 asciidoc autoconf automake autopoint binutils bison build-essential \
  bzip2 ccache clang cmake cpio curl device-tree-compiler ecj fastjar flex gawk gettext gcc-multilib \
  g++-multilib git gnutls-dev gperf haveged help2man intltool lib32gcc-s1 libc6-dev-i386 libelf-dev \
  libglib2.0-dev libgmp3-dev libltdl-dev libmpc-dev libmpfr-dev libncurses-dev libpython3-dev \
  libreadline-dev libssl-dev libtool libyaml-dev libz-dev lld llvm lrzsz mkisofs msmtp nano \
  ninja-build p7zip p7zip-full patch pkgconf python3 python3-pip python3-ply python3-docutils \
  python3-pyelftools qemu-utils re2c rsync scons squashfs-tools subversion swig texinfo uglifyjs \
  upx-ucl unzip vim wget xmlto xxd zlib1g-dev zstd
```

### 2. 拉取源码

```bash
git clone -b f7600t-zx279131 https://github.com/liujianjun888/immortalwrt-wen.git
cd immortalwrt-wen

./scripts/feeds update -a
./scripts/feeds install -a
```

### 3. 配置目标平台

```bash
make menuconfig
```

- **Target System**：`ZTE ZX279131 (Cortex-A53)`
- **Target Profile**：`zte_f7600t`

### 4. 下载源码与编译

```bash
make download -j$(nproc)
make -j$(nproc)
```

若编译遇到报错，可使用单线程详细输出定位问题：

```bash
make -j1 V=s
```

### 5. 编译产物说明

产物位于 `bin/targets/zx279131/generic/`：

| 文件后缀 | 说明 |
| :--- | :--- |
| `*-factory-ubi.bin` | UBI 工厂镜像，用于首次通过 U-Boot / BootWeb 刷入 |
| `*-sysupgrade.bin` | Sysupgrade 升级包，用于 LuCI 或 `sysupgrade` 在线保留配置升级 |
| `*-initramfs-uImage.itb` | 内存启动调试镜像 |

---

## 补丁版 U-Boot

`uboot/` 目录下提供基于原厂 mtd1 完整备份修改的 U-Boot 镜像（详见该目录说明）。**刷写前务必备份原厂 mtd1，误写 bootloader 有变砖风险。**

---

## Release

编译完成的固件镜像与补丁版 U-Boot 均挂在本仓库的 [Releases](https://github.com/liujianjun888/immortalwrt-wen/releases) 页面。

---

## 相关仓库

- **ImmortalWrt 上游**：[immortalwrt/immortalwrt](https://github.com/immortalwrt/immortalwrt)

---

## 许可协议

本项目遵循 **GPL-2.0-only** 开源许可协议，详见 [COPYING](COPYING) 与 [LICENSES](LICENSES)。
