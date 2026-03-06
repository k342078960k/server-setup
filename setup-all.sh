#!/bin/bash
# ============================================================
# 一键初始化服务器（在 Mac 或服务器上执行）
#
# 从 server.conf 读取配置，自动完成：
#   Phase 0: 尝试密码 SSH → 远程执行 bootstrap（免 VNC）
#   Phase 1: 复制 SSH 公钥（ssh-copy-id）
#   Phase 2: 上传并执行 init-server.sh（安全加固）
#   Phase 3: 部署 Docker Compose + Nginx
#   Phase 4: 写入 ~/.ssh/config 快捷方式
#
# 用法:
#   bash setup-all.sh                                    # 交互模式，读 server.conf
#   bash setup-all.sh --ip 1.2.3.4 --password xxx       # 命令行模式（AI agent 用）
#   bash setup-all.sh --ip 1.2.3.4 --password xxx --yes # 全自动（跳过确认）
# ============================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
AUTO_YES=false

# ==================== 解析命令行参数 ====================

while [[ $# -gt 0 ]]; do
    case $1 in
        --ip)           SERVER_IP="$2";         shift 2 ;;
        --password)     ROOT_PASSWORD="$2";     shift 2 ;;
        --init-port)    INIT_PORT="$2";         shift 2 ;;
        --ssh-port)     SSH_PORT="$2";          shift 2 ;;
        --user)         DEPLOY_USER="$2";       shift 2 ;;
        --alias)        SSH_ALIAS="$2";         shift 2 ;;
        --yes|-y)       AUTO_YES=true;          shift ;;
        --help|-h)
            echo "用法: bash setup-all.sh [选项]"
            echo ""
            echo "选项:"
            echo "  --ip IP            服务器公网 IP（必填）"
            echo "  --password PWD     root 密码（必填）"
            echo "  --init-port PORT   SSH 初始端口（默认 22）"
            echo "  --ssh-port PORT    目标 SSH 端口（默认 58222）"
            echo "  --user NAME        运维用户名（默认 deploy）"
            echo "  --alias NAME       SSH 快捷名称（默认 myserver）"
            echo "  --yes, -y          跳过确认，全自动执行"
            echo ""
            echo "示例:"
            echo "  bash setup-all.sh --ip 1.2.3.4 --password 'mypass' --yes"
            echo ""
            echo "也可以不传参数，脚本会从 server.conf 读取配置。"
            exit 0
            ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done

# ==================== 加载配置（命令行参数优先） ====================

CONF_FILE="${SCRIPT_DIR}/server.conf"
if [ -f "$CONF_FILE" ]; then
    # 只加载未被命令行覆盖的值
    _SERVER_IP="$SERVER_IP"
    _ROOT_PASSWORD="$ROOT_PASSWORD"
    _INIT_PORT="$INIT_PORT"
    _SSH_PORT="$SSH_PORT"
    _DEPLOY_USER="$DEPLOY_USER"
    _SSH_ALIAS="$SSH_ALIAS"

    source "$CONF_FILE"

    [ -n "$_SERVER_IP" ]     && SERVER_IP="$_SERVER_IP"
    [ -n "$_ROOT_PASSWORD" ] && ROOT_PASSWORD="$_ROOT_PASSWORD"
    [ -n "$_INIT_PORT" ]     && INIT_PORT="$_INIT_PORT"
    [ -n "$_SSH_PORT" ]      && SSH_PORT="$_SSH_PORT"
    [ -n "$_DEPLOY_USER" ]   && DEPLOY_USER="$_DEPLOY_USER"
    [ -n "$_SSH_ALIAS" ]     && SSH_ALIAS="$_SSH_ALIAS"
fi

# 默认值
INIT_PORT="${INIT_PORT:-22}"
SSH_PORT="${SSH_PORT:-58222}"
DEPLOY_USER="${DEPLOY_USER:-deploy}"
DEPLOY_PASSWORD="${DEPLOY_PASSWORD:-TempPass123!}"
SSH_ALIAS="${SSH_ALIAS:-myserver}"

# 校验必填项
if [ -z "$SERVER_IP" ]; then
    echo "错误: SERVER_IP 未填写"
    echo "请编辑 server.conf 或使用 --ip 参数"
    exit 1
fi
if [ -z "$ROOT_PASSWORD" ]; then
    echo "错误: ROOT_PASSWORD 未填写"
    echo "请编辑 server.conf 或使用 --password 参数"
    exit 1
fi

# ==================== 颜色 ====================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1"; }
phase() { echo -e "\n${CYAN}====== $1 ======${NC}\n"; }

# ==================== 检查本地环境 ====================

check_local() {
    phase "检查本地环境"

    # 检查 SSH 密钥
    if [ ! -f ~/.ssh/id_ed25519.pub ] && [ ! -f ~/.ssh/id_rsa.pub ]; then
        error "未找到 SSH 密钥！请先运行:"
        echo ""
        echo "  bash ${SCRIPT_DIR}/setup-local.sh"
        echo ""
        exit 1
    fi
    info "SSH 密钥: $(ls ~/.ssh/id_ed25519.pub 2>/dev/null || ls ~/.ssh/id_rsa.pub)"

    # 检查 sshpass
    if command -v sshpass &>/dev/null; then
        info "sshpass 可用（自动输入密码）"
        HAS_SSHPASS=true
    else
        warn "sshpass 不可用（需手动输密码，可运行 bash setup-local.sh 安装）"
        HAS_SSHPASS=false
    fi
}

# ==================== SSH 辅助函数 ====================

ssh_with_password() {
    local port="$1"
    local user="$2"
    local password="$3"
    shift 3

    if [ "$HAS_SSHPASS" = true ]; then
        sshpass -p "$password" ssh -p "$port" \
            -o StrictHostKeyChecking=no \
            -o ConnectTimeout=10 \
            "${user}@${SERVER_IP}" "$@"
    else
        ssh -p "$port" \
            -o StrictHostKeyChecking=no \
            -o ConnectTimeout=10 \
            "${user}@${SERVER_IP}" "$@"
    fi
}

copy_key_with_password() {
    local port="$1"
    local user="$2"
    local password="$3"

    if [ "$HAS_SSHPASS" = true ]; then
        sshpass -p "$password" ssh-copy-id -p "$port" \
            -o StrictHostKeyChecking=no \
            "${user}@${SERVER_IP}" 2>/dev/null
    else
        echo "请输入 ${user} 的密码（${user}@${SERVER_IP}:${port}）:"
        ssh-copy-id -p "$port" \
            -o StrictHostKeyChecking=no \
            "${user}@${SERVER_IP}"
    fi
}

# ==================== Phase 0: Bootstrap ====================

phase_bootstrap() {
    phase "Phase 0: Bootstrap（打通 SSH）"

    # 先测试密钥登录是否已经可用
    if ssh -p "$INIT_PORT" -o ConnectTimeout=5 -o BatchMode=yes \
        "root@${SERVER_IP}" "echo ok" &>/dev/null; then
        info "root 密钥登录已可用，跳过 bootstrap"
        return 0
    fi

    # 尝试密码 SSH
    echo "尝试用密码连接 root@${SERVER_IP}:${INIT_PORT}..."
    if ssh_with_password "$INIT_PORT" root "$ROOT_PASSWORD" "echo 'SSH密码连接成功'" 2>/dev/null; then
        info "密码 SSH 连接成功，远程执行 bootstrap..."

        # 远程执行 bootstrap 命令（不需要 VNC）
        ssh_with_password "$INIT_PORT" root "$ROOT_PASSWORD" << BOOTSTRAP_EOF
set -e

# 创建 deploy 用户
if ! id "${DEPLOY_USER}" &>/dev/null; then
    useradd -m -s /bin/bash "${DEPLOY_USER}"
    echo "${DEPLOY_USER}:${DEPLOY_PASSWORD}" | chpasswd
    echo "[OK] 用户 ${DEPLOY_USER} 已创建"
else
    echo "[OK] 用户 ${DEPLOY_USER} 已存在"
fi

# sudo 权限
usermod -aG wheel "${DEPLOY_USER}" 2>/dev/null || usermod -aG sudo "${DEPLOY_USER}" 2>/dev/null
if getent group docker &>/dev/null; then
    usermod -aG docker "${DEPLOY_USER}"
fi
echo "${DEPLOY_USER} ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/${DEPLOY_USER}
chmod 440 /etc/sudoers.d/${DEPLOY_USER}
echo "[OK] sudo 已配置"

# SSH 密钥目录
for u in root ${DEPLOY_USER}; do
    if [ "\$u" = "root" ]; then h="/root"; else h="/home/\$u"; fi
    mkdir -p "\$h/.ssh" && chmod 700 "\$h/.ssh"
    touch "\$h/.ssh/authorized_keys" && chmod 600 "\$h/.ssh/authorized_keys"
    chown -R "\$u:\$u" "\$h/.ssh"
done
echo "[OK] SSH 密钥目录就绪"

# 临时开启密码认证（用于 ssh-copy-id）
sed -i 's/^PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
grep -q "^PasswordAuthentication" /etc/ssh/sshd_config || echo "PasswordAuthentication yes" >> /etc/ssh/sshd_config
sed -i 's/^PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
grep -q "^PermitRootLogin" /etc/ssh/sshd_config || echo "PermitRootLogin yes" >> /etc/ssh/sshd_config
systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null
echo "[OK] 密码认证已临时开启"

# 停 firewalld
systemctl stop firewalld 2>/dev/null && echo "[OK] firewalld 已停止" || echo "[OK] firewalld 未运行"
BOOTSTRAP_EOF

        info "Bootstrap 远程执行完成（无需 VNC）"

    else
        # 密码 SSH 失败，需要 VNC
        warn "密码 SSH 连接失败（可能密码认证未开启）"
        echo ""
        echo "============================================"
        echo "  需要手动 VNC 操作（仅此一次）"
        echo "============================================"
        echo ""
        echo "  1. 打开阿里云控制台 → 实例 → 远程连接 → VNC"
        echo "  2. 用 root 登录，逐行执行以下命令："
        echo ""
        echo "  useradd -m -s /bin/bash ${DEPLOY_USER}"
        echo "  echo '${DEPLOY_USER}:${DEPLOY_PASSWORD}' | chpasswd"
        echo "  usermod -aG wheel ${DEPLOY_USER} 2>/dev/null"
        echo "  echo '${DEPLOY_USER} ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/${DEPLOY_USER}"
        echo "  chmod 440 /etc/sudoers.d/${DEPLOY_USER}"
        echo "  sed -i 's/^PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config"
        echo "  sed -i 's/^PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config"
        echo "  systemctl restart sshd"
        echo "  systemctl stop firewalld"
        echo ""
        echo "============================================"
        if [ "$AUTO_YES" = true ]; then
            error "自动模式下无法使用 VNC，请先确保服务器允许密码 SSH"
            exit 1
        fi
        read -p "在 VNC 中执行完成后按回车继续..."
    fi
}

# ==================== Phase 1: 复制 SSH 密钥 ====================

phase_copy_keys() {
    phase "Phase 1: 复制 SSH 公钥"

    # 检查是否已有密钥登录
    if ssh -p "$INIT_PORT" -o ConnectTimeout=5 -o BatchMode=yes \
        "root@${SERVER_IP}" "echo ok" &>/dev/null; then
        info "root 密钥登录已可用"
    else
        echo "复制公钥到 root..."
        copy_key_with_password "$INIT_PORT" root "$ROOT_PASSWORD"
        info "root 公钥已复制"
    fi

    if ssh -p "$INIT_PORT" -o ConnectTimeout=5 -o BatchMode=yes \
        "${DEPLOY_USER}@${SERVER_IP}" "echo ok" &>/dev/null; then
        info "${DEPLOY_USER} 密钥登录已可用"
    else
        echo "复制公钥到 ${DEPLOY_USER}..."
        copy_key_with_password "$INIT_PORT" "$DEPLOY_USER" "$DEPLOY_PASSWORD"
        info "${DEPLOY_USER} 公钥已复制"
    fi

    # 验证
    echo "验证密钥登录..."
    if ssh -p "$INIT_PORT" -o BatchMode=yes "${DEPLOY_USER}@${SERVER_IP}" "whoami" &>/dev/null; then
        info "密钥登录验证成功"
    else
        error "密钥登录验证失败！请检查后重新运行"
        exit 1
    fi
}

# ==================== Phase 2: 安全加固 ====================

phase_init_server() {
    phase "Phase 2: 安全加固（init-server.sh）"

    # 用当前可用的端口上传和执行
    echo "上传 init-server.sh..."
    scp -P "$INIT_PORT" -o StrictHostKeyChecking=no \
        "${SCRIPT_DIR}/init-server.sh" \
        "root@${SERVER_IP}:/root/"

    echo "执行安全加固脚本（这需要几分钟）..."
    ssh -p "$INIT_PORT" -o StrictHostKeyChecking=no \
        "root@${SERVER_IP}" "bash /root/init-server.sh"

    info "安全加固完成"

    # init-server.sh 可能改了端口，验证新端口能否连接
    if [ "$INIT_PORT" != "$SSH_PORT" ]; then
        echo "SSH 端口已从 ${INIT_PORT} 切换到 ${SSH_PORT}，验证中..."
        sleep 2
        if ssh -p "$SSH_PORT" -o ConnectTimeout=10 -o StrictHostKeyChecking=no \
            "${DEPLOY_USER}@${SERVER_IP}" "echo ok" &>/dev/null; then
            info "新端口 ${SSH_PORT} 连接正常"
        else
            error "新端口 ${SSH_PORT} 连接失败！"
            echo "可能原因：阿里云安全组未开放 ${SSH_PORT} 端口"
            echo "请在控制台添加后重新运行本脚本"
            exit 1
        fi
    else
        info "端口未变化（${SSH_PORT}），连接正常"
    fi
}

# ==================== Phase 3: 部署服务 ====================

phase_deploy() {
    phase "Phase 3: 部署 Docker Compose + Nginx"

    # deploy.sh 已有完整逻辑，直接调用
    bash "${SCRIPT_DIR}/deploy.sh" "$SERVER_IP"
}

# ==================== Phase 4: SSH Config ====================

phase_ssh_config() {
    phase "Phase 4: 配置 SSH 快捷方式"

    SSH_CONFIG="$HOME/.ssh/config"
    mkdir -p "$HOME/.ssh"
    touch "$SSH_CONFIG"

    # 检查是否已有此 alias
    if grep -q "^Host ${SSH_ALIAS}$" "$SSH_CONFIG" 2>/dev/null; then
        warn "SSH config 中已存在 '${SSH_ALIAS}'，跳过写入"
        echo "如需更新，请手动编辑 ${SSH_CONFIG}"
    else
        # 确定密钥文件路径
        if [ -f ~/.ssh/id_ed25519 ]; then
            KEY_FILE="~/.ssh/id_ed25519"
        else
            KEY_FILE="~/.ssh/id_rsa"
        fi

        cat >> "$SSH_CONFIG" << EOF

Host ${SSH_ALIAS}
    HostName ${SERVER_IP}
    User ${DEPLOY_USER}
    Port ${SSH_PORT}
    IdentityFile ${KEY_FILE}
EOF
        chmod 600 "$SSH_CONFIG"
        info "已写入 SSH config，以后直接: ssh ${SSH_ALIAS}"
    fi
}

# ==================== 主流程 ====================

main() {
    echo ""
    echo "============================================================"
    echo "  服务器一键初始化"
    echo "  $(date '+%Y-%m-%d %H:%M:%S')"
    echo "============================================================"
    echo ""
    echo "  服务器:     ${SERVER_IP}"
    echo "  初始端口:   ${INIT_PORT}"
    echo "  目标端口:   ${SSH_PORT}"
    echo "  运维用户:   ${DEPLOY_USER}"
    echo ""
    if [ "$AUTO_YES" = true ]; then
        info "自动模式，跳过确认"
    else
        read -p "确认开始？(y/n): " CONFIRM
        [ "$CONFIRM" = "y" ] || exit 0
    fi
    echo ""

    check_local
    phase_bootstrap
    phase_copy_keys
    phase_init_server
    phase_deploy
    phase_ssh_config

    echo ""
    echo "============================================================"
    echo ""
    info "全部完成！"
    echo ""
    echo "  登录服务器:  ssh ${SSH_ALIAS}"
    echo "  网站地址:    http://${SERVER_IP}"
    echo "  API 地址:    http://${SERVER_IP}/api/"
    echo ""
    echo "  配置文件:    ${SSH_CONFIG}"
    echo "  服务目录:    /opt/apps/server-setup/"
    echo "  数据目录:    /opt/data/"
    echo ""
    echo "============================================================"
}

main
