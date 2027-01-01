# madnpc 自维护镜像

从上游 2.4.2（9f644f5）开始维护。在本机 PalworldBuild WSL 的仓库目录运行以下命令。默认只构建本地镜像。

```bash
image=madnpc/palworld-server-docker:2.4.2-madnpc.2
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

## 启动和更新（2.4.2-madnpc.2）

建议将已有 .env 中的 UPDATE_ON_BOOT 和 AUTO_UPDATE_ENABLED 都设为 false，普通重启只启动已安装的游戏。Compose 示例使用本地镜像，禁止自动拉取。旧环境变量优先于镜像默认值。

| 场景 | 实际行为 |
| --- | --- |
| 本地启动脚本及 Linux 主程序存在、非空且可执行 | 默认直接启动，缺少 ACF 也可启动。首次缺少程序时仍需联网安装。 |
| UPDATE_ON_BOOT=true | 读取 ACF 中 2394012 的 manifest，查询 api.steamcmd.net 对应分支，curl 最多等待 6 秒。版本相同、查不到、清单无效均跳过。 |
| AUTO_UPDATE_ENABLED=true | 通过原有 cron 计划检查。确认有新版后按原设置倒计时，备份成功才请求停服。重启后重新检查一次。需要 REST API 与容器自动重启策略。 |
| TARGET_MANIFEST_ID 非空 | 明确指定的版本优先。已匹配时直接启动。切换版本需 Steam 凭据，切换失败则退出。 |
| 显式 repair | 在空临时目录重新下载并执行完整校验。只有此模式主动加 validate。 |

SteamCMD 在真正调用时仍可能自更新。每个下载器限时 900 秒，超时后有 15 秒退出宽限。USE_DEPOT_DOWNLOADER=true 可直接使用备用工具。实际更新会延长停服时间，需为临时副本和下载预留额外磁盘空间。SteamCMD 更新从本机游戏副本开始，备用工具从空目录开始。安装脚本不复制 Pal/Saved、backups 和常见模组目录，不删除新版本未包含的旧文件。发布按文件替换，最后更换 ACF。文件操作异常时尝试回滚，突然断电或强杀进程没有完整事务保证。建议更新前另备份游戏和存档。

以下命令在已部署此版本的环境中使用。check 退出码 0 表示有更新，1 表示已是目标版本，2 表示无法确定。update 只有发现差异才会安排停服。repair 必须先停止同一数据卷上的游戏，按实际 PUID、PGID 调整用户。

```bash
docker compose exec -u steam palworld python3 /home/steam/server/server_install.py check
docker compose exec -u steam palworld update
```

```bash
docker compose stop palworld
docker compose run --rm --no-deps -u steam --entrypoint python3 palworld /home/steam/server/server_install.py repair
docker compose up -d --no-deps palworld
```

离线测试使用模拟的版本接口、下载器和游戏入口。未实测真实 Steam 下载、带存档升级、内测分支、固定版本或 ARM64。
