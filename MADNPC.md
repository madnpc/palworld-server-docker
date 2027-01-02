# madnpc 自维护镜像

从上游 2.4.2（9f644f5）开始维护。在本机 PalworldBuild WSL 的仓库目录运行以下命令。默认只构建本地镜像。

## GitHub Actions 发布到阿里云

首次在 [Actions](https://github.com/madnpc/palworld-server-docker/actions) 确认已启用工作流。在 [Actions Secrets](https://github.com/madnpc/palworld-server-docker/settings/secrets/actions) 添加两个仓库密钥。ACR_USERNAME 使用北京个人版实例的镜像登录用户名，ACR_PASSWORD 使用镜像仓库访问密码。建议仅授予目标仓库推送权限，限制发布标签的创建者。

从自维护分支选择已审查的提交，每次发布用新的版本号。首次发布示例为

```bash
git switch madnpc/2.4.2
git tag -a v2.4.2-madnpc.5 -m "Palworld 2.4.2-madnpc.5"
git push origin refs/tags/v2.4.2-madnpc.5
```

仅新建格式为 `vX.Y.Z-madnpc.N` 的远端标签触发 ACR 工作流，四段均为数字。工作流构建 Linux AMD64 两个镜像，执行断网测试和临时卷测试，再推送到 `crpi-5iuh3e1kl6fp7sjz.cn-beijing.personal.cr.aliyuncs.com/madnpc/palworld-server-docker`。示例先推送 `2.4.2-madnpc.5-maintenance`，再推送 `2.4.2-madnpc.5`。不更新 latest，不部署服务器。凭据缺失导致失败时，配置后在对应运行页面选择 Re-run all jobs。

## 选择镜像

以下体积和压缩数据为 .4 实测值，供 .5 参考。.5 补回 xdg-user-dir，日志管道由游戏用户创建，权限为 0600。下表按本机 Linux AMD64 的 Docker Image Size 计量，1 MB 为 100 万字节，不包括挂载的游戏文件、模组和存档。

| 标签后缀 | 大小 | 适用场景 |
| --- | ---: | --- |
| `.4` | 195 MB | 日常开服、REST、定时任务、版本检查、备份与存档管理 |
| `.4-maintenance` | 313 MB | 在运行版上增加 DepotDownloader 和 ICU，按需安装、更新、修复 |
| `.4-full` | 598 MB | 需要 SteamCMD、RCON 或自动暂停时选用 |

运行版仅从固定的 SteamCMD 基础镜像提取 64 位 steamclient.so 和引导证书包，省去 SteamCMD、32 位运行库和下载工具。代理环境、Knock 和 RCON 客户端只在完整版提供。运行版开启 AUTO_PAUSE_ENABLED 或 RCON_ENABLED 会明确报错。ARM64 仅保留 full 构建路径，未实测。

运行版与维护版共享前 14 层，保存两者只需约 313 MB。用 docker save 一起导出并经 gzip -1n 压缩后约 134 MB，单独运行版约 81 MB。导入前核对对应的 .sha256 文件。仅开现有服时可只加载运行版。

```bash
image=madnpc/palworld-server-docker:2.4.2-madnpc.5
docker build --platform linux/amd64 -t "$image" .
docker build --platform linux/amd64 --target maintenance -t "$image-maintenance" .
bash smoke-test.sh "$image"
bash smoke-test.sh "$image-maintenance"
bash test-volume.sh "$image" "$image-maintenance"

# 可选完整版
docker build --platform linux/amd64 --build-arg VARIANT=full -t "$image-full" .
bash smoke-test.sh "$image-full"
```

测试使用断网临时容器、临时卷和模拟游戏程序，不挂载真实存档。

## 依赖更新

- 先评审上游变更和发布记录。基础镜像按 Docker Hub 清单摘要固定。构建时只使用 locks/debian.list 中的 Debian 签名快照，定期更新日期以纳入安全补丁。只有固定快照忽略元数据有效期。
- RCON 源码已跟原有摘要交叉核对，构建时核验 SHA256 和 Go 模块。Supercronic 校验值来自 GitHub 发布页。DepotDownloader 和 Knock 使用从原项目发布地址首次下载计算的 SHA256，缺少独立的发布者校验。更新前应重新核实来源，遇到摘要变化时停止构建并调查。
- 完整版的代理环境使用 CPython 3.13 的平台专用 wheel 清单。更新时在干净环境对指定版本运行 pip install --dry-run --ignore-installed --only-binary=:all: --report report.json，复核每个依赖及来源后按版本、架构记录 SHA256。构建强制 --require-hashes 并执行 pip check。
- 构建上下文仅包含脚本、锁文件与 Dockerfile。请勿加入真实配置、令牌、证书或存档。社区自动暂停模式在启动时生成本地 CA，代理只监听容器回环地址。
- 镜像锁定范围不包含运行时 Steam 游戏更新、挂载的模组或外部服务。发布前应另行检查运行参数和游戏版本，使用新标签，并保留上一版镜像以便回滚。

## 2.4.2-madnpc.5 运维命令

运行和维护服务共享同一数据卷和命令入口。默认入口为 `palctl start`，只启动现有游戏。旧的 `UPDATE_ON_BOOT` 和 `AUTO_UPDATE_WARN_MINUTES` 不再生效。即使设置了固定版本，启动也不会调用更新器。首次安装和版本切换都需要显式操作。原版启动脚本没有共享锁，升级前请先停掉旧容器。

### 安装与启动

Compose 示例只使用本地镜像。检查挂载路径和管理员密码，确保两个服务的 PUID/PGID 一致且数据目录归对应用户所有。维护服务只按需运行。仅空目录首次安装需要第一条命令。

```bash
docker compose run --rm --no-deps maintenance update install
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
docker compose run --rm --no-deps maintenance update apply
docker compose up -d palworld
```

`update repair` 用于缺失清单或损坏安装，必须停服。该操作会全量下载及校验。切换固定版本时将 TARGET_MANIFEST_ID 和所需 Steam 登录信息通过私有环境文件传入维护容器。维护版使用干净的暂存目录，实际更新时需全量下载。需要 SteamCMD 增量更新时把 maintenance 服务的镜像改为 -full 版本，SteamCMD 可能自行升级。版本检查使用 api.steamcmd.net，下载器各限时 900 秒。临时目录需要额外空间。发布按文件替换，遇到普通文件操作错误会尝试回滚，强杀或断电不保证事务完整性。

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

`bash test-volume.sh "$image" "$image-maintenance"` 用临时卷验证模拟安装后能跨容器启动，及运行时拒绝其他容器更新或恢复。未对真实世界存档、真实 Steam 升级、内测分支或 ARM64 做端到端验证。
