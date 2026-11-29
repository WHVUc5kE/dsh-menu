#!/usr/bin/env bash
# ===============================================================
#  dsh.sh —— DeepSeek Harness（Web 版，免 token）安装与运维菜单
# ---------------------------------------------------------------
#  用法：
#    dsh-menu               打开管理菜单（装好的本地副本，离线可用）
#    dsh-menu install       直接安装 / 重装
#    bash dsh.sh            直接运行当前文件（等价）
#
#  一键运行（首次会把自己装到 ~/.local/bin/dsh-menu，之后用离线副本）：
#    bash <(curl -fsSL https://raw.githubusercontent.com/WHVUc5kE/dsh-menu/main/dsh.sh)
#  直接安装不弹菜单：
#    bash <(curl -fsSL https://raw.githubusercontent.com/WHVUc5kE/dsh-menu/main/dsh.sh) install
#
#  脚本自己落到本地副本，是为了以后不再依赖网络：更新走菜单第 7 项。
# ===============================================================

SCRIPT_VER="1.2.0"

# --- 改成你自己的仓库（三处需一致：这里 + README 的一键命令） ----
GITHUB_USER="WHVUc5kE"
GITHUB_REPO="dsh-menu"
GITHUB_BRANCH="main"
RAW_URL="https://raw.githubusercontent.com/${GITHUB_USER}/${GITHUB_REPO}/${GITHUB_BRANCH}/dsh.sh"

# 说明：菜单模式不能用 set -e，否则任何一次 read 取消都会让脚本退出
set -uo pipefail

B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'
log()  { printf "\n${B}%s${N}\n" "$*"; }
ok()   { printf "  ${G}✓${N} %s\n" "$*"; }
warn() { printf "  ${Y}!${N} %s\n" "$*"; }
err()  { printf "  ${R}✗${N} %s\n" "$*"; }
die()  { printf "\n${R}[错误]${N} %s\n" "$*"; pause; exit 1; }
pause(){ printf "\n按回车返回菜单…"; read -r _ || true; }

# --- 不允许 root 直接跑（服务要以普通用户身份运行） --------------
if [ "$(id -u)" -eq 0 ]; then
  [ -n "${SUDO_USER:-}" ] || { echo "请用普通用户执行（脚本内部会自己调 sudo）"; exit 1; }
  case "$0" in
    /dev/fd/*|/proc/*/fd/*) echo "请从普通用户 shell 直接运行，不要加 sudo"; exit 1 ;;
  esac
  exec sudo -u "$SUDO_USER" -H bash "$0" "$@"
fi

RUN_USER=$(id -un)
HOME_DIR=$HOME
export PATH="$HOME_DIR/.local/node/bin:$HOME_DIR/.local/bin:$PATH"

# ================= 基础信息 =====================================
detect_ip() {
  local ip
  ip=$(ip route get 1.1.1.1 2>/dev/null | awk '/src/{print $7; exit}')
  [ -n "$ip" ] || ip=$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{split($2,a,"/");print a[1]; exit}')
  echo "${ip:-127.0.0.1}"
}

CONF="$HOME_DIR/.dsh/install.conf"

# dsh 官方默认端口，固定不变，只监听 127.0.0.1
DSH_PORT=3080

listening() { ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1$"; }

# 挑一个没被占用的入口端口（避开 3080 和 3081）
pick_free_port() {
  local p
  for p in 8080 8088 8888 9000 10080 18080 28080; do
    [ "$p" = "$DSH_PORT" ] && continue
    listening "$p" || { echo "$p"; return 0; }
  done
  echo 8080
}

PORT=""; HOSTADDR=""; NPM_REG=""
[ -f "$CONF" ] && . "$CONF" 2>/dev/null || true

# 老安装（没有 conf）时，从 systemd 单元反推配置
if [ -z "${PORT:-}" ] && [ -f /etc/systemd/system/dsh-gateway.service ]; then
  PORT=$(sed -n 's/^Environment=DSH_EXT_PORT=//p' /etc/systemd/system/dsh-gateway.service 2>/dev/null | head -1)
fi
if [ -z "${HOSTADDR:-}" ] && [ -f /etc/systemd/system/dsh-web.service ]; then
  HOSTADDR=$(sed -n 's#.*--public-url http[s]*://\([^:/]*\).*#\1#p' /etc/systemd/system/dsh-web.service 2>/dev/null | head -1)
fi
UP_PORT=$DSH_PORT
PORT=${PORT:-$(pick_free_port)}
HOSTADDR=${HOSTADDR:-$(detect_ip)}
NPM_REG=${NPM_REG:-https://registry.npmjs.org}

have_services() { [ -f /etc/systemd/system/dsh-web.service ] && [ -f /etc/systemd/system/dsh-gateway.service ]; }
have_dsh()      { [ -x "$HOME_DIR/.local/bin/dsh" ]; }

svc_state() { # $1=unit -> active/inactive/failed/未安装
  local s
  s=$(systemctl is-active "$1" 2>/dev/null)
  if have_services; then echo "${s:-unknown}"; else echo "未安装"; fi
}

http_code() {
  command -v curl >/dev/null 2>&1 || { echo "no-curl"; return; }
  curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${PORT}/" 2>/dev/null || echo "000"
}

sudo_ready() { sudo -n true 2>/dev/null && return 0; echo; sudo -v || die "无法获取 sudo 权限"; }

# ================= 进度动画（避免看起来"假死"）==================
frames() { local f=('|' '/' '-' '\'); printf "%s" "${f[$(( $1 % 4 ))]}"; }

probe_ok() { [ "$(http_code)" = "200" ]; }
tok_ok()   { grep -q 'token=' "$HOME_DIR/.dsh/web.log" 2>/dev/null; }

# wait_check 描述 最多秒 判断函数  —— 原地刷新的等待进度
wait_check() {
  local msg=$1 max=$2 check=$3 t=0
  while [ "$t" -lt "$max" ]; do
    if "$check" >/dev/null 2>&1; then
      printf "\r\033[K  ${G}✓${N} %s（用时 %ds）\n" "$msg" "$t"
      return 0
    fi
    printf "\r\033[K  %s %s  %d/%ds" "$(frames $((t / 2)))" "$msg" "$t" "$max"
    sleep 2; t=$((t + 2))
  done
  printf "\r\033[K"
  return 1
}

# run_spin 描述 命令...  —— 后台执行，前台滚动显示已耗时
run_spin() {
  local msg=$1; shift
  local logf; logf=$(mktemp)
  "$@" >"$logf" 2>&1 &
  local pid=$! t=0 rc=0
  while kill -0 "$pid" 2>/dev/null; do
    printf "\r\033[K  %s %s  已运行 %ds" "$(frames $((t / 2)))" "$msg" "$t"
    sleep 2; t=$((t + 2))
  done
  wait "$pid"; rc=$?
  printf "\r\033[K"
  if [ "$rc" -ne 0 ]; then
    err "$msg 失败（退出码 $rc），最近输出："
    tail -n 20 "$logf" | sed 's/^/    /'
    rm -f "$logf"; return "$rc"
  fi
  ok "$msg 完成（${t}s）"
  rm -f "$logf"
}

# 把自己装成 ~/.local/bin/dsh-menu，之后离线可用
# 返回 0=新装/更新了  1=已是最新  2=失败
ensure_local_copy() {
  local target="$HOME_DIR/.local/bin/dsh-menu" self="$0" tmp=""
  [ -f "$target" ] && [ "$self" = "$target" ] && return 1
  mkdir -p "$HOME_DIR/.local/bin" || return 2
  tmp=$(mktemp) || return 2
  if [ -f "$self" ] && [ -r "$self" ]; then
    cp "$self" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 2; }
  else
    # 通过 <(curl ...) 或管道运行：重新下载一份权威内容
    curl -fsSL -m 60 "$RAW_URL" -o "$tmp" 2>/dev/null || { rm -f "$tmp"; return 2; }
  fi
  bash -n "$tmp" 2>/dev/null || { rm -f "$tmp"; return 2; }
  if [ -f "$target" ] && cmp -s "$tmp" "$target"; then rm -f "$tmp"; return 1; fi
  mv "$tmp" "$target" && chmod 755 "$target" || { rm -f "$tmp"; return 2; }
  grep -q '\.local/bin' "$HOME_DIR/.bashrc" 2>/dev/null || \
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME_DIR/.bashrc"
  return 0
}

# ================= 菜单头 =======================================
header() {
  local web gw code line
  web=$(svc_state dsh-web); gw=$(svc_state dsh-gateway); code=$(http_code)
  printf "\n${B}==========================================================${N}\n"
  printf "${B} DeepSeek Harness 管理菜单${N}                        v%s\n" "$SCRIPT_VER"
  printf -- "----------------------------------------------------------\n"
  printf " 用户：%s    入口端口：%s    dsh 本体：127.0.0.1:%s\n" "$RUN_USER" "$PORT" "$DSH_PORT"
  if have_services; then
    printf " 服务：dsh-web %s | gateway %s | 探活 %s\n" "$(color_state "$web")" "$(color_state "$gw")" "$(color_code "$code")"
    printf " 访问：${B}http://%s:%s/${N}\n" "$HOSTADDR" "$PORT"
  else
    printf " 状态：${Y}尚未安装${N}（选 1 开始安装）\n"
  fi
  printf -- "----------------------------------------------------------\n"
  printf "  1) 安装 / 重装 dsh（含 Node、dsh、网关、systemd、自检）\n"
  printf "  2) 实时查看 dsh 日志\n"
  printf "  3) 实时查看网关日志\n"
  printf "  4) 健康检查 / 服务状态\n"
  printf "  5) 重启服务\n"
  printf "  6) 升级 dsh 到最新版\n"
  printf "  7) 更新本脚本（从 GitHub）\n"
  printf "  0) 退出\n"
  printf "${B}==========================================================${N}\n"
}

color_state() {
  case "$1" in
    active)   printf "${G}%s${N}" "$1" ;;
    failed)   printf "${R}%s${N}" "$1" ;;
    inactive) printf "${Y}%s${N}" "$1" ;;
    *)        printf "%s" "$1" ;;
  esac
}
color_code() {
  [ "$1" = "200" ] && printf "${G}HTTP %s${N}" "$1" || printf "${Y}HTTP %s${N}" "$1"
}

# ================= 2/3 日志 =====================================
tail_web() {
  command -v systemctl >/dev/null 2>&1 || die "本机没有 systemd，无法使用菜单运维功能"
  have_services || die "还没有安装 dsh，请先选 1"
  mkdir -p "$HOME_DIR/.dsh"; touch "$HOME_DIR/.dsh/web.log"
  log "实时日志：~/.dsh/web.log（Ctrl-C 退出）"
  tail -n 40 -f "$HOME_DIR/.dsh/web.log" || true
}

tail_gateway() {
  have_services || die "还没有安装 dsh，请先选 1"
  log "实时日志：journalctl -u dsh-gateway（Ctrl-C 退出）"
  sudo journalctl -u dsh-gateway -n 40 -f || true
}

# ================= 4 健康检查 ====================================
do_status() {
  have_services || die "还没有安装 dsh，请先选 1"
  log "服务状态"
  sudo systemctl status dsh-web dsh-gateway --no-pager 2>&1 | head -40

  log "端口监听"
  ss -ltn 2>/dev/null | awk '{print $4}' | grep -E "[:.](${PORT}|${UP_PORT})$" || warn "没看到 $PORT/$UP_PORT 监听"

  log "HTTP 探活"
  local code; code=$(http_code)
  case "$code" in
    200) ok "本机 http://127.0.0.1:$PORT/ → 200（免 token 正常）" ;;
    no-curl) warn "没有 curl，跳过探活" ;;
    *)   err "本机探活返回 HTTP $code —— 查看：~/.dsh/web.log 与 journalctl -u dsh-gateway -n 50" ;;
  esac

  log "访问地址"
  echo "  http://$HOSTADDR:$PORT/"
  [ "$HOSTADDR" != "$(detect_ip)" ] && warn "配置里的地址与当前网卡 IP（$(detect_ip)）不一致，IP 变了请选 1 重装或改 $CONF"
}

# ================= 5 重启 ========================================
do_restart() {
  have_services || die "还没有安装 dsh，请先选 1"
  sudo_ready
  log "重启服务"
  sudo systemctl restart dsh-web.service || die "dsh-web 重启失败"
  sleep 1
  sudo systemctl restart dsh-gateway.service || die "gateway 重启失败"
  ok "已重启"

  if wait_check "等待服务就绪" 60 probe_ok; then
    ok "自检通过：http://$HOSTADDR:$PORT/"
  else
    err "自检失败（HTTP $(http_code)）"
    sudo journalctl -u dsh-web -n 20 --no-pager 2>/dev/null || true
  fi
}

# ================= 6 升级 dsh ====================================
do_upgrade() {
  have_dsh || die "还没有安装 dsh，请先选 1"
  local npm="$HOME_DIR/.local/node/bin/npm"
  [ -x "$npm" ] || die "找不到 $npm"
  log "查询最新版本（源：$NPM_REG）"
  local newv
  newv=$("$npm" view "@deepseek-ai/dsh" version --registry="$NPM_REG" 2>/dev/null | tail -1)
  [ -n "$newv" ] || die "读不到版本号，检查网络或换 npm 源"
  local curv; curv=$("$HOME_DIR/.local/bin/dsh" --version 2>/dev/null | tr -d '[:space:]' || true)
  echo "  当前：${curv:-未知}    最新：$newv"
  if [ "${curv#v}" = "$newv" ]; then ok "已是最新，无需升级"; return; fi
  printf "  继续升级？(y/N): "; local a=""; read -r a || true
  [ "${a,,}" = "y" ] || { echo "  已取消"; return; }

  log "安装 @deepseek-ai/dsh@$newv"
  "$npm" i -g "@deepseek-ai/dsh@$newv" --registry="$NPM_REG" --no-audit --no-fund || die "npm 安装失败"
  ok "已装到 $("$HOME_DIR/.local/bin/dsh" --version 2>/dev/null)"
  have_services && do_restart || warn "服务未安装，跳过重启"
}

# ================= 7 更新脚本 ====================================
do_self_update() {
  log "从 GitHub 获取最新脚本"
  echo "  来源：$RAW_URL"
  if [ "$GITHUB_USER" = "USER" ]; then
    warn "脚本里的 GITHUB_USER 还是占位符 USER，先改成你自己的用户名再更新"
    return
  fi
  local tmp; tmp=$(mktemp)
  if ! curl -fsSL --retry 2 -m 60 "$RAW_URL" -o "$tmp"; then
    rm -f "$tmp"; die "下载失败（网络、分支名或仓库地址不对）"
  fi
  if ! bash -n "$tmp"; then
    rm -f "$tmp"; die "下载的脚本语法检查不通过，仓库内容可能有问题"
  fi
  local newv; newv=$(sed -n 's/^SCRIPT_VER="\(.*\)"/\1/p' "$tmp" | head -1)
  echo "  当前版本：$SCRIPT_VER    远端版本：${newv:-未知}"
  if [ -f "$0" ] && cmp -s "$tmp" "$0"; then
    rm -f "$tmp"; ok "已是最新版本"; return
  fi

  local target
  if [ -f "$0" ] && [ -w "$0" ]; then
    target=$0
  else
    mkdir -p "$HOME_DIR/.local/bin"
    target="$HOME_DIR/.local/bin/dsh-menu"
  fi
  cp "$tmp" "$target" && chmod +x "$target" || { rm -f "$tmp"; die "写入 $target 失败"; }
  rm -f "$tmp"
  ok "已更新到：$target"
  if [ "$target" != "$0" ]; then
    warn "当前是临时方式运行的，新版已落到 ~/.local/bin/dsh-menu，之后直接执行 dsh-menu"
  else
    echo "  重新运行本脚本即可生效"
  fi
}

# ================= 1 安装 ========================================
do_install() {
  if [ "$(id -u)" -eq 0 ]; then die "不要用 root 跑安装"; fi
  command -v sudo >/dev/null 2>&1 || die "需要 sudo"
  command -v curl >/dev/null 2>&1 || die "需要 curl（apt install curl）"
  command -v tar  >/dev/null 2>&1 || die "需要 tar"
  command -v systemctl >/dev/null 2>&1 || die "本机没有 systemd（Debian/Ubuntu 需 systemd 版本）"

  if have_services; then
    warn "检测到已安装的 dsh 服务，继续将执行重装（配置会保留为默认值）"
  fi

  local DEF_IP; DEF_IP=$(detect_ip)
  echo
  echo "  说明：dsh 本体固定使用官方默认端口 $DSH_PORT，只监听 127.0.0.1；"
  echo "        下面填的是你自己打开网页用的「入口端口」，由网关对外提供。"
  local sug; sug=$PORT
  [ "$sug" = "$DSH_PORT" ] && sug=$(pick_free_port)
  listening "$sug" && sug=$(pick_free_port)
  printf " 入口端口 [%s]: " "$sug"; local p=""; read -r p || true; PORT=${p:-$sug}
  printf " 访问地址（本机 IP 或域名） [%s]: " "$HOSTADDR"; local h=""; read -r h || true; HOSTADDR=${h:-$HOSTADDR}
  echo
  echo " npm 源："
  echo "   1) 官方 registry.npmjs.org"
  echo "   2) 国内镜像 registry.npmmirror.com（国内网络建议选这个）"
  printf " 选择 [%s]: " "$([ "$NPM_REG" = "https://registry.npmmirror.com" ] && echo 2 || echo 1)"
  local rc=""; read -r rc || true
  case "${rc:-1}" in 2) NPM_REG="https://registry.npmmirror.com" ;; *) NPM_REG="https://registry.npmjs.org" ;; esac

  [[ "$PORT" =~ ^[0-9]+$ ]] || die "端口不合法：$PORT"
  PORT=$((10#$PORT))
  { [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ]; } || die "端口超出范围（1-65535）"
  [ "$PORT" = "$DSH_PORT" ] && die "入口端口不能是 $DSH_PORT（那是 dsh 本体自用），换一个"
  [ -n "$HOSTADDR" ] || die "访问地址不能为空"

  echo
  echo "即将执行："
  echo "  Node        ~/.local/node（24.x，已满足要求则跳过）"
  echo "  dsh         全局装到 ~/.local，监听 127.0.0.1:$DSH_PORT（官方默认端口，不改）"
  echo "  网关        0.0.0.0:$PORT → 127.0.0.1:$DSH_PORT（自动登录，免 token）"
  echo "  访问地址    http://$HOSTADDR:$PORT/"
  echo "  npm 源      $NPM_REG"
  echo "  预计耗时    5~15 分钟（取决于网络）"
  echo
  printf "确认开始？(y/N): "; local a=""; read -r a || true
  [ "${a,,}" = "y" ] || { echo "已取消。"; return; }

  # 重装前先停旧服务，释放端口
  if have_services; then
    sudo_ready
    sudo systemctl stop dsh-web.service dsh-gateway.service 2>/dev/null || true
    sleep 1
  fi

  if listening "$PORT"; then
    die "入口端口 $PORT 已被占用（查看：sudo ss -ltnp | grep :$PORT），换个端口重跑"
  fi
  if listening "$DSH_PORT"; then
    printf "  dsh 本体要用的 $DSH_PORT 被其他程序占着，占用者：\n"
    ss -ltnp 2>/dev/null | grep -E "[:.]$DSH_PORT " | sed 's/^/    /' || true
    die "请先停掉占用 $DSH_PORT 的程序（dsh 官方默认端口不能改）"
  fi

  # --- 1. Node ---------------------------------------------------
  log "[1/5] 检查 Node"
  local NEED=24.9.0
  ver_ok() { "$1" -e 'const v=process.versions.node.split(".").map(Number);process.exit((v[0]>24||(v[0]===24&&(v[1]>=9)))?0:1)' 2>/dev/null; }
  local NODE_BIN="" c
  for c in "$HOME_DIR/.local/node/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$c" ] && [ -x "$c" ] && ver_ok "$c" && { NODE_BIN="$c"; break; }
  done
  if [ -n "$NODE_BIN" ]; then
    ok "已有 Node $("$NODE_BIN" -v)（$NODE_BIN），跳过安装"
  else
    local ARCH
    case "$(uname -m)" in
      x86_64|amd64) ARCH=x64 ;;
      aarch64|arm64) ARCH=arm64 ;;
      *) die "不支持的架构：$(uname -m)" ;;
    esac
    local NODE_VER=${NODE_VER:-24.22.3}
    log "  下载 Node v$NODE_VER ($ARCH)"
    mkdir -p "$HOME_DIR/.local/src"; cd "$HOME_DIR/.local/src" || die "无法进入 ~/.local/src"
    curl -fL --retry 3 -o node.tar.xz \
      "https://npmmirror.com/mirrors/node/v$NODE_VER/node-v$NODE_VER-linux-$ARCH.tar.xz" \
      || curl -fL --retry 3 -o node.tar.xz \
      "https://nodejs.org/dist/v$NODE_VER/node-v$NODE_VER-linux-$ARCH.tar.xz" \
      || die "Node 下载失败"
    rm -rf "$HOME_DIR/.local/node"; mkdir -p "$HOME_DIR/.local/node"
    tar -xJf node.tar.xz -C "$HOME_DIR/.local/node" --strip-components=1 || die "Node 解压失败"
    NODE_BIN="$HOME_DIR/.local/node/bin/node"
    ver_ok "$NODE_BIN" || die "Node 安装后校验失败"
    ok "Node $("$NODE_BIN" -v) 就绪"
  fi
  grep -q '\.local/node/bin' "$HOME_DIR/.bashrc" 2>/dev/null || \
    echo 'export PATH="$HOME/.local/node/bin:$HOME/.local/bin:$PATH"' >> "$HOME_DIR/.bashrc"
  export PATH="$HOME_DIR/.local/node/bin:$HOME_DIR/.local/bin:$PATH"

  # --- 2. dsh ----------------------------------------------------
  log "[2/5] 安装 @deepseek-ai/dsh（这一步最慢，可观察 ~/.npm/_logs）"
  "$HOME_DIR/.local/node/bin/npm" config set prefix "$HOME_DIR/.local" --location=user >/dev/null
  local DSH_VER
  DSH_VER=$("$HOME_DIR/.local/node/bin/npm" view "@deepseek-ai/dsh" version --registry="$NPM_REG" 2>/dev/null | tail -1)
  [[ "$DSH_VER" =~ ^[0-9]+\.[0-9]+\.[0-9] ]] || die "无法读取 dsh 版本（检查网络或换一个 npm 源）"
  echo "  目标版本：$DSH_VER"
  run_spin "安装 @deepseek-ai/dsh@$DSH_VER（最慢的一步）" \
    "$HOME_DIR/.local/node/bin/npm" i -g "@deepseek-ai/dsh@$DSH_VER" \
    --registry="$NPM_REG" --no-audit --no-fund || die "dsh 安装失败"
  [ -x "$HOME_DIR/.local/bin/dsh" ] || die "dsh 安装后未找到可执行文件"
  local V; V=$("$HOME_DIR/.local/bin/dsh" --version 2>/dev/null || true)
  [ -n "$V" ] || die "dsh --version 无输出（通常是 Node 版本过低）"
  ok "dsh $V 就绪"

  # --- 3. 网关 ---------------------------------------------------
  log "[3/5] 写网关脚本"
  mkdir -p "$HOME_DIR/.dsh" "$HOME_DIR/.local/bin"
  cat > "$HOME_DIR/.local/bin/dsh-gateway.mjs" <<'GATEWAY'
import http from 'node:http'
import net from 'node:net'
import fs from 'node:fs'

const LOG = process.env.HOME + '/.dsh/web.log'
const UP_PORT = Number(process.env.DSH_UP_PORT)
const EXT_PORT = Number(process.env.DSH_EXT_PORT)
const UP = { host: '127.0.0.1', port: UP_PORT }

const token = () => {
  try {
    const all = [...fs.readFileSync(LOG, 'utf8').matchAll(/\?token=([A-Za-z0-9_-]+)/g)]
    return all.length ? all[all.length - 1][1] : null
  } catch { return null }
}
const down = (res, why) => {
  res.writeHead(503, { 'content-type': 'text/html; charset=utf-8' })
  res.end(`<meta charset="utf-8"><h2>DeepSeek Harness 未运行</h2><p>${why || ''}</p>
<p>请在服务器执行：<code>sudo systemctl restart dsh-web</code></p>`)
}

function proxy(req, res) {
  const up = http.request({ ...UP, method: req.method, path: req.url, headers: req.headers }, (r) => {
    res.writeHead(r.statusCode || 502, r.headers)
    r.pipe(res)
  })
  up.on('error', () => down(res, '上游连接失败'))
  req.pipe(up)
}

function login(req, res, T) {
  const go = http.request({ ...UP, method: 'GET', path: '/?token=' + encodeURIComponent(T), headers: req.headers }, (r1) => {
    const sc = r1.headers['set-cookie']
    r1.resume()
    if (r1.statusCode >= 300 && r1.statusCode < 400 && sc) {
      const cookie = sc.map((s) => s.split(';')[0]).join('; ')
      const r2 = http.request({ ...UP, method: 'GET', path: '/', headers: { ...req.headers, cookie } }, (rf) => {
        res.writeHead(rf.statusCode || 200, { ...rf.headers, 'set-cookie': sc })
        rf.pipe(res)
      })
      r2.on('error', () => down(res, '页面获取失败'))
      r2.end()
    } else {
      res.writeHead(r1.statusCode || 200, r1.headers)
      r1.pipe(res)
    }
  })
  go.on('error', () => down(res, '上游连接失败'))
  go.end()
}

const server = http.createServer((req, res) => {
  const u = (req.url || '/').split('?')[0]
  if (u === '/' || u === '/index.html') {
    const T = token()
    if (!T) return down(res, '未找到启动 token')
    return login(req, res, T)
  }
  proxy(req, res)
})

server.on('upgrade', (req, socket, head) => {
  const up = net.connect(UP.port, UP.host, () => {
    const lines = [`${req.method} ${req.url} HTTP/1.1`]
    for (const [k, v] of Object.entries(req.headers)) {
      if (v === undefined) continue
      for (const one of Array.isArray(v) ? v : [v]) lines.push(`${k}: ${one}`)
    }
    up.write(lines.join('\r\n') + '\r\n\r\n')
    if (head && head.length) up.write(head)
    up.pipe(socket)
    socket.pipe(up)
  })
  up.on('error', () => socket.destroy())
  socket.on('error', () => up.destroy())
})

server.listen(EXT_PORT, '0.0.0.0', () =>
  console.log(`gateway listening on 0.0.0.0:${EXT_PORT} -> 127.0.0.1:${UP_PORT}`))
GATEWAY
  [ -s "$HOME_DIR/.local/bin/dsh-gateway.mjs" ] || die "网关脚本写入失败"
  ok "网关脚本已写入 ~/.local/bin/dsh-gateway.mjs"

  # --- 4. systemd ------------------------------------------------
  log "[4/5] 安装 systemd 服务（会提示 sudo 密码）"
  cat > /tmp/dsh-web.service <<EOF
[Unit]
Description=DeepSeek Harness Web (loopback upstream)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$RUN_USER
Environment=HOME=$HOME_DIR
Environment=DSH_UP_PORT=$UP_PORT
Environment=DSH_EXT_PORT=$PORT
Environment=PATH=$HOME_DIR/.local/node/bin:$HOME_DIR/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
WorkingDirectory=$HOME_DIR
ExecStart=$HOME_DIR/.local/bin/dsh web --host 127.0.0.1 --port $UP_PORT --no-open --public-url http://$HOSTADDR:$PORT/ --trusted-host $HOSTADDR
StandardOutput=truncate:$HOME_DIR/.dsh/web.log
StandardError=truncate:$HOME_DIR/.dsh/web.log
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  cat > /tmp/dsh-gateway.service <<EOF
[Unit]
Description=DeepSeek Harness gateway (auto login, port $PORT)
After=dsh-web.service network-online.target
Wants=dsh-web.service

[Service]
Type=simple
User=$RUN_USER
Environment=HOME=$HOME_DIR
Environment=DSH_UP_PORT=$UP_PORT
Environment=DSH_EXT_PORT=$PORT
Environment=PATH=$HOME_DIR/.local/node/bin:$HOME_DIR/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
WorkingDirectory=$HOME_DIR
ExecStart=$HOME_DIR/.local/node/bin/node $HOME_DIR/.local/bin/dsh-gateway.mjs
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  sudo install -m 644 /tmp/dsh-web.service /etc/systemd/system/dsh-web.service || die "安装 dsh-web.service 失败"
  sudo install -m 644 /tmp/dsh-gateway.service /etc/systemd/system/dsh-gateway.service || die "安装 dsh-gateway.service 失败"
  sudo systemctl daemon-reload || die "daemon-reload 失败"
  sudo systemctl enable dsh-web.service dsh-gateway.service >/dev/null 2>&1 || true
  sudo systemctl restart dsh-web.service || die "dsh-web 启动失败"
  sleep 1
  sudo systemctl restart dsh-gateway.service || die "gateway 启动失败"
  ok "服务已安装并启动（enabled = 开机自启）"

  if command -v ufw >/dev/null 2>&1 && sudo ufw status 2>/dev/null | grep -q "Status: active"; then
    sudo ufw allow "$PORT"/tcp >/dev/null 2>&1 || true
    ok "ufw 已放行 $PORT/tcp"
  fi

  # --- 5. 自检 ---------------------------------------------------
  log "[5/5] 自检（下面两段都有进度显示，最多约 2.5 分钟）"
  if ! wait_check "等待 dsh 生成启动 token" 120 tok_ok; then
    sudo systemctl status dsh-web --no-pager 2>/dev/null | tail -15 || true
    die "dsh 未在 120 秒内就绪，日志：~/.dsh/web.log"
  fi
  if ! wait_check "等待网关返回 HTTP 200" 30 probe_ok; then
    die "网关自检失败（HTTP $(http_code)），查看 ~/.dsh/web.log 与 journalctl -u dsh-gateway -n 50"
  fi
  ok "本机自检通过（HTTP 200，免 token）"

  # --- 记录配置，菜单后续复用 --------------------------------------
  cat > "$CONF" <<EOF
PORT=$PORT
HOSTADDR=$HOSTADDR
NPM_REG=$NPM_REG
EOF

  echo
  echo "=========================================================="
  echo " 安装完成"
  echo " 访问地址：http://$HOSTADDR:$PORT/"
  echo "=========================================================="
  echo " 首次打开会提示\"登录 DeepSeek 账号或添加 API Key\"，"
  echo " 那是模型凭据，需要你自己填一次（设置 → 模型）。"
  echo " 注意：对外端口无认证（网关自动登录），只建议在可信内网使用。"
  echo "=========================================================="
}

# ================= 入口 =========================================
run_action() {
  case "$1" in
    1) do_install ;;
    2) tail_web ;;
    3) tail_gateway ;;
    4) do_status ;;
    5) do_restart ;;
    6) do_upgrade ;;
    7) do_self_update ;;
    *) return 1 ;;
  esac
}

# --- 首次运行自动落地本地副本（之后离线可用） -------------------
ensure_local_copy; BOOT_RC=$?
if [ "$BOOT_RC" = "0" ]; then
  printf "  ${G}✓${N} 已装好离线副本：~/.local/bin/dsh-menu（以后直接运行 dsh-menu，更新走菜单 7）\n"
elif [ "$BOOT_RC" = "2" ]; then
  warn "本地副本没装上（网络或写入权限问题），本次照常可用"
fi

# PATH 里没有 ~/.local/bin 时，提前说明怎么让命令生效
case ":$PATH:" in
  *":$HOME_DIR/.local/bin:"*) ;;
  *) printf "  ${Y}!${N} 当前 shell 的 PATH 还没有 ~/.local/bin，请执行：source ~/.bashrc（或重开终端）\n" ;;
esac

# 支持非交互调用：bash dsh.sh install
if [ "${1:-}" = "install" ]; then do_install; exit 0; fi

while true; do
  header
  printf "请选择 [0-7]: "
  choice=""; read -r choice || exit 0
  case "$choice" in
    0|q|Q|exit) echo "已退出。"; exit 0 ;;
    1|2|3|4|5|6|7)
      run_action "$choice"; rc=$?
      [ "${rc:-0}" -ne 0 ] && warn "该操作未正常完成（退出码 $rc）"
      pause
      ;;
    "") ;;
    *) echo "  无效选择：$choice" ;;
  esac
done
