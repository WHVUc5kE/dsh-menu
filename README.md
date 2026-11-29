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

## 菜单长什么样

```
==========================================================
 DeepSeek Harness 管理菜单                        v1.0.0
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

## 安装做了什么

| 步骤 | 内容 |
| --- | --- |
| 1 | Node 24.22.3 → `~/.local/node`（已满足则跳过） |
| 2 | `npm i -g @deepseek-ai/dsh` → `~/.local`，只监听 `127.0.0.1:端口+1` |
| 3 | 写 `~/.local/bin/dsh-gateway.mjs`：对外端口代理 + 自动兑换 token |
| 4 | 两个 systemd 服务：`dsh-web`、`dsh-gateway`，enabled + `Restart=always` |
| 5 | 自检：等 token → 探 HTTP 200 → 打印访问地址 |

## 使用前提与安全说明

- Linux + systemd（Ubuntu / Debian 等），普通用户执行，脚本内部自己调 sudo。
- 需要联网：`curl`、`tar`；国内网络建议在第 1 步选 npmmirror 源。
- **对外端口是无认证的**（网关自动登录绕过 token），只在可信内网使用，不要暴露到公网。
- 首次打开网页会要求填 DeepSeek 账号或 API Key，那是模型凭据，只填一次。

## 维护：改脚本 → 推送 → 客户端更新

```bash
# 首次：在 GitHub 建一个空仓库 dsh-menu，然后
cd dsh-menu
git init -b main
git add dsh.sh README.md .gitignore
git commit -m "dsh.sh v1.0.0: 安装 + 运维菜单"
git remote add origin git@github.com:WHVUc5kE/dsh-menu.git
git push -u origin main
```

以后改完脚本：

```bash
# 1. 先把 GITHUB_USER 改成你的用户名，并把 SCRIPT_VER 加一
# 2. 本地校验
bash -n dsh.sh
# 3. 提交推送
git add dsh.sh && git commit -m "feat: xxx" && git push
```

客户端更新：进菜单选 `7`，或
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/WHVUc5kE/dsh-menu/main/dsh.sh) 
```
再选 7。脚本会比较版本与内容，一致就提示"已是最新"。

## 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| 第 5 步自检"不动了" | 正常。等 token 最多 120 秒且无输出，约 2.5 分钟内必出结果 |
| `servfail` / 203/EXEC | systemd 找不到 node：脚本已写绝对路径，若手改过请改回绝对路径 |
| 端口已被占用 | 换端口重跑；`sudo ss -ltnp \| grep :3080` 看占用者 |
| 页面 503“未运行” | `journalctl -u dsh-web -n 30` 看 dsh 本体；`~/.dsh/web.log` 看启动 token |
| IP 变了打不开 | 菜单 4 会提示；重装或直接改 `~/.dsh/install.conf` + systemd 单元后 `daemon-reload` |

## License

MIT
