# dsh-menu

DeepSeek Harness（Web 版，免 token 访问）的**一键安装 + 运维菜单**脚本。

一个文件搞定：装 Node、全局装 `@deepseek-ai/dsh`、写免 token 网关、装 systemd 服务（开机自启 / 崩溃自动重启）、自检出访问地址；装完后同一个脚本变成管理菜单，查日志、看状态、重启、升级都在里面。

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

第一次用上面的一键命令跑过之后，脚本会**自动把自己复制到 `~/.local/bin/dsh-menu`**（并确保 `~/.local/bin` 在 PATH 里），之后就不用再碰那条 curl 命令了：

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

## 使用前提与安全说明

- Linux + systemd（Ubuntu / Debian 等），普通用户执行，脚本内部自己调 sudo。
- 需要联网：`curl`、`tar`；国内网络建议在第 1 步选 npmmirror 源。
- **对外端口是无认证的**（网关自动登录绕过 token），只在可信内网使用，不要暴露到公网。
- 首次打开网页会要求填 DeepSeek 账号或 API Key，那是模型凭据，只填一次。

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
| 第 5 步自检像"卡住" | 现在有滚动进度条和已运行秒数。进度条在走就是正常（等 token 最长 120 秒），超过后会自动报错退出，不会真的挂死 |
| `servfail` / 203/EXEC | systemd 找不到 node：脚本已写绝对路径，若手改过请改回绝对路径 |
| 端口已被占用 | 换端口重跑；`sudo ss -ltnp \| grep :3080` 看占用者 |
| 页面 503“未运行” | `journalctl -u dsh-web -n 30` 看 dsh 本体；`~/.dsh/web.log` 看启动 token |
| IP 变了打不开 | 菜单 4 会提示；重装或直接改 `~/.dsh/install.conf` + systemd 单元后 `daemon-reload` |

## License

MIT
