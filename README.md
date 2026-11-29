# dsh-menu

DeepSeek Harness（Web 版，**免 token 访问**）的一键安装 + 运维菜单脚本。

一个文件做两件事：装一套能长期跑的服务；装完变成管理菜单，查日志、探活、重启、升级、自更新全在里面。

---

## 运行环境

| 项目 | 要求 |
| --- | --- |
| 系统 | Linux + systemd（Ubuntu 20.04+ / Debian 11+ 实测可用；CentOS/RHEL 未验证） |
| 架构 | `x86_64`（amd64）或 `aarch64`（arm64） |
| 运行身份 | **普通用户**，脚本内部自己调 `sudo`（不要 `sudo bash dsh.sh`） |
| 依赖命令 | `bash`、`curl`、`tar`、`ss`、`systemctl`（Ubuntu 默认都有） |
| 网络 | 需要外网：下载 Node 运行时 + npm 包。国内网络建议在第 1 步选 npmmirror 源 |
| 端口 | 需要**两个连续空闲端口**：对外端口（默认 3080）+ 内部端口（3081） |
| 资源 | 磁盘预留 500MB 以上；1GB 内存的虚拟机可跑 |
| 权限 | 只有写 systemd 单元需要 `sudo`，其余全在用户目录里，不污染系统 |

不满足会直接报错退出，不会装一半留坑。Node 装到 `~/.local/node`，**不动系统的 node**，也不改 `npm` 全局配置以外的任何东西。

---

## 装完得到什么

```
浏览器                    本机（Ubuntu）
─────────                ──────────────────────────────────────
                         dsh-gateway（0.0.0.0:3080）
 http://IP:3080/  ──────▶   ├─ 从 web.log 取最新 token，服务端兑换
 地址栏干净，无需 token      ├─ 写入 cookie，返回页面
                         │
                         └─▶ dsh web（127.0.0.1:3081）
                             只监听回环，外网/内网都碰不到
```

具体效果：

1. **一个入口地址**：`http://<你的IP>:3080/`，浏览器直接打开就能用，地址栏不带 `?token=xxx`。
2. **开机自启**：两个 systemd 服务 `enabled`，虚拟机/物理机重启后自动起来，不用手动拉。
3. **崩溃自愈**：`Restart=always` + `RestartSec=5`，dsh 进程挂了 5 秒内自动重拉。
4. **本体不暴露**：dsh 只监听 `127.0.0.1:3081`，只有同机的网关能连，外部拿不到它的端口。
5. **不用记命令**：装完运行 `dsh-menu`，状态、入口地址、日志全在菜单里。
6. **配置可复用**：端口/地址/npm 源写在 `~/.dsh/install.conf`，重装默认值就是上次的。

装在哪：

| 内容 | 位置 |
| --- | --- |
| Node 运行时 | `~/.local/node/` |
| dsh 可执行 | `~/.local/bin/dsh` |
| 网关脚本 | `~/.local/bin/dsh-gateway.mjs` |
| 本菜单脚本 | `~/.local/bin/dsh-menu` |
| dsh 运行日志（含 token） | `~/.dsh/web.log` |
| 网关日志 | `journalctl -u dsh-gateway` |
| 安装配置 | `~/.dsh/install.conf` |
| systemd 单元 | `/etc/systemd/system/dsh-{web,gateway}.service` |

---

## 一键运行（打开菜单）

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/WHVUc5kE/dsh-menu/main/dsh.sh)
```

一键**直接安装**、不弹菜单：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/WHVUc5kE/dsh-menu/main/dsh.sh) install
```

> ⚠️ 请用 `bash <(curl …)` 这种写法，**不要**用 `curl … | bash`。
> 管道会把 stdin 占掉，脚本里的交互提问（端口、访问地址、确认）会读不到输入，直接跳过。`<()` 方式 stdin 仍是你的终端，交互正常。

## 装好之后：用本地副本，不联网

第一次跑过之后，脚本会**自动把自己复制到 `~/.local/bin/dsh-menu`**（并确保 `~/.local/bin` 在 PATH 里），之后就不用再碰那条 curl 命令了：

```bash
dsh-menu        # 打开菜单
```

这份本地副本是完整脚本，断网也能用；要更新就进菜单选 `7`，从本仓库拉最新版覆盖自己（拉取后先 `bash -n` 校验，语法不过就不覆盖）。

为什么不直接做 alias：alias 指向的是一行 `curl + bash`，**每敲一次就联网一次**，网络差时菜单要等，离线完全不可用。落地成本地文件后就变成"一次下载、长期离线、主动更新"。

| 用法 | 命令 | 联网 | 版本 |
| --- | --- | --- | --- |
| 本地副本（推荐） | `dsh-menu` | 不联网，只有选 7 时联网 | 手动更新（菜单 7） |
| 在线执行 | `bash <(curl -fsSL …)` | 每次都要 | 永远最新 |

想名字更短，加个别名指向**本地文件**（注意指向本地，不是 curl）：

```bash
echo 'alias dshm="~/.local/bin/dsh-menu"' >> ~/.bashrc && source ~/.bashrc
```

---

## 关于 token：为什么浏览器不用带（重点）

这里有两种"token"，很容易搞混，先分开说。

### 一、访问 token（脚本帮你自动处理，你完全不用管）

dsh web 启动时会在日志里生成一个**一次性访问凭据**，形式是：

```
http://127.0.0.1:3081/?token=Xk3p9Qz...
```

dsh 的默认逻辑是：浏览器必须带上这个 `?token=` 才会被放行，之后靠返回的 cookie 保持会话。所以**直接用 dsh 官方启动方式**，每次重启 dsh、token 一变，你就得去日志里重新抄一遍链接，很烦。

网关 `dsh-gateway.mjs` 就是为了消掉这个麻烦：

1. 浏览器访问 `http://IP:3080/`（地址栏干净，没有 token）；
2. 网关从 `~/.dsh/web.log` 里读出**最新**的 token（正则抓最后一条 `?token=`）；
3. 网关**在服务器内部**带着这个 token 去请求 dsh 本体，拿到 `Set-Cookie`；
4. 网关把 cookie 转给浏览器，同时把页面内容转发回来。

对你来说的结果：**地址栏永远只有 IP 和端口，没有 token；dsh 重启后 token 变了也不用管，网关每次读的是最新值，你不会被踢出来。**

顺带三个注意点：

- `~/.dsh/web.log` 里**确实有 token**，这是正常的（网关就靠它）。日志不要随便发给别人。
- 页面出现 **503「未找到启动 token」**，说明 web.log 里还没有 token，也就是 dsh 本体没起来 → `journalctl -u dsh-web -n 30` 或 `tail -n 40 ~/.dsh/web.log` 看原因。
- 应急办法：从 `~/.dsh/web.log` 里复制那条带 `?token=` 的完整链接，在**本机**浏览器直接打开也能进（绕过网关）。

### 二、模型凭据（你自己填一次，脚本不碰）

第一次打开网页，界面会提示「**登录 DeepSeek 账号或添加 API Key**」。这是调用模型用的账号/密钥，和管理访问是两回事：

- 它**不由脚本生成**，也不存在 `install.conf` 里，网关完全不接触；
- 只需要你**在页面上手填一次**（设置 → 模型），之后保存在 dsh 自己的数据目录；
- 没有它，页面能进去，但对话跑不起来。

一句话区分：**访问 token = 进门的钥匙（脚本代管，免输）；模型凭据 = 打电话的账号（你自己填）。**

### 三、安全含义（必须知道）

网关自动兑换 token，等于把"认证"这件事托管掉了：**任何能访问 3080 端口的人，进页面就是已登录状态**。所以：

- 只在**可信内网**用，不要做端口映射 / 公网暴露；
- 云服务器上请配安全组，只放行你自己的 IP；
- 需要公网访问，就在前面套一层带认证的反代（Nginx Basic Auth、Cloudflare Access 之类）。

---

## 菜单长什么样

```
==========================================================
 DeepSeek Harness 管理菜单                        v1.1.0
----------------------------------------------------------
 用户：user    端口：3080（对外）/ 3081（内部）
 服务：dsh-web active | gateway active | 探活 HTTP 200
 访问：http://192.168.1.10:3080/
----------------------------------------------------------
  1) 安装 / 重装 dsh            （含 Node、dsh、网关、systemd、自检）
  2) 实时看 dsh 日志            tail -f ~/.dsh/web.log
  3) 实时看网关日志             journalctl -u dsh-gateway -f
  4) 健康检查 / 服务状态        systemctl status + HTTP 探活
  5) 重启服务                   dsh-web + dsh-gateway
  6) 升级 dsh 到最新版          npm i -g @deepseek-ai/dsh@latest
  7) 更新本脚本（从 GitHub）
  0) 退出
==========================================================
```

- 菜单头每次都显示实时状态和一键入口地址，不用记。
- 第 1 步重装会自动停旧服务、释放端口、保留原端口/地址默认值。
- 第 7 步从本仓库拉最新脚本，先做 `bash -n` 语法校验再落地，改坏了不会覆盖。
- 安装完成后写 `~/.dsh/install.conf`（端口 / 地址 / npm 源），菜单后续直接读它；老安装也能从 systemd 单元反推配置。
- 所有耗时等待（装 dsh、等 token、探活）都有**原地刷新的滚动进度**，显示已运行秒数，不会出现"屏幕不动了"的假死感。

## 安装做了什么

| 步骤 | 内容 |
| --- | --- |
| 1 | Node 24.22.3 → `~/.local/node`（已满足则跳过） |
| 2 | `npm i -g @deepseek-ai/dsh` → `~/.local`，只监听 `127.0.0.1:端口+1`（带滚动进度） |
| 3 | 写 `~/.local/bin/dsh-gateway.mjs`：对外端口代理 + 自动兑换 token |
| 4 | 两个 systemd 服务：`dsh-web`、`dsh-gateway`，enabled + `Restart=always` |
| 5 | 自检：等 token → 探 HTTP 200 → 打印访问地址（两段都有进度显示） |

若本机 `ufw` 处于开启状态，会自动放行对外端口。

---

## 维护：改脚本 → 推送 → 客户端更新

仓库 `WHVUc5kE/dsh-menu` 已建好，本地目录也配好了 `origin`。以后改完：

```bash
# 1. 改 dsh.sh，记得把 SCRIPT_VER 加一
# 2. 本地校验
bash -n dsh.sh
# 3. 提交推送
git add -A && git commit -m "feat: xxx" && git push
```

客户端更新：进菜单选 `7`（会用 `bash -n` 校验后覆盖本地副本，内容一致则提示"已是最新"）。

## 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| 第 5 步自检像"卡住" | 现在有滚动进度条和已运行秒数。进度条在走就是正常（等 token 最长 120 秒），超时后会自动报错退出，不会真的挂死 |
| 页面 503「未找到启动 token」 | dsh 本体没起来或还没写日志：`journalctl -u dsh-web -n 30`、`tail -n 40 ~/.dsh/web.log` |
| 页面能开但对话跑不起来 | 没填模型凭据。进页面「设置 → 模型」填 DeepSeek 账号或 API Key |
| `servfail` / 203/EXEC | systemd 找不到 node：脚本已写绝对路径，若手改过请改回绝对路径 |
| 端口已被占用 | 换端口重跑；`sudo ss -ltnp \| grep :3080` 看占用者 |
| IP 变了打不开 | 菜单 4 会提示；重装，或改 `~/.dsh/install.conf` + systemd 单元后 `daemon-reload` |
| 想换端口 | 进菜单选 1 重装，填新端口即可（会写回 install.conf） |

## License

MIT
