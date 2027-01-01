# madnpc 自维护镜像

从上游 2.4.2（9f644f5）开始维护。在本机 PalworldBuild WSL 的仓库目录运行以下命令。默认只构建本地镜像。

```bash
image=madnpc/palworld-server-docker:2.4.2-madnpc.1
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
