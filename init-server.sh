#!/bin/bash
# ============================================================
# Phase 2: 服务器安全加固 + 环境配置
#
# 前提条件：
#   - 已执行 bootstrap.sh（Phase 1），SSH 密钥登录已打通
#   - 从 Mac 通过 SSH 以 root 身份执行本脚本
#
# 使用方法（端口用 bootstrap.sh 输出的实际端口，可能是 22 或 58222）：
#   scp -P <当前端口> init-server.sh root@服务器IP:/root/
#   ssh -p <当前端口> root@服务器IP 'bash /root/init-server.sh'
#   注意：脚本会把端口统一改为 58222，执行后需用 58222 重新连接
#
# 本脚本特点：
#   - 完全非交互式，无需手动输入
#   - 用 iptables 替代 firewalld（避免与 Docker 冲突）
#   - 自动检测已有配置（端口、Docker 等），不重复操作
#   - 基于实际部署踩坑经验编写
#
# 踩坑记录（2026-03 阿里云轻量服务器 Docker 镜像）：
#   1. SSH 默认端口可能不是 22（Docker 镜像预设为 58222）
#   2. firewalld 与 Docker 的 iptables 规则冲突，导致外部连接被拒
#   3. Docker 已预装但缺少 Compose 插件
#   4. 密码认证默认关闭，首次连接需通过 VNC 开启
# ============================================================

set -e

# ==================== 配置区（环境变量优先，否则用默认值） ====================

NEW_USER="${DEPLOY_USER:-deploy}"
SSH_PORT="${SSH_PORT:-58222}"
ALLOW_PORTS="80 443 ${SSH_PORT}"

# ==================== 颜色输出 ====================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ==================== 检测系统 ====================

detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS=$ID
    else
        error "无法检测操作系统"
        exit 1
    fi
    info "系统: $OS $VERSION_ID"
}

# ==================== Step 1: 系统更新 ====================

step_update() {
    info "Step 1/8: 更新系统 + 安装常用工具..."
    case $OS in
        ubuntu|debian)
            apt update -y && apt upgrade -y
            apt install -y vim wget unzip htop curl
            ;;
        centos|rhel|alinux|aliyunlinux)
            yum update -y
            yum install -y vim wget unzip htop curl
            ;;
    esac
    info "Step 1 完成"
}

# ==================== Step 2: 确认用户配置 ====================

step_verify_user() {
    info "Step 2/8: 检查 deploy 用户..."

    if ! id "$NEW_USER" &>/dev/null; then
        error "用户 ${NEW_USER} 不存在！请先执行 bootstrap.sh"
        exit 1
    fi

    # 确保免密 sudo
    if [ ! -f "/etc/sudoers.d/${NEW_USER}" ]; then
        echo "${NEW_USER} ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/${NEW_USER}
        chmod 440 /etc/sudoers.d/${NEW_USER}
        info "补充配置: 免密 sudo"
    fi

    # 确保在 docker 组
    if getent group docker &>/dev/null; then
        usermod -aG docker "$NEW_USER" 2>/dev/null || true
    fi

    info "Step 2 完成: ${NEW_USER} (wheel, docker, NOPASSWD sudo)"
}

# ==================== Step 3: 加固 SSH ====================

step_harden_ssh() {
    info "Step 3/8: 加固 SSH..."

    SSHD_CONFIG="/etc/ssh/sshd_config"
    cp "$SSHD_CONFIG" "${SSHD_CONFIG}.bak.$(date +%Y%m%d%H%M)" 2>/dev/null || true

    # 端口
    CURRENT_PORT=$(grep -E "^Port " "$SSHD_CONFIG" | awk '{print $2}')
    if [ "$CURRENT_PORT" != "$SSH_PORT" ]; then
        sed -i "s/^#\?Port .*/Port ${SSH_PORT}/" "$SSHD_CONFIG"
        grep -q "^Port " "$SSHD_CONFIG" || echo "Port ${SSH_PORT}" >> "$SSHD_CONFIG"
        info "SSH 端口: ${CURRENT_PORT:-22} -> ${SSH_PORT}"
    else
        info "SSH 端口已是 ${SSH_PORT}"
    fi

    # PermitRootLogin: 用 prohibit-password 而不是 no
    # 这样密钥仍可登录 root（紧急运维需要），但密码不行
    sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin prohibit-password/' "$SSHD_CONFIG"
    grep -q "^PermitRootLogin" "$SSHD_CONFIG" || echo "PermitRootLogin prohibit-password" >> "$SSHD_CONFIG"

    # 禁止密码登录
    sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' "$SSHD_CONFIG"
    grep -q "^PasswordAuthentication" "$SSHD_CONFIG" || echo "PasswordAuthentication no" >> "$SSHD_CONFIG"

    # 确保公钥认证开启
    sed -i 's/^#\?PubkeyAuthentication.*/PubkeyAuthentication yes/' "$SSHD_CONFIG"
    grep -q "^PubkeyAuthentication" "$SSHD_CONFIG" || echo "PubkeyAuthentication yes" >> "$SSHD_CONFIG"

    systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null

    info "Step 3 完成: 端口=${SSH_PORT}, 密码登录=禁用, root=仅密钥"
}

# ==================== Step 4: 防火墙（iptables） ====================
#
# 踩坑：firewalld 与 Docker 冲突
# ─────────────────────────────────────────────
# Docker 启动时会往 iptables 插入自己的 FORWARD/NAT 规则。
# firewalld 重载时会清掉这些规则，导致容器网络断裂；
# 更严重的是，firewalld 的 zone 默认策略会 DROP 外部流量，
# 即使你用 firewall-cmd 开了端口，Docker 的 iptables 规则
# 优先级更高或互相覆盖，结果就是：端口看起来开了但外部连不上。
#
# 解决方案：禁用 firewalld，直接用 iptables 管理 INPUT 链。
# Docker 只操作 FORWARD/NAT，两者互不干扰。

step_firewall() {
    info "Step 4/8: 配置防火墙（iptables，兼容 Docker）..."

    # 禁用并 mask firewalld（mask 防止被系统更新或其他服务重新拉起）
    if systemctl list-unit-files firewalld.service &>/dev/null; then
        systemctl stop firewalld 2>/dev/null || true
        systemctl disable firewalld 2>/dev/null || true
        systemctl mask firewalld 2>/dev/null || true
        info "firewalld 已禁用并 mask（防止被重新启用）"
    fi

    # 安装 iptables-services 用于持久化规则
    case $OS in
        ubuntu|debian)
            apt install -y iptables-persistent 2>/dev/null || true
            ;;
        centos|rhel|alinux|aliyunlinux)
            yum install -y iptables-services 2>/dev/null || true
            systemctl enable iptables
            ;;
    esac

    # 只操作 INPUT 链，不碰 FORWARD/NAT（那是 Docker 的地盘）
    iptables -F INPUT
    iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
    iptables -A INPUT -i lo -j ACCEPT
    iptables -A INPUT -p icmp -j ACCEPT
    for port in $ALLOW_PORTS; do
        iptables -A INPUT -p tcp --dport "$port" -j ACCEPT
    done
    iptables -A INPUT -j DROP

    # 持久化
    case $OS in
        ubuntu|debian)
            iptables-save > /etc/iptables/rules.v4 2>/dev/null || true
            ;;
        centos|rhel|alinux|aliyunlinux)
            service iptables save
            ;;
    esac

    info "Step 4 完成: 开放端口 ${ALLOW_PORTS}，其余 DROP"
}

# ==================== Step 5: fail2ban ====================

step_fail2ban() {
    info "Step 5/8: 配置 fail2ban..."

    if ! command -v fail2ban-client &>/dev/null; then
        case $OS in
            ubuntu|debian)
                apt install -y fail2ban
                ;;
            centos|rhel|alinux|aliyunlinux)
                yum install -y epel-release 2>/dev/null || true
                yum install -y fail2ban
                ;;
        esac
    fi

    # 检测日志路径
    if [ -f /var/log/secure ]; then
        LOG_PATH="/var/log/secure"
    else
        LOG_PATH="/var/log/auth.log"
    fi

    cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
bantime  = 3600
findtime = 600
maxretry = 3
ignoreip = 127.0.0.1/8

[sshd]
enabled  = true
port     = ${SSH_PORT}
filter   = sshd
logpath  = ${LOG_PATH}
maxretry = 3
backend  = auto
EOF

    systemctl enable fail2ban
    systemctl restart fail2ban

    info "Step 5 完成: 3次失败封IP 1小时"
}

# ==================== Step 6: Docker + Compose ====================

step_docker() {
    info "Step 6/8: 检查 Docker..."

    if command -v docker &>/dev/null; then
        info "Docker 已安装: $(docker --version)"
    else
        case $OS in
            ubuntu|debian)
                apt install -y ca-certificates curl gnupg
                install -m 0755 -d /etc/apt/keyrings
                curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
                chmod a+r /etc/apt/keyrings/docker.gpg
                echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null
                apt update -y
                apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
                ;;
            centos|rhel|alinux|aliyunlinux)
                yum install -y yum-utils
                yum-config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo
                yum install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
                ;;
        esac
        systemctl enable docker
        systemctl start docker
    fi

    # 确保 deploy 在 docker 组
    usermod -aG docker "$NEW_USER" 2>/dev/null || true

    # 检查 Docker Compose（很多预装 Docker 的镜像缺少 Compose 插件）
    if ! docker compose version &>/dev/null; then
        warn "Docker Compose 插件缺失，安装中..."
        mkdir -p /usr/local/lib/docker/cli-plugins/
        COMPOSE_URL="https://github.com/docker/compose/releases/latest/download/docker-compose-linux-$(uname -m)"
        curl -SL "$COMPOSE_URL" -o /usr/local/lib/docker/cli-plugins/docker-compose
        chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
        info "Docker Compose 已安装: $(docker compose version)"
    else
        info "Docker Compose 已安装: $(docker compose version)"
    fi

    info "Step 6 完成"
}

# ==================== Step 7: 时区 ====================

step_timezone() {
    info "Step 7/8: 设置时区..."
    timedatectl set-timezone Asia/Shanghai
    info "Step 7 完成: $(timedatectl | grep 'Time zone' | awk '{print $3}')"
}

# ==================== Step 8: 项目目录 ====================

step_project_dirs() {
    info "Step 8/8: 创建项目目录..."

    for dir in /opt/apps /opt/data/photos /opt/data/db /opt/data/backups; do
        mkdir -p "$dir"
    done
    chown -R "${NEW_USER}:${NEW_USER}" /opt/apps /opt/data

    info "Step 8 完成"
}

# ==================== 主流程 ====================

main() {
    echo ""
    echo "============================================================"
    echo "  Phase 2: 服务器安全加固"
    echo "  $(date '+%Y-%m-%d %H:%M:%S')"
    echo "============================================================"
    echo ""

    if [ "$(id -u)" -ne 0 ]; then
        error "请以 root 身份运行"
        exit 1
    fi

    detect_os

    step_update
    step_verify_user
    step_harden_ssh
    step_firewall
    step_fail2ban
    step_docker
    step_timezone
    step_project_dirs

    echo ""
    echo "============================================================"
    info "全部完成！安全配置总结："
    echo ""
    echo "  SSH 端口:       ${SSH_PORT}"
    echo "  SSH 密码登录:   禁用"
    echo "  SSH root:       仅密钥（prohibit-password）"
    echo "  防火墙:         iptables (开放 ${ALLOW_PORTS})"
    echo "  fail2ban:       3次失败封禁1小时"
    echo "  Docker:         $(docker --version 2>/dev/null)"
    echo "  Compose:        $(docker compose version 2>/dev/null)"
    echo "  时区:           Asia/Shanghai"
    echo ""
    echo "  登录方式:  ssh -p ${SSH_PORT} ${NEW_USER}@服务器IP"
    echo "  应用目录:  /opt/apps/"
    echo "  数据目录:  /opt/data/"
    echo ""
    echo "  下一步: 在 Mac 上执行 bash deploy.sh 服务器IP"
    echo "============================================================"
}

main
