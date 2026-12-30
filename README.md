# One Action

One Action 是 One 平台唯一的公共仓库，也是所有产品统一的分发与部署中心。One User、
AMZ、Browser、Node、Notify、Pay、Object、Market、Template、TV、VPS 等产品源码仓库均保持私有；私有仓库不自行发布
Release、镜像、安装器或生产部署，也不把私有源码复制到本仓库。

One Action 集中维护 GitHub Actions workflow、发布脚本、公开安装器和产物合同。格式、
lint、测试和必要的本地编译门禁在 `make deploy-*` 触发远端工作流之前完成；Action 使用
受保护凭据读取精确的私有源码 commit/tag，再统一构建、分发，并按产品合同部署。公共日志
和产物不得包含私有源码、Token、环境文件或生产凭据。

公开安装器按产品命名空间组织：One Node 使用 `node/{install,upgrade,uninstall}.sh`
及 `node/scripts/`；仓库根目录不提供安装入口。

所有产品都通过 One Action 发布；旧版 One IP（ipbot.net）是独立项目，不接入；新版 One IP（ipwhere.net）以 `ip` 产品接入。当前本地发布入口如下，未在这里列出的产品不应视为已经具备正式分发或部署能力：

| 本地入口 | Action 触发方式 | 发布结果 |
|---|---|---|
| `make deploy-<key>-server` | 标签 `deploy/<key>-server/<version>` → `<key>-server.yml` | `products.json` 中的产品发布 Server 镜像并按 digest 部署，包含 Web |
| `make deploy-<key>-web` | 标签 `deploy/<key>-web/<version>` → `<key>-web.yml` | 同上产品：仅部署 Web，不重启 Server |
| `make deploy-<key>-app` | 标签 `deploy/<key>-app/<version>` → `<key>-app.yml` | browser、mail 发布 Linux、Windows、macOS arm64/x64 安装包；node 发布 Windows、macOS arm64/x64 安装包 |
| `make deploy-node-android` | 本机构建，直接创建 Release `one-node-android-v<version>` | 发布签名的 Android APK（arm64）和应用内更新清单（见「Android APK」） |
| `make deploy-node` | 标签 `deploy/node-runtime/<version>` → `node-runtime.yml` | `ghcr.io/voiceofhu/one-node:<version>`、Linux 双架构二进制、macOS/Windows（监控节点）二进制、Ed25519 + RSA 双签名 `SHA256SUMS` 和公开 One Action Release |
| `make deploy-browser-runtime` | 标签 `deploy/browser-runtime/<version>` → `browser-runtime.yml` | 本地预编译的 One Browser Chromium 运行时包（macOS/Windows/Linux × arm64/x64）+ `SHA256SUMS`，公开 One Action Release `one-browser-runtime-v<version>`（见「Browser Chromium 运行时」） |

`deploy-node` 只触发 Runtime 编译上传；Browser App 只发布产物。One Node 的 Backend 是 Go
（`products.json` 中 `"backend_language": "go"`）：发布时运行 `go vet` 与 `make test`，不提交版本号，
版本通过镜像构建参数 `VERSION` 写入。
One Node 的 Server、节点 Runtime 与客户端都用 Go `replace` 引用共享模块 `voiceofhu/one-node-core`（`../one-node/core`，
`products.json` / `apps.json` 的 `core_repository`）：发布前它须干净、与 `main` 一致且已推送，deploy 标签以 `core_ref`
固定其 SHA，CI 检出到源码旁的 `core/`，Server 镜像以 buildx 命名上下文 `core` 传入。

## Workflow 命名规则

所有工作流直接放在 `.github/workflows/`，使用小写 kebab-case 和 `.yml` 后缀：

- 产品入口：`<product>-<component>[-<purpose>].yml`。产品省略统一的 `one-` 前缀；
  组件使用 `server`、`web`、`app`、`runtime`。例如 `user-server.yml`、
  `browser-app.yml`、`node-runtime.yml`；同一组件存在不同用途时才增加后缀。
- 共用工作流：`reusable-<action>-<target>.yml`，通过 `workflow_call` 调用。
  当前 `reusable-publish-server-image.yml` 负责构建 Web 和 Server 多架构镜像。
- Actions 展示名称使用 `One <Product> <Component> [Purpose]`；共用流程使用
  `Reusable <Action> <Target>`，与文件名对应。

入口只监听自己的 `deploy/<文件名去掉 .yml>/*` 标签，可复用工作流通过
`scripts/github/read-trigger.sh` 读取标签。标准 Server/Web 产品沿用清单驱动的本地入口和定向检查，
见下文「接入标准 Server/Web 产品」。`make validate` 自动发现全部 `.yml` 工作流并检查命名与本地 reusable 引用。

重命名时同步更新标签前缀、`uses` 引用、脚本、测试和文档。文件名与发布合同分开：
`workflow_name`、镜像名、Release tag 和 concurrency 标识不能随文件名机械改写。
新 workflow 须先进入 `main`，推送的标签才能触发它。

## 发布边界

每次真实发布按固定顺序执行：

1. 确认 `one-action` 和源码仓库位于干净分支，origin 指向固定仓库；
2. 确认本地 `one-action/main` 与 `origin/main` 完全一致；
3. Server 发布先自动修复对应 Rust 后端格式，再运行该产品的格式、lint、测试和构建；所有门禁通过后才将格式修改与版本号一起提交；
4. One User 推送版本文件提交；One Node Server、One Node Runtime 和 Browser 三条链路要求本地 HEAD 已与远端分支完全一致；这些链路不创建源码发布 tag；
5. 本地入口 `scripts/release/trigger.sh` 在已发布的 Action `main` 提交上创建注释标签
   `deploy/<workflow>/<version>` 并用普通 `git push` 推送；标签说明逐行写入精确源码 SHA
   （如 `backend_ref=<sha>`）。One Node / App Release workflow 另行创建公开 Release 所需的 `one-*-v<version>` 标签；
6. Action 只拉取固定源码、并行编译 amd64/arm64，并上传镜像或 Release 产物；
7. One User 与 One Node Server 在镜像成功合并后，将 digest-qualified 镜像分别部署到受保护的生产 environment。

本地触发不需要任何 GitHub API Token（不用 `GH_TOKEN`、`gh auth` 或 dispatch API），只用推送
one-action 的 Git 远端权限（SSH）。workflow 启动后由 `read-trigger.sh` 校验：标签必须是注释标签、
指向本次运行的提交且该提交在 `main` 上、只包含该 workflow 需要的 `*_ref=<40 位 SHA>` 行。
仓库 Secret `GH_TOKEN` 只在 workflow 内读取私有源码和发布产物。同一版本标签只能推送一次；
失败重跑使用 Actions 页面的 Re-run，或换一个 `VERSION` 重新发布。

## One Object 自动上传

桌面端 One Browser、One Mail、One Node，One Node Android APK，以及 Node 和 Browser Runtime 共用
[`scripts/release/mirror-release.py`](scripts/release/mirror-release.py)。发布流程先在 GitHub Releases
归档全部文件，成功后立即把本次打包目录中的同一批文件上传到 One Object。桌面端和两个 Runtime
在原发布作业中自动执行，Android 由本地发布脚本自动执行。Server/Web 部署、GHCR 镜像和编译缓存沿用原流程。

脚本核对 GitHub 的资产名、大小、SHA-256 和随包发布的 `SHA256SUMS` 清单。通过后连同签名、更新清单、
许可证和校验文件一起上传。每个文件按 16 MiB 分片，最多同时传 3 个文件。所有文件就绪后才调用一次
`POST /api/releases` 切换下载版本，未完成的发布不会替换当前下载。

One Object 按 Release 标签的产品前缀、平台、架构和包类型分别保存最新一份。例如同一 macOS ARM64 版本的
DMG、更新包和签名各占一个位置。Browser Runtime 只更新本次包含的平台。新旧包在切换期间会短暂共存，
替换下来的文件由 One Object 延迟回收，失败发布留下的未引用文件在暂存期满后回收。重试同一版本时可复用相同内容，
较旧版本不会覆盖更新版本。历史版本从 GitHub 的原标签获取。

### 首次配置

1. 在 One Object 建立只用于公开发布文件的存储接入与独立应用授权。授权只绑定这个接入和一个固定目录
   （如 `one-action/`），授予 `uploads:write`、`files:read`、`files:delete`。在 Object 服务端设置
   `ONE_OBJECT_RELEASE_APP_ID` 为授权 ID、`ONE_OBJECT_RELEASE_STORAGE_ID` 为接入 ID，先完成数据库迁移和服务部署。
2. 在 One Action 仓库的 Actions Secrets 添加 `ONE_OBJECT_API_KEY`，在 Actions Variables 添加
   `ONE_OBJECT_STORAGE_ID`，值为同一接入 ID。可选变量 `ONE_OBJECT_URL` 默认为 `https://object.aicbe.com`。
   选择本地镜像模式或独立补传时使用同名环境变量，需要 Python 3.8+ 和已登录的 `gh`。密钥只供发布端使用。
3. 公开下载地址为 `https://object.aicbe.com/api/releases/{tag}/{name}`。命中时返回 307，默认指向
   60 秒有效的私有存储签名地址。规划中的专用 CDN 为 `https://download.aicbe.com`，绑定独立公开桶后，
   再将其根地址写入服务端 `ONE_OBJECT_RELEASE_CDN_URL`。不要公开含其他应用文件的桶。下载端只保存版本和原始文件名，
   未命中返回 404，此时应回退至同一 GitHub Release 资产。

### 上传失败后补传

缺少授权配置、校验不符或上传失败都会让上传步骤报错。已成功发布的 GitHub Release 继续保留。
桌面端和 Runtime 在 Actions 中选择 **Re-run failed jobs**。发布作业核对原标签、提交和来源说明，
复用本次构建的包，桌面端取回归档时生成的清单，避免日期变化导致摘要不同。不要重新运行已成功的源码准备作业。
Android 使用 Actions 模式时重跑原工作流的失败作业。使用本地镜像模式时，在同一份已发布源码上以原 `VERSION` 运行相同发布命令即可恢复。
在已配置环境变量的 One Action 工作区，用实际的公开 Release 标签单独恢复，无需重新编译、签名或推送发布标签。

```bash
python3 scripts/release/mirror-release.py one-node-v26.1229.1234
```

仅补传时才从 GitHub 重新下载。若仍有原发布目录，可以追加 `--assets release-assets`，脚本会核对文件与
GitHub 归档完全一致。签名文件和更新清单保持原始字节。

## Server + Web 产品（products.json）

Server/Web 产品共用同一套发布实现。`products.json` 记录源码仓库、Cargo/npm 包名、默认公网地址、容器端口、readiness 路径、
部署目录内必须存在的子目录，以及本地 Web 检查命令。镜像 `ghcr.io/voiceofhu/one-<key>`、
Environment `one-<key>-prod`、部署目录 `/opt/one-<key>`、容器/Compose 项目 `one-<key>`、
服务名 `<key>`、本地源码 `../one-<key>/{backend,web}` 由 `scripts/lib/product.sh` 统一推导。

| 产品 | Backend 仓库 | 端口 / readiness | 公网地址 | 部署目录额外要求 | 本地 Web 检查 |
| --- | --- | --- | --- | --- | --- |
| user | `one-user-backend` | `27510/readyz` | `https://oa.aicbe.com` | `cert/` | format:check、lint、test、typecheck |
| object | `one-object-server` | `27525/readyz` | `https://object.aicbe.com` | — | format:check、lint、test、typecheck |
| notify | `one-notify-server` | `27520/readyz` | `https://notify.aicbe.com` | — | lint、typecheck |
| pay | `one-pay-server` | `27521/health/ready` | `https://pay.aicbe.com` | — | lint、typecheck |
| vps | `one-vps-server` | `27545/readyz` | `https://vps.aicbe.com` | — | lint、typecheck |
| ip | `one-ip-server` | `27547/readyz` | `https://ipwhere.net` | — | lint、typecheck |
| ssh | `one-ssh-server` | `27550/readyz` | `https://ssh.aicbe.com` | — | lint、typecheck |
| amz | `one-amz-server` | `27512/healthz` | `https://amz.aicbe.com` | — | lint、typecheck |
| mail | `one-mail-backend` | `27540/readyz` | `https://mail.aicbe.com` | — | format:check、lint、test、typecheck |
| market | `one-market-server` | `27555/readyz` | `https://market.huzhihui.com` | — | format:check、lint、test、typecheck |
| template | `one-template-server` | `27543/readyz` | `https://tpl.aicbe.com` | — | format:check、lint、test、typecheck |
| tv | `one-tv-server` | `27553/readyz` | `https://tv.huzhihui.com` | — | format:check、lint、test、typecheck |
| ad | `one-ad-backend` | `27557/readyz` | `https://ad.aicbe.com` | — | format:check、lint、test、typecheck |

各 Backend 仓库提供 `deploy/docker/Dockerfile` 与 `deploy/docker/docker-compose.yml`；Compose 服务名为
`<key>`，镜像内 Web 位于 `/opt/one-<key>/web-dist`，运行时从挂载的 `/opt/one-<key>/web/current` 托管。
One Node Server 使用根目录 `Dockerfile` 与 `deploy/docker-compose.yml`，Compose 服务名为 `server`，
容器名为 `one-node-server`，镜像内 Web 位于 `/app/web-dist`，运行时从挂载的 `/app/web/current` 托管。
Server 镜像发布到 `ghcr.io/voiceofhu/one-node-server`；`ghcr.io/voiceofhu/one-node` 用于 Node Runtime。
One Browser 也使用根目录 `Dockerfile` 与 `deploy/docker-compose.yml`，保留 Compose 服务 `server`、
容器 `one-browser-server` 和镜像仓库 `ghcr.io/voiceofhu/one-browser-backend`，Web 目录沿用上述 `/opt/one-browser` 布局。
One AMZ 以单容器 `all` 模式同时运行 API 与全部后台 Worker；One Mail 的镜像需要 OpenSSL（IMAP/SMTP 的 native-tls）。
One AMZ 的 Web 健康检查使用 `/login`；`/` 属于公开店铺路由，未配置店铺的管理域名会按契约返回 404。
每个产品的 pnpm 版本也记录在 `products.json`，镜像构建与独立 Web 构建使用同一版本。

```mermaid
flowchart TD
    start[make deploy-{key}-server] --> plan[生成版本并检查 Action/Backend/Web 三个仓库]
    plan --> action[确认 one-action HEAD 等于 origin/main]
    action --> fix[修复当前 Rust Backend 格式: fix-servers]
    fix --> contract[validate-{key}]
    contract --> backend[Backend: cargo fmt --check + make test]
    backend --> web[Web: frozen install + products.json 中的检查]
    web --> version[提交并推送 Backend 格式修改与 Backend/Web 版本文件]
    version --> control[推送标签 deploy/{key}-server/{version}<br/>说明中写精确 Backend/Web SHA]
    control --> resolve[reusable-deploy-server.yml 读取标签并校验调用方、清单和 SHA]
    resolve --> image[amd64 + arm64 原生构建，发布 OCI index]
    image --> deploy[SSH + Compose 部署精确 digest，激活镜像内 Web]
    deploy --> result[本机与公网 readiness 通过，否则回滚容器和 Web]
```

| 层 | 文件 |
| --- | --- |
| 本地入口 | `scripts/release/release-server.sh <key>`、`scripts/release/release-web.sh <key>` |
| Workflow | `<key>-server.yml` / `<key>-web.yml` 只监听自己的 deploy 标签并传入 `product`，逻辑在 `reusable-deploy-server.yml`（`web_runtime` 为 `next` 的产品用 `reusable-deploy-server-next.yml`，多一个 Web 镜像发布 job）/ `reusable-deploy-web.yml` |
| 服务器部署 | `scripts/deploy/deploy-server.sh`、`scripts/deploy/deploy-web.sh`（`PRODUCT=<key>`） |
| 测试 | `tests/products_test.sh`（清单与入口一致），`release-*_test.sh`、`deploy-*_test.sh` 对每个产品实跑 |

- `make deploy-<key>-server` 发布 Server 镜像并激活镜像内 Web；`make deploy-<key>-web` 只检查并发布 Web，
  不依赖 Server checkout，不重启 Server。首次先部署 Server 建立 `/opt/one-<key>/web` 持久化目录与挂载。
- 均支持 `VERSION=26.912.1200` 和 `DRY_RUN=true`（只显示计划）；本地检查 `make validate-<key>`。
- 可复用 workflow 校验调用方必须是 `voiceofhu/one-action/.github/workflows/<key>-server.yml`（或 `-web.yml`），
  源码仓库固定取自清单。Server 与 Web 共享部署锁，保留旧静态资源，健康检查失败时回滚。
- 每个 Environment `one-<key>-prod` 需要 Secrets `DEPLOY_HOST`、`DEPLOY_USER`、`DEPLOY_SSH_KEY`、
  `DEPLOY_KNOWN_HOSTS`，可选 `DEPLOY_PORT`（默认 22）；仓库 Secret `GH_TOKEN` 读取私有源码并发布 GHCR。
  可选 Variables `DEPLOY_URL`（默认取清单公网地址）、`DEPLOY_REMOTE_DIR`（默认 `/opt/one-<key>`）。
- 服务器预置可写部署目录、`.env`、Docker Compose、curl、flock 和外部数据库网络（默认 `db-networks`）；
  数据库须事先初始化，部署不会运行 SQL。服务环境配置以各 Backend README 和 `.env.example` 为准。

### 接入标准 Server/Web 产品

1. 在 `products.json` 增加一条产品记录。产品键由小写字母和数字组成，以字母开头。
   静态 Web 可参考 `template`，独立 Next.js Web 可参考 `user` 的 `web_runtime` 和 `web_port`。
   Make 目标、批量发布和定向校验共用此清单，不再另行维护产品名列表。无参数批量发布按键名排序，分阶段升级请显式选取产品。
2. 在 One Action 根目录手动运行下列命令。以新产品 `demo` 为例，第一条只预览，
   第二条才在本地创建 `demo-server.yml`、`demo-web.yml`，不提交、不推送也不触发工作流。

```bash
bash scripts/product-entries.sh demo
bash scripts/product-entries.sh demo --write
```

3. 脚本复用已审核的标准入口，保留独立标签、调用方校验、精确源码版本、发布权限和部署锁。
   已有文件不会被覆盖。Node、Browser、Go 和共享核心模块的特殊流程仍单独维护。
   审阅两个文件并沿用原有发布门槛。工作流及清单须先进入受信任的 `main` 才能发布。

标准 One Web 应用可从 OA 下载**不含密钥的接入配置**，保存在仓库外。
本地设置 `ONE_DEMO_OA_CONFIG` 后，生成入口以及发布 Server/Web 前会核对原点、精确 `/callback`、
资源、S256 PKCE 和四项权限。该配置不会被复制到本仓库或发布标签。不要使用凭据 JSON。

```bash
export ONE_DEMO_OA_CONFIG="$HOME/private/demo-config.json"
bash scripts/product-entries.sh demo
```

校验使用产品的 `public_url` 和 `user.public_url` 指定的 One User 签发方。若受保护环境设置了
`DEPLOY_URL`，可在本地用 `ONE_DEMO_DEPLOY_URL` 和 `ONE_USER_DEPLOY_URL` 分别指定业务与签发方地址。
这些本地变量不会改变线上目标。部署环境可独立声明非敏感变量 `APP_PUBLIC_URL`，
部署脚本会在替换版本前将它与最终公网地址比较。缺少这些可选声明时保留既有流程，仅校验地址格式。
这些检查不会读取业务环境文件，也不替代公网健康检查与回滚。

## 桌面客户端（apps.json）

One Browser、One Mail 与 One Node PC 客户端（Tauri）共用 `reusable-publish-tauri-app.yml`。`apps.json` 记录源码仓库、
本地目录、Cargo 包名、pnpm 版本和 macOS 专用配置；Release 标签统一为
`one-<key>-app-v<version>`，入口为 `<key>-app.yml`。可选字段：

- `platforms`：构建矩阵名（`linux-amd64`、`windows-amd64`、`macos-arm64`、`macos-amd64`），默认全部；
- `web_repository`：随包内置的 Web，CI 检出到客户端旁的 `../web`，deploy 标签另以 `web_ref` 固定其 SHA；
- `core_repository`：sidecar 用 Go `replace` 引用的共享模块（One Node：`voiceofhu/one-node-core`，规则语言 `rulespec` 等），CI 检出到客户端旁的 `../core`，deploy 标签另以 `core_ref` 固定其 SHA；
- `go_version_file`：客户端内 go.mod 路径，CI 据此安装 Go，用于构建 sidecar。
- `runners` 按平台替换默认 runner。One Mail 使用 `macos-15`，One Node 使用标准 `macos-15-intel`。两者都在同一台主机上依次构建 ARM64 和 x64，并分别签名、公证和校验。
  只有两个 macOS 目标都启用且 runner 和打包类型相同时才合并作业。One Browser 保持分开构建。
  Intel Mac runner 上 pnpm 11 由 npm 安装（pnpm/pnpm#11423）。
- `updater_config`：打开 Tauri 应用内更新的客户端配置（One Node：`src-tauri/tauri.updater.conf.json`，
  即 `bundle.createUpdaterArtifacts`）。有此字段时 macOS 另打 `.app`（生成 `.app.tar.gz`），各平台更新包与
  minisign `.sig` 一并上传，发布作业生成 `latest.json`（Tauri 静态格式，下载地址为本 Release 资源）；
  签名私钥只由该客户端的入口 workflow 以 `TAURI_SIGNING_PRIVATE_KEY(_PASSWORD)` 传入（仓库 Secrets
  `ONE_<KEY>_APP_UPDATER_KEY`、`ONE_<KEY>_APP_UPDATER_KEY_PASSWORD`，如 `ONE_NODE_APP_UPDATER_KEY`），缺失时构建前即失败。
  node、mail、browser 都已开启；私钥只在各客户端仓库的本地目录（node：`updater-signing/`，mail、browser：`cert/`），不提交。

同一作业只检出一次源码、安装一次依赖并写入一次版本号。One Node 复用本次构建的 Web 页面，按目标架构分别编译 Go 客户端和 Swift 组件。
两套包各自完成签名、公证和 Gatekeeper 检查后，分别上传为 `macos-arm64` 和 `macos-amd64` 产物。任一架构失败都会阻止发布。
重跑失败的 macOS 作业会重新构建这两个架构。

One Mail、One Browser 和 One Node 的 macOS 正式包使用南昌堂瓦里团队（`9B6A64W7XJ`）的 Developer ID Application 签名。
在 One Action 的 Actions Secrets 中配置 `APPLE_CERTIFICATE`（含私钥的加密 `.p12` 经 Base64 编码）、
`APPLE_CERTIFICATE_PASSWORD`、`APPLE_ID` 和 `APPLE_PASSWORD`（Apple 账户的 App 专用密码）。
One Mail 源码仓库的独立发布工作流也读取这四项。Tauri 在生成更新包前为 App 签名、公证并附加票据；发布工作流随后为 DMG 提交公证并附加票据。
One Action 查询 DMG 公证状态遇到 `NSURLErrorDomain Code=-1001` 时，依次等待 5、15、30 秒，用同一提交 ID 重试查询。仅在收到 `Accepted` 后附加票据。
One Action 在上传前检查 DMG，并解开最终的 `.app.tar.gz` 检查其中的 App。任一产物未通过 Gatekeeper 检查，工作流就停止发布。

| 客户端 | 源码仓库 | 本地目录 | 正式版连接地址 |
| --- | --- | --- | --- |
| browser | `voiceofhu/one-browser-app` | `../one-browser/app`（Web：`../one-browser/web`，随包内置） | 内置页面，接口 `https://browser.aicbe.com` |
| mail | `voiceofhu/one-mail-app` | `../one-mail/app` | `https://mail.aicbe.com` |
| node | `voiceofhu/one-node-app` | `../one-node/app`（Web：`../one-node/web`，随包内置；共享模块：`../one-node/core`） | 默认内置页面（离线版本）；设置里可切到远程版本 `https://marseo.eu.org/pc`，不可达时回落内置页面 |

- `make deploy-<key>-app` 要求 one-action 与 `origin/main` 一致、客户端仓库干净、HEAD 与 `main` 一致且已推送，本地运行依赖安装、`scripts/*.mjs` 语法检查、
  `scripts/tests` 存在时的 Node 测试，以及 `cargo fmt`、Clippy（warnings 视为错误）和 `cargo test`，通过后推送 `deploy/<key>-app/<version>` 标签固定精确源码 SHA。
- 客户端仓库须提供 `scripts/update-version.mjs`；CI 在各平台打包前写入 package.json、`tauri.conf.json`、Cargo.toml 与 Cargo.lock 的版本。
- 客户端提供 `scripts/prepare-bundle.mjs` 时（One Node：Go `one-node-client` sidecar、Windows 的 `wintun.dll`），本地校验在 Rust 检查前先运行它；
  CI 由 Tauri 的 `beforeBuildCommand` 按目标平台运行。带 `web_repository` 的客户端，其 `../web` 同样须干净、与 `main`（`ONE_<KEY>_APP_WEB_REF`）一致且已推送；
  带 `core_repository` 的客户端，其 `../core` 也一样（`ONE_<KEY>_APP_CORE_REF`），本地 `go test` 与 CI 构建都用这份源码；
  带 `go_version_file` 的客户端另跑 `go vet` 与 `go test`。
- 已存在的 Release 或标签不会被覆盖；源码仓库不打发布标签，标签只在 One Action 上绑定本次 Action SHA。
- 客户端加载远端页面：正式版连接上表地址，开发版连接本机 Backend；对应的 Server/Web 先按「Server + Web 产品」部署（One Node 客户端的 `/pc` 页面随 `deploy-node-web` 上线，宜先于客户端发布；线上缺 `/pc` 时客户端 8 秒后改用内置副本）。

## Android APK

桌面端用 `make deploy-node-app` 发布，Android APK 用 `make deploy-node-android` 独立发布。两个入口可分别指定 `VERSION`。
Android 签名密钥保存在客户端目录的 `android-signing/`，应用内更新还需要 `updater-signing/` 内的 minisign 密钥和密码。

```bash
make deploy-node-android                  # 版本默认上海时间，或 VERSION=...
make deploy-node-android DRY_RUN=true     # 只看计划
make deploy-node-android ANDROID_PUBLISH=actions  # 本机签名，Actions 发布并镜像
```

`make deploy-node-apk` 和 `make deploy-node-andorid` 也可进入同一个 Android 发布流程。

`scripts/release/release-android.sh` 要求 one-action 与 `origin/main` 一致、客户端仓库干净且已推送（与
`deploy-<key>-app` 相同），Release `one-<key>-android-v<version>` 不存在，再在工作区写入版本、运行客户端的
`make android-release-apk`（需 JDK 17、Android SDK/NDK、Rust Android target），用 `apksigner verify` 校验签名、
`aapt2` 校验 `versionName`。通过后（`stamp_source` 时）提交并推送版本，再用本机 `gh` 在 one-action 上创建绑定当前
Action SHA 的 Release。若本机没有 `ONE_OBJECT_API_KEY` 且未指定 R2，One Node 默认只将四个产物上传到草稿，
随后从 `main` 触发 `node-app-android.yml`。本地命令返回表示已提交发布任务，须在 Actions 确认最终结果。
工作流要求触发者与草稿作者一致，校验草稿 ID、版本、来源提交、签名证书、更新清单和本地校验文件摘要。
只有校验通过才将草稿公开并调用 One Object。草稿上传后若触发失败，在相同提交上用相同版本重试。
已配置专用本地镜像凭据的环境可指定 `ANDROID_PUBLISH=local`。保留本机签名密钥，切勿上传签名目录。

One Node 发布 `one-node-android-<version>.apk`、`SHA256SUMS`、APK 的 minisign
签名和 `android.json` 更新清单。宣传页的 Android 下载入口和应用内更新都从 One Node 后端读取新版本。
默认只通过 One Object 同步 APK、签名、更新清单和校验文件。仅在旧后端仍设置 `ONE_NODE_ANDROID_DOWNLOAD_URL`
的过渡期间，显式设置 `ANDROID_R2_BUCKET` 并让 `ANDROID_R2_PREFIX`（默认 `one-node/android/`）匹配下载路径。
该兼容配置会额外直传带版本号的 APK，One Object 无法自动清理这些历史文件。迁移后移除旧地址与直传配置。
APK 构建失败会恢复工作区，可单独重试 Android 发布。

## Browser Chromium 运行时

Chromium 无法在 Actions 上编译：私有仓库 `voiceofhu/one-browser-chromium` 在本地打包，`browser-runtime.yml`
只校验并转发产物，不检出、不编译源码。

1. Chromium 仓库的 `make release` 把 `dist/` 下的
   `one-browser-chromium-<platform>-<arch>-<asset_version>-<sha256>.tar.gz`（platform ∈ macos/windows/linux，
   arch ∈ arm64/x64，`<sha256>` 为文件本身的 64 位小写十六进制）用本机 `gh` 上传到该仓库的预发布
   Release `runtime-v<version>`（prerelease、非 latest）；
2. 然后调用 One Action 入口（路径用变量传入，不依赖相对目录）：

   ```bash
   make -C "$ONE_ACTION_DIR" deploy-browser-runtime VERSION=<version> CHROMIUM_REF=<40 位 main SHA> [DRY_RUN=true]
   ```

   `VERSION` 必填（无自动生成，须等于暂存 Release 的版本），`CHROMIUM_REF` 必须是已推送到 `main` 的
   精确 commit。入口 `scripts/release/release-browser-runtime.sh` 要求 one-action 在 `main`、干净且与
   `origin/main` 一致，运行 `make validate-browser-runtime` 后推送注释标签
   `deploy/browser-runtime/<version>`，标签说明只有一行 `chromium_ref=<sha>`（不支持 `src_ref` 等其他行，
   `read-trigger.sh` 会拒绝）；
3. Action 用 `GH_TOKEN` 确认 `chromium_ref` 在 `main` 上、暂存 Release 存在且 One Action 同名 Release 不存在，
   下载全部资源后由 `scripts/release/browser-runtime-assets.sh` 校验：至少一个包，所有文件名都符合上述格式、
   实际 SHA-256 与文件名一致、每个 platform/arch 至多一个包、每个包内 `.one-browser-chromium-version`
   一致；任何其他文件都拒绝。随后写 `SHA256SUMS`（`write-checksums.sh`），在 One Action 上创建绑定本次
   Action SHA 的 `one-browser-runtime-v<version>` 标签（已存在必须指向同一提交，不移动、不覆盖），以
   `--verify-tag --latest=false` 发布 `One Browser Runtime <version>`，说明列出 Chromium 版本、
   `chromium_ref` 和每个包的平台、架构、大小与 SHA-256。

包的 `asset_version` 可以早于 `<version>`（不同平台分别打包）。Release 一经发布不可修改；工作流失败时修好
暂存 Release 后在 Actions 页面 Re-run，或换一个 `VERSION`。`GH_TOKEN` 需要读取 `voiceofhu/one-browser-chromium`
内容与 Release 的权限；One Action Release 使用仓库 `GITHUB_TOKEN`（`contents: write`）。

## 使用

默认版本按上海时区生成三段数字，也可显式指定：

```bash
make deploy-user-server VERSION=26.821.1200
make deploy-node-server VERSION=26.821.1200
make deploy-node VERSION=26.821.1200
make deploy-browser-app
make deploy-node-app
make deploy-browser-server
```

One User 和 One Node 目标执行各自产品的本地检查；Browser App 在推送标签前安装锁定依赖、检查 Node 脚本语法，并运行 Rust fmt、Clippy 和测试；失败即停止，成功后将本地校验过的源码 SHA 交给工作流构建。App 工作区须干净，HEAD 须匹配配置的源码 ref。App 默认使用与其他部署入口相同的上海时间版本（YY.MMDD.HHmm，去除各段前导零），也可通过 `VERSION=...` 显式指定；不再复用源码 package.json 的旧版本。CI 在各平台打包前调用 App 的 `scripts/update-version.mjs`，同步写入 package.json、Tauri 配置、Cargo.toml 和 Cargo.lock，版本修改仅发生在 CI 检出目录。构建前先检查同名 Release，已存在或无法确认时停止，发布阶段仍保留不可覆盖保护。同一分钟内重复发布时需等下一分钟或指定未使用的版本。 与 One Node 一样，App 发布时在 one-action 公共仓库显式创建 `one-browser-app-v<版本>` tag，绑定本次 Action SHA；已有 tag 必须指向相同提交，禁止移动或覆盖。创建 Release 使用 `--verify-tag --latest=false`，源码 SHA 记录在发布说明中，源码仓库不打发布 tag。Browser Server/Web 在本地校验后推送 deploy 标签。`browser-app.yml` 从标签读取源码 SHA，所有平台统一检出该 SHA。生产页面地址由 App 的 `src-tauri/tauri.conf.json` 管理（`https://browser.aicbe.com`），无需设置 Action 后端地址变量。修改 workflow 后须先推送到 `main`，新入口才能被标签触发。源码仓库不创建发布 tag；One Node Server 不修改 Web 版本，One Node Runtime 和 Browser 也不修改源码版本。只查看计划时显式启用 dry-run；dry-run 不运行
产品检查、不修改文件、不创建或推送标签：

```bash
make deploy-user-server DRY_RUN=true
make deploy-node-server DRY_RUN=true
make deploy-node DRY_RUN=true
make deploy-browser-app DRY_RUN=true
make deploy-node-app DRY_RUN=true
make deploy-browser-server DRY_RUN=true
```

版本必须是无 `v` 前缀、无前导零的 `<major>.<minor>.<patch>`。

## 本地门禁

本地需要 `jq`、`shellcheck`、`actionlint`、`zizmor`、`ruby`、`node` 和 `python3`：

```bash
brew install jq shellcheck actionlint zizmor
```

自动修复 Rust 后端格式：

```bash
make fix
make fix-servers PRODUCTS="object user pay amz browser"
```

`fix` 与 `fix-servers` 是同一入口，默认处理 `products.json` 中所有 Rust 后端，
也可用 `PRODUCTS` 选择产品；Go 后端 One Node 会跳过。命令仅执行 `cargo fmt --all`
写回格式，不运行检查、编译或部署。源码路径沿用 `SOURCE_ROOT` 与各产品的
`ONE_<PRODUCT>_BACKEND_DIR` 配置。

`make deploy-<key>-server` 和批量 `make deploy-servers` 会在各产品的本地校验前
自动执行该产品的 `fix-servers`。全部门禁通过后，Rust 后端的格式修改与版本号一起提交、
推送；校验失败则停止，格式修改保留在工作区，不提交、不推送。发布入口仍要求运行前
源码仓库干净，`DRY_RUN=true` 不执行格式修复。

基础检查：

```bash
make validate
make validate-user
make validate-node-runtime
make validate-browser-runtime
make node-check
make node-bundle-installers
```

`make validate` 检查全部活跃 shell、workflow YAML 和发布契约，并运行 One Node 生命周期 fixture。
每个范围都会对相关 workflow 运行 actionlint（含 shellcheck）和 zizmor 离线安全审计；
规则例外分别记录在 `.github/actionlint.yaml` 和 `.github/zizmor.yml`，单个步骤的例外使用
`# zizmor: ignore[...]` 注释并写明原因。
`make validate-<key>`、`make validate-<key>-web` 按清单中的产品和 Web 运行方式执行相应的发布和回滚测试。
Server/Web 发布会在本机复用同一干净 Action 提交、范围和工具版本的契约检查结果。手工执行 `make validate-*` 会重新跑检查，业务代码的类型检查和测试每次发布也会执行。
`make validate-node-runtime` 只检查 One Node Runtime 的安装生命周期、标签触发、构建和 Release 合同；
`deploy-node` 使用这一范围，并在 Node 源码仓库运行 `fmt-check test-all test-e2e`，Linux 双架构由 CI 编译。
`make validate-browser-runtime` 只检查 Browser Chromium 运行时的入口、标签解析、包校验和 Release 合同。
真实 `deploy-*` 还会执行产品门禁：

- One User：Backend fmt/test；Web frozen install、format、lint、test、typecheck；
- One Node Server：Backend `go vet` 与 `make test`；Web 按 `products.json` 的 `web_gates`；
- One Node Runtime：本地运行格式检查、单测和升级 E2E。

Browser App 要求本地源码仓库干净、已推送且 Rust 门禁通过，再推送标签固定
精确源码 SHA。

Web 生产包在 GitHub 按标签固定的源码构建。打包错误会在标签推送后报告，部署步骤只在构建成功后执行。

## Action 结构与时间上限

- One User / One Node Server：2 分钟源码解析；amd64 和 arm64 原生 runner 并行构建，
  每个最多 20 分钟；OCI index 合并最多 3 分钟。
- One User / One Node Server 部署：镜像发布成功后运行，各自最多 20 分钟，同一产品同一时间只允许一个生产部署。
- One Node Runtime 的源码解析最多 2 分钟。两个架构并行编译和推送，每个最多 15 分钟。
  OCI index 发布最多 5 分钟。校验、签名、GitHub Release 发布和 One Object 上传合计最多 8 分钟。
- One Node App 和 One Mail App 的 macOS 双架构作业共用 120 分钟。Windows 和 One Mail 的 Linux 作业与它并行，各自最多 45 分钟。
- One Browser App 的 Linux、Windows、macOS ARM64 和 macOS x64 分别并行打包。
- 三个桌面 App 的发布作业各最多 25 分钟，含 GitHub Release 发布步骤（最多 5 分钟）和 One Object 自动上传。
- One Browser App Server：复用 Web+Backend 双架构镜像发布器；
- One Browser Runtime 的源码解析最多 2 分钟，下载、校验、发布预编译包和 One Object 上传合计最多 30 分钟。

Action 中没有 fmt、lint、test、race、e2e 或 installer lifecycle；双架构 Docker 构建使用
按产品和架构隔离的 GHA layer cache。One User 与 One Node Server 保留各自隔离的
SSH/Compose 部署步骤。

Mail Server 的 Cargo 依赖层和桌面 App 的 Rust / Go 编译缓存按产品、平台存放于私有 GHCR 包 `ghcr.io/voiceofhu/one-action-build-cache`。
首次运行通过已有的 `GH_TOKEN` 写入空清单并确认包为 private 后才上传缓存。凭据需要能读取该包的可见性和读写包。缓存不可用时继续常规构建。桌面端首次构建或依赖、工具链更新后上传快照，后续版本复用。
不同版本可并行；相同产品、相同版本的重复触发由 concurrency group 串行保护。

## Workflow 安全约定

- 所有第三方 Action 固定到完整 commit SHA，并以 `# vX.Y.Z` 注释标注版本；
  `.github/dependabot.yml` 每周合并提交一个更新 PR（新版本发布 7 天后才提出）。
- Workflow 顶层只授予 `contents: read`；`contents: write`、`packages: write` 只写在需要的 job 上。
- `actions/checkout` 一律 `persist-credentials: false`；标签内容只由 `read-trigger.sh` 严格解析，
  其输出先进入 `env` 再在 shell 中使用，不直接拼接进脚本。

## GitHub 配置

`one-action` 仓库需要配置 Repository Secret `GH_TOKEN`，用于：

- 读取固定的私有源码仓库；
- 向 `ghcr.io/voiceofhu/*` 推送架构镜像和 OCI index；
- 在 `voiceofhu/one-action@one-node-v<version>` 创建并上传公开 One Node Release。
- 在 One Action 创建 One Browser App 的产品前缀 Release。
- 读取 `voiceofhu/one-browser-chromium` 的提交与暂存 Release `runtime-v<version>`（Browser Chromium 运行时）。

One Node 的构建使用 `contents: read`；Release job 使用仓库 `GITHUB_TOKEN` 的 `contents: write`。

One User 和 One Node Server 分别使用受保护的 `one-user-prod`、`one-node-prod` environment，并需要：

- Secrets：`DEPLOY_HOST`、`DEPLOY_PORT`（可选，默认 `22`）、`DEPLOY_USER`、
  `DEPLOY_SSH_KEY`、`DEPLOY_KNOWN_HOSTS`；
- Variables：`DEPLOY_REMOTE_DIR`、`DEPLOY_URL`。One User 默认 `/opt/one-user` 与
  `https://oa.aicbe.com`；One Node Server 默认 `/opt/one-node` 与
  `https://marseo.eu.org`。

部署 job 使用 `GH_TOKEN` 让服务器临时登录 GHCR，部署后始终尝试退出 Registry；服务器
Compose 文件来自同一 Backend/Server 源码 commit；One User 检查 `/readyz` 和首页，
One Node Server 检查 `/api/healthz` 和首页。

## One Node 生命周期入口

稳定入口位于：

```text
node/install.sh
node/upgrade.sh
node/uninstall.sh
```

安装器未指定 `ONE_NODE_VERSION` 时会选择 `one-action` 仓库最新的 `one-node-v<version>` Release；显式设置版本
可固定安装或回滚。完整参数和生命周期约束见 [node/README.md](node/README.md)。

安装成功后会保留 `/opt/one-node/install.sh`。在节点服务器执行
`sudo /opt/one-node/install.sh` 可进入交互菜单；也可使用 `--status`、
`--doctor`、`--upgrade`、`--rollback`、`--restart`、`--logs` 和
`--uninstall --yes` 直接管理 Native 或 Docker 节点。状态输出包含运行模式、版本、
PID、内存、运行时长和服务/容器状态。

## 目录

```text
.github/workflows/   产品入口和一个 Web+Backend 复用发布工作流
node/                One Node 安装、升级、卸载和本地 fixture
scripts/release/     本地发布入口与上传辅助脚本
scripts/deploy/      各产品 SSH、Registry、Compose 和 Web 部署脚本
scripts/github/      CI 内读取并校验 deploy 标签（read-trigger.sh）
tests/               各发布链的本地契约测试
make/                Makefile 子模块：config（变量）、deploy（发布目标）、validate（校验目标）、node（生命周期测试）
```

本地 YAML、shell 和测试通过只能证明提交内容满足当前发布契约；GHCR Package 权限、Runner
可用性、真实远端上传和服务器部署仍需由首次 GitHub Actions 运行证明。

## Browser Server 与 Web 发布

`make deploy-browser-server` 按 One Node Server 的流程校验源码、发布双架构镜像并部署。
每次 Server 部署都会将镜像内配套 Web 切换到 `/opt/one-browser/web/current`；失败时同时回滚 Server 和 Web。
`make deploy-browser-web` 只校验 Web、构建生产静态文件并通过 SSH 发布，失败回滚到上一目录，不构建或重启 Server。
Web 目录通过只读挂载提供给 Server，两个工作流共用部署锁。

先执行一次新版 Server 部署以建立持久化 Web 挂载，再使用独立 Web 发布。
两条链使用 `one-browser-prod` environment，与 One Node Server 一样配置 `DEPLOY_HOST`、`DEPLOY_PORT`、
`DEPLOY_USER`、`DEPLOY_SSH_KEY`、`DEPLOY_KNOWN_HOSTS` secrets，以及源码/镜像凭据 `GH_TOKEN`。
`DEPLOY_REMOTE_DIR` 默认 `/opt/one-browser`，`DEPLOY_URL` 默认 `https://browser.aicbe.com`。
服务器目录应预先存在且包含生产 `.env`；反向代理指向本地 27514 端口。

## One Node Web 独立更新

`make deploy-node-web` 在本机安装锁定的 Web 依赖、执行 lint 和 TypeScript 检查，
然后推送 `deploy/node-web/<version>` 标签触发 `node-web.yml`，由 CI 构建并上传静态文件并切换 `/opt/one-node/web/current`。
不编译后台、不发布后台镜像、不重启后台容器；健康检查失败时回滚 Web。
首次需先通过新版 `make deploy-node-server` 部署带持久化 Web 挂载的 Compose。
独立更新的 Web 在普通容器重启/重建后仍保留；再次发布 Server 时切换到新镜像配套 Web。
使用现有 `one-node-prod` environment 的 SSH secrets、`DEPLOY_REMOTE_DIR` 和 `DEPLOY_URL`，
默认目录 `/opt/one-node`，默认站点 `https://marseo.eu.org`；与 Server 发布共用部署锁。
`make validate-node-web` 检查此发布链，`make deploy-node-web DRY_RUN=true` 只显示计划。

Browser 与 Node 的 Web 均由后台在 `/` 路由提供，API 路由保持不变。
