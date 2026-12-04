# Do-not-Starve-tools

饥荒联机版（Don't Starve Together）云服务器**一键搭建与日常管理**工具。

纯 Bash 实现，**无编译、无加密、无混淆**——所有逻辑都是可直接阅读、可直接修改的 shell 脚本。

> 目标：在 Linux 云服务器（腾讯云 / 阿里云 / 华为云等）上用几条命令跑起一个「地面 + 洞穴」双分片的饥荒专用服务器，并提供开服、更新、模组、备份、回档等日常运维能力。

---

## 目录

- [特性](#特性)
- [界面预览](#界面预览)
- [环境要求](#环境要求)
- [快速开始](#快速开始)
- [命令一览](#命令一览)
- [常见场景](#常见场景)
- [项目结构](#项目结构)
- [文档](#文档)
- [常见问题](#常见问题)
- [许可](#许可)

---

## 特性

| 能力 | 说明 |
|---|---|
| 一键安装 | 自动装系统依赖、SteamCMD、饥荒专用服务端（AppID 343050） |
| 双分片 | 地面（Master）+ 洞穴（Caves）自动组网，一个命令全起 |
| 自动存档配置 | 生成 `cluster.ini` / `server.ini` / 世界预设 / 模组骨架 |
| 优雅关服 | 先发公告、再 `c_save()`、最后 `c_shutdown()`，避免丢档 |
| 模组管理 | 一条命令增删模组，自动维护 `dedicated_server_mods_setup.lua` |
| 备份恢复 | 整实例打包备份，支持保留 N 份、一键回滚 |
| 多实例 | 用实例编号（`DST_1`、`DST_2`…）隔离多套存档，端口互不冲突 |
| 老系统兼容 | 检测 glibc，CentOS 7 可挂外部运行时（见文档） |

## 界面预览

装好之后，所有日常操作都可以在一个菜单里完成，不用记命令。

**第一步：选存档**

```
请选择存档
  档位 房名                 状态     大小
  ----------------------------------------------
  1    我的世界             运行中   60M
  2    第二个存档           未运行   36K
  99   创建新存档
  0    返回

输入档位 [1]:
```

**第二步：主菜单**

```
==============================================================================
   饥荒联机版 · 云服务器管理工具 (dstctl)
==============================================================================
  当前存档 DST_1  「我的世界」  运行中
  服务端版本 765779 (buildid 765779)   公网 IP 1.2.3.4
==============================================================================
  [1] 启动   [2] 更新游戏   [3] 查看状态   [4] 关闭
  [5] 配置   [6] 备份   [7] 恢复   [8] 日志   [9] 环境检测
  [S] 切换存档   [C] 创建存档   [D] 删除存档   [q] 退出
==============================================================================

请输入编号:
```

每个操作结束后都会提示 `—— 按回车返回菜单 ——`，不会一闪而过。

## 环境要求

- **系统**：Ubuntu 20.04+ / Debian 11+（推荐）；CentOS 7 / 8、Rocky、Alma 亦可（glibc 需 ≥ 2.28）
- **配置**：1 核 2G 起步；开洞穴建议 2 核 4G；磁盘 ≥ 10 GB
- **网络**：建议直接放通 **UDP 10800-12000** 整段（默认只用 10999/11000，多开或改端口都不用再回来改安全组）
- **权限**：root（或 sudo -i）

## 快速开始

```bash
# 1. 上传整个目录到服务器，例如 /root/Do-not-Starve-tools
cd /root/Do-not-Starve-tools
chmod +x dstctl install.sh

# 2. 一键安装（依赖 + SteamCMD + 游戏服务端，约下载 1.5 GB）
sudo bash install.sh

# 3. 填科雷令牌（到 https://accounts.klei.com/account/game/servers 获取）
sudo ./dstctl token 1

# 4. 启动（地面 + 洞穴）
sudo ./dstctl start 1
```

启动后游戏内「浏览游戏」搜索房间名即可；搜不到用直连 `c_connect("公网IP", 10999, "密码")`。

## 命令一览

```
dstctl install                 一键安装
dstctl update                  更新游戏服务端
dstctl env                     环境检测
dstctl runtime install         安装外部 glibc 运行时（老系统）

dstctl start  [实例] [both|master|caves]
dstctl stop   [实例]
dstctl restart[实例]
dstctl status [实例]
dstctl log    [实例] [Master|Caves]
dstctl attach [实例] [Master|Caves]

dstctl cluster init [实例]
dstctl cluster show [实例]
dstctl cluster set  [实例] name=xxx password=xxx max=8

dstctl token [实例]

dstctl mod list | add <ID...> | remove <ID...> | update

dstctl backup create|list|restore

dstctl menu                    交互菜单（先选存档，[S] 可随时切换）
dstctl instances               列出所有存档
```

所有命令默认实例为 `1`，可用 `DST_DEFAULT_ID` 或第二个参数切换。

## 常见场景

**改房间名/密码/人数**

```bash
./dstctl cluster set 1 name=我的世界 password=1234 max=8
./dstctl restart 1
```

**加模组**

```bash
./dstctl mod add 378160          # 全局定位、血量显示等
./dstctl restart 1
```

模组 ID 取自创意工坊链接 `...?id=378160` 的数字部分。

**备份 / 回档**

```bash
./dstctl backup create 1         # 生成 ~/dst/backups/DST_1_时间.tar.gz
./dstctl backup list
./dstctl backup restore 1        # 恢复最新一份
```

**再开一套存档**

```bash
./dstctl cluster init 2
./dstctl token 2
# 先改端口避免冲突：编辑 ~/.klei/DST_2/Cluster_1/Master/server.ini
./dstctl start 2
```

## 项目结构

```
Do-not-Starve-tools/
├── dstctl                    # 主入口（命令分发 + 菜单）
├── install.sh                # 一键安装包装
├── lib/
│   ├── common.sh             # 日志、颜色、交互、ini 读写、screen/端口工具
│   ├── config.sh             # 路径与默认配置
│   ├── env.sh                # 系统检测、依赖安装、swap、glibc 检查
│   ├── steam.sh              # SteamCMD 安装、服务端更新
│   ├── server.sh             # 启停、状态、日志
│   ├── cluster.sh            # 实例/令牌/房间配置生成
│   ├── mods.sh               # 模组增删查
│   ├── backup.sh             # 备份、恢复、清理
│   └── menu.sh               # 交互菜单
├── templates/                # （不再内置世界预设，见 docs/02）
├── reference/                # 参考档案：原工具文件清单与指纹（不含原码）
└── docs/
    ├── 01-搭建步骤.md         # 保姆级搭建流程
    ├── 02-配置说明.md         # 各项配置含义
    ├── 03-常见问题.md         # 排错手册
    └── 04-参考档案-原工具分析与源码提取.md
```

安装后的运行时路径：

```
~/steamcmd/                              SteamCMD
~/Steam/steamapps/common/Don't Starve... 游戏服务端
~/.klei/DST_<实例>/Cluster_1/            存档与配置
~/dst/backups/                           备份
~/dst/logs/                              安装日志
```

## 文档

- [搭建步骤（保姆级）](docs/01-搭建步骤.md)
- [配置说明](docs/02-配置说明.md)
- [常见问题](docs/03-常见问题.md)
- [参考档案：原工具封装分析与源码提取](docs/04-参考档案-原工具分析与源码提取.md)
- [参考档案 · 文件清单与指纹](reference/README.md)

## 常见问题

**Q：搜不到房间？**
先确认云厂商安全组放通了 **UDP 10800-12000**（建议整段放通，默认只用 10999/11000，多开会顺延）。再看 `dstctl status 1` 是否「监听中」。刚开服的房间在大厅可能延迟几分钟才显示。

**Q：启动报 `GLIBC_2.28 not found`？**
系统太老（典型是 CentOS 7 的 2.17）。换 Ubuntu 20.04+，或执行 `dstctl runtime install` 挂载外部 glibc 运行时。

**Q：内存不够？**
`dstctl install` 在内存 < 2G 时会自动建 2G swap；但长期运行建议直接升配到 4G。

**Q：能不用 root 吗？**
服务端本身可以用普通用户跑，但安装依赖需要 root。当前版本用 root 统一管理最省事。

## 许可

MIT License，详见 [LICENSE](LICENSE)。

本项目为**独立实现**，仅参考了同类工具的功能形态，未包含任何第三方加密/混淆代码。
