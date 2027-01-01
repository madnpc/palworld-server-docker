# madnpc 自维护镜像

从上游 2.4.2（9f644f5）开始维护。在本机 PalworldBuild WSL 的仓库目录运行以下命令。默认只构建本地镜像。

```bash
image=madnpc/palworld-server-docker:2.4.2-madnpc.3
docker build --platform linux/amd64 -t "$image" .
bash smoke-test.sh "$image"
```

测试使用断网临时容器和模拟 PalServer.sh，检查配置生成、运行用户、依赖与可选社区代理。不挂载存档。ARM64 已有锁文件，发布前还需在对应平台实测。

## 依赖更新

- 先评审上游变更和发布记录。基础镜像按 Docker Hub 清单摘要固定。构建时只使用 locks/debian.list 中的 Debian 签名快照，定期更新日期以纳入安全补丁。只有固定快照忽略元数据有效期。
- RCON 源码已跟原有摘要交叉核对，构建时核验 SHA256 和 Go 模块。Supercronic 校验值来自 GitHub 发布页。DepotDownloader 和 Knock 使用从原项目发布地址首次下载计算的 SHA256，缺少独立的发布者校验。更新前应重新核实来源，遇到摘要变化时停止构建并调查。
- Python 使用 CPython 3.13 的平台专用 wheel 清单。更新时在干净环境对指定版本运行 pip install --dry-run --ignore-installed --only-binary=:all: --report report.json，复核每个依赖及来源后按版本、架构记录 SHA256。构建强制 --require-hashes 并执行 pip check。
- 构建上下文仅包含脚本、锁文件与 Dockerfile。请勿加入真实配置、令牌、证书或存档。社区自动暂停模式在启动时生成本地 CA，代理只监听容器回环地址。
- 镜像锁定范围不包含运行时 Steam 游戏更新、挂载的模组或外部服务。发布前应另行检查运行参数和游戏版本，使用新标签，并保留上一版镜像以便回滚。

## 2.4.2-madnpc.3 运维命令

一份镜像提供四组命令。默认入口为 `palctl start`，只启动现有游戏。旧的 `UPDATE_ON_BOOT` 和 `AUTO_UPDATE_WARN_MINUTES` 不再生效。即使设置了固定版本，启动也不会调用更新器。首次安装和版本切换都需要显式操作。原版启动脚本没有共享锁，升级前请先停掉旧容器。

### 安装与启动

Compose 示例只使用本地镜像。检查挂载路径、管理员密码和 PUID/PGID，确保数据目录归对应用户所有。仅空目录首次安装需要第一条命令。

```bash
docker compose run --rm --no-deps palworld update install
docker compose up -d palworld
docker compose exec palworld palctl help
```

### 版本检查与更新

`update check` 只读。返回 0 有更新，1 已是目标版本，2 查询失败或清单不完整。自动检查开关 `AUTO_UPDATE_ENABLED=true` 仅按计划记日志，不会关服。启动后旧版 `update` 别名默认也只检查版本。

```bash
docker compose exec palworld palctl update check
```

确认需要更新时，依次执行以下操作。备份或更新失败应先读日志，再决定是否重启。不要与不使用本版锁的其他程序同时写同一目录。

```bash
docker compose stop palworld
docker compose run --rm --no-deps palworld backup create
docker compose run --rm --no-deps palworld update apply
docker compose up -d palworld
```

`update repair` 用于缺失清单或损坏安装，必须停服。该操作会全量下载及校验。切换固定版本时将 TARGET_MANIFEST_ID 和所需 Steam 登录信息通过私有环境文件传入维护容器。下载器仍可能自行升级。版本检查使用 api.steamcmd.net，下载器各限时 900 秒。临时目录需要额外空间。发布按文件替换，遇到普通文件操作错误会尝试回滚，强杀或断电不保证事务完整性。

### 备份

```bash
docker compose exec palworld palctl backup create
docker compose exec palworld palctl backup list
docker compose exec palworld palctl backup verify "$FILE"
docker compose exec palworld palctl backup prune 30
```

FILE 使用 list 中的文件名。在线备份在游戏容器中执行，先调用本地 REST 保存，失败则停止。在线备份期间游戏仍可能写盘，重要维护建议停服备份。停服后用 `docker compose run --rm --no-deps palworld backup create`。默认定时备份仍由 BACKUP_ENABLED 控制，计划表达式使用五段数字格式。清理默认预览，追加 `--confirm` 才执行。开启 DELETE_OLD_BACKUPS 后定时任务在备份成功后执行清理。仅清理本版命名且有校验文件的旧包，保留最新一份，不清理旧版包和恢复前目录。

### 存档与恢复

```bash
docker compose exec palworld palctl saves list
docker compose exec palworld palctl saves flush
docker compose stop palworld
docker compose run --rm --no-deps palworld backup verify "$FILE"
docker compose run --rm --no-deps palworld saves restore "$FILE" --confirm
docker compose up -d palworld
```

恢复范围为整个 Pal/Saved，包括所有世界和配置。启动时环境变量仍可覆盖配置。压缩包排除游戏内置的 backup 子目录。新版要求 SHA256，旧版无校验文件时只检查内容结构，务必使用可信来源。恢复先解压到临时目录，再把原 Saved 移至 backups/before-restore-*/Saved。保留目录和 Saved 需要位于同一文件系统，若单独挂载 backups 请先在隔离环境验证。更新、恢复与运行锁依赖支持 flock 的本地卷。

### 验证范围

`bash test-volume.sh "$image"` 用临时卷验证运行时拒绝其他容器更新或恢复。未对真实世界存档、真实 Steam 升级、内测分支或 ARM64 做端到端验证。
