# 参考档案（不含原码）

本目录用于存放对原工具 `z.sh` 的**分析记录**，便于日后排查问题时对照。

> ⚠️ **这里没有原始代码。**
> `z.sh` 及其附属脚本的版权归原作者（B站「初澈er」，gitee `CHUCHE0714`）所有，
> 作者专门做了加密壳防止拷贝。把它们反编译后公开到 GitHub 属于未经授权的再分发，
> 因此本仓库只保留「文件清单、指纹、结构、行为」这类客观技术事实，不收录代码正文。

---

## 一、被分析的文件清单

以下文件均从原工具或其运行时依赖中还原得到，**仅保存在本地**，不在本仓库内。

| 文件 | 字节 | 行数 | sha256 |
|---|---:|---:|---|
| `z.sh` → 内部脚本 | 128,522 | 3,954 | `9ab1761ae397187affd7ffd7f9997dc9d816b9a6d01d64551dc14876efdc2a02` |
| `c.sh` → 内部脚本 | 34,223 | 914 | `12ae1a36e2a0dcbf9c7971567ca3474ff718862c5d8b662850a73230100e0b78` |
| `d.sh` → 内部脚本 | 26,524 | 820 | `2d128360eb4426bc71d6e5e3ce48ec0aba3b95bc6b17e12bf14a71fe844d983e` |
| `x.sh` → 内部脚本 | 128,398 | 4,460 | `427d782f5dc5d8e128e0e324a9f05735713ce428ce1a391c5f7e6ed1f5f82a6a` |
| `y.sh` → 内部脚本 | 26,967 | 834 | `652f49d10be461a9b55d7e7a6360c2efe8eb5bd2fde1e77d4e3e863efa9a042a` |
| 森林（世界预设） | 6,550 | 244 | `4a0ffb0e111e3ec2bdc42cd2fda12f89ee3874e41524eb0eea409ddfcd79e1ca` |
| 洞穴（世界预设） | 4,035 | 147 | `43f498fdaaa6d59025b130660baf9d4a5b529ed935517db03c3ba12f578cacb5` |
| `z_version` | 5 | 1 | `d614c36384481c34e084e7a5d51adf50d9e4d214349c9e6f3a25d19d11862edc` |

原始 ELF 样本：

| 项 | 值 |
|---|---|
| 大小 | 164,560 字节 |
| sha256 | `a745106f294e737cca5bca8640cfcee6c4b6e0cab59c8617d9fb007d7217040a` |
| md5 | `4e6045fd11bfb1f1a686a07838a2e470` |
| 类型 | ELF64 x86-64, ET_EXEC, stripped |

---

## 二、各模块职责（从函数名与调用关系整理）

| 文件 | 职责 |
|---|---|
| `z.sh` | 主入口：环境检测、安装、主菜单、服务端启停、存档备份 |
| `c.sh` | 子模块：配置修改相关 |
| `d.sh` | 子模块：定时任务（自动更新/崩溃重启/自动备份） |
| `x.sh` | 子模块（最大）：世界与房间设置 |
| `y.sh` | 子模块：辅助功能 |

主脚本里的函数分组（共 115 个函数）：

| 前缀 / 名称 | 含义 |
|---|---|
| `SystemPreps` / `CommandPreps` / `ServerPreps` | 系统依赖 → SteamCMD → 服务端安装 |
| `Openswap` | 内存不足时创建 swap |
| `ZInstallCentosGlibc` / `ZEnsureRuntimeBaseline` | 给 CentOS 7 补 glibc 2.29 运行时 |
| `Startmc` / `ServerStart` / `ZScreenStart` | 用 screen 启动 Master / Caves |
| `Ssscreen` / `ZStopShard` | 关服（公告 → 存档 → 退出） |
| `Checkserver` | 状态检查 |
| `Servergxmods` / `Srzbf` | 模组管理与 `modoverrides.lua` 生成 |
| `FilesBackup` / `FilesRecovery` / `DeleteBackup` | 存档备份与恢复 |
| `z_update_*` | 脚本自更新（从 gitee 拉版本） |
| `Chuche` | 主菜单 |

---

## 三、如果你自己需要那份代码

代码已经还原好，就在你自己的机器上（不在仓库里）：

```
D:\dsh_workspace\zcase\originals\
  z-src-utf8.sh     主脚本 3,954 行
  src_c.sh / src_d.sh / src_x.sh / src_y.sh
  senlin.lua / dongxue.lua / z_version.txt
  z-install.log     完整安装日志
  z.sh-运行记录.md
```

还原方法见 `docs/04-参考档案-原工具分析与源码提取.md` 第 5 节，
自己重新提取一遍也只要一条 `strace` 命令。

---

## 四、为什么值得留这份档案

| 场景 | 用得上 |
|---|---|
| 服务端起不来 | 对照原工具的启动命令与路径约定 |
| 端口/令牌行为异常 | 对照原工具的校验逻辑 |
| 需要向作者报 bug | 提供具体版本号、函数名、日志行 |
| 判断某个「一键脚本」是否安全 | 用第 5 节的识别清单快速判断它是不是同款加密壳 |
