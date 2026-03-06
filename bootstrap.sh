#!/bin/bash
# ============================================================
# Phase 1: 引导脚本（在 VNC 控制台中执行）
#
# 解决的问题：
#   阿里云 Docker 镜像自带的 SSH 可能无法从外部连接（端口不确定、
#   密码认证关闭、firewalld 与 Docker 冲突等），需要先在 VNC 里
#   做最小化配置，打通 SSH 通道后再跑完整的 init-server.sh。
#
# 使用方法：
#   1. 在阿里云控制台打开 VNC 远程连接
#   2. 以 root 登录
#   3. 将本脚本内容粘贴执行（VNC 可能无法直接粘贴长文本，
#      可以用 curl 下载或手动逐段粘贴）
#
# 执行完后，从 Mac 终端执行：
#   ssh-copy-id -p <SSH端口> root@<服务器IP>
#   ssh-copy-id -p <SSH端口> deploy@<服务器IP>
# ============================================================

set -e

# ==================== 配置 ====================

NEW_USER="deploy"
DEPLOY_PASSWORD="TempPass123!"   # 临时密码，init-server.sh 会禁用密码登录

# ==================== 颜色 ====================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
info()  { echo -e "${GREEN}[OK]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!!]${NC} $1"; }

echo ""
echo "============================================"
echo "  Phase 1: VNC 引导配置"
echo "============================================"
echo ""

# ==================== 1. 检测当前 SSH 端口 ====================

CURRENT_PORT=$(grep -E "^Port " /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}')
if [ -z "$CURRENT_PORT" ]; then
    CURRENT_PORT=$(ss -tlnp | grep sshd | grep -oP ':\K\d+' | head -1)
fi
CURRENT_PORT="${CURRENT_PORT:-22}"
info "当前 SSH 端口: ${CURRENT_PORT}"

# ==================== 2. 创建 deploy 用户 ====================

if id "$NEW_USER" &>/dev/null; then
    info "用户 ${NEW_USER} 已存在"
else
    useradd -m -s /bin/bash "$NEW_USER"
    echo "${NEW_USER}:${DEPLOY_PASSWORD}" | chpasswd
    info "用户 ${NEW_USER} 已创建（临时密码: ${DEPLOY_PASSWORD}）"
fi

# 加入 wheel 组 + docker 组
usermod -aG wheel "$NEW_USER" 2>/dev/null || usermod -aG sudo "$NEW_USER" 2>/dev/null
if getent group docker &>/dev/null; then
    usermod -aG docker "$NEW_USER"
fi

# 配置免密 sudo
echo "${NEW_USER} ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/${NEW_USER}
chmod 440 /etc/sudoers.d/${NEW_USER}
info "deploy 免密 sudo 已配置"

# ==================== 3. 准备 SSH 密钥目录 ====================

for TARGET_USER in root "$NEW_USER"; do
    if [ "$TARGET_USER" = "root" ]; then
        USER_HOME="/root"
    else
        USER_HOME="/home/${TARGET_USER}"
    fi
    SSH_DIR="${USER_HOME}/.ssh"

    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"
    touch "${SSH_DIR}/authorized_keys"
    chmod 600 "${SSH_DIR}/authorized_keys"
    chown -R "${TARGET_USER}:${TARGET_USER}" "$SSH_DIR"
done
info "SSH 密钥目录已准备"

# ==================== 4. 临时开启密码认证 ====================

SSHD_CONFIG="/etc/ssh/sshd_config"

sed -i 's/^PasswordAuthentication.*/PasswordAuthentication yes/' "$SSHD_CONFIG"
if ! grep -q "^PasswordAuthentication" "$SSHD_CONFIG"; then
    echo "PasswordAuthentication yes" >> "$SSHD_CONFIG"
fi

sed -i 's/^PermitRootLogin.*/PermitRootLogin yes/' "$SSHD_CONFIG"
if ! grep -q "^PermitRootLogin" "$SSHD_CONFIG"; then
    echo "PermitRootLogin yes" >> "$SSHD_CONFIG"
fi

systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null
info "密码认证已临时开启"

# ==================== 5. 临时关闭 firewalld ====================
# 踩坑记录：firewalld 的 iptables 规则会和 Docker 冲突，
# 导致即使端口开放了外部也连不上。init-server.sh 会用 iptables 替代。

if systemctl is-active firewalld &>/dev/null; then
    systemctl stop firewalld
    info "firewalld 已临时停止（避免与 Docker 冲突）"
else
    info "firewalld 未运行，跳过"
fi

# ==================== 完成 ====================

echo ""
echo "============================================"
warn "Phase 1 完成！现在从 Mac 终端执行："
echo ""
echo "  # 1. 测试连接"
echo "  ssh -p ${CURRENT_PORT} root@服务器IP"
echo ""
echo "  # 2. 复制公钥（两个用户都要）"
echo "  ssh-copy-id -p ${CURRENT_PORT} root@服务器IP"
echo "  ssh-copy-id -p ${CURRENT_PORT} deploy@服务器IP"
echo ""
echo "  # 3. 验证密钥登录（不应再问密码）"
echo "  ssh -p ${CURRENT_PORT} deploy@服务器IP whoami"
echo ""
echo "  # 4. 上传并执行 Phase 2"
echo "  scp -P ${CURRENT_PORT} init-server.sh root@服务器IP:/root/"
echo "  ssh -p ${CURRENT_PORT} root@服务器IP 'bash /root/init-server.sh'"
echo "============================================"
