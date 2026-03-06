#!/bin/bash
# ============================================================
# 一键部署脚本（在 Mac 上执行）
#
# 将 Docker Compose + Nginx 配置推送到服务器并启动服务。
#
# 用法:
#   bash deploy.sh                  # 使用 SSH config 中的 myserver
#   bash deploy.sh <服务器IP>        # 指定 IP（端口默认 58222）
# ============================================================

set -e

# ==================== 配置（优先读 server.conf） ====================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ -f "${SCRIPT_DIR}/server.conf" ]; then
    source "${SCRIPT_DIR}/server.conf"
fi

REMOTE_USER="${DEPLOY_USER:-deploy}"
REMOTE_DIR="/opt/apps/server-setup"
SSH_PORT="${SSH_PORT:-58222}"

# ==================== 颜色 ====================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ==================== 解析参数 ====================

if [ -n "$1" ]; then
    SERVER_IP="$1"
    SSH_CMD="ssh -p ${SSH_PORT} ${REMOTE_USER}@${SERVER_IP}"
    SCP_CMD="scp -P ${SSH_PORT}"
    SCP_TARGET="${REMOTE_USER}@${SERVER_IP}"
else
    # 使用 SSH config 中的 myserver 配置
    SSH_CMD="ssh myserver"
    SCP_CMD="scp"
    SCP_TARGET="myserver"
    info "使用 SSH config: myserver"
fi

# ==================== Step 1: 测试连接 ====================

info "Step 1: 测试 SSH 连接..."
if $SSH_CMD "echo 'OK'" 2>/dev/null; then
    info "连接正常"
else
    error "SSH 连接失败"
    echo ""
    echo "  排查步骤："
    echo "  1. 确认服务器 IP 正确"
    echo "  2. 确认 SSH 端口 ${SSH_PORT}（非默认 22）"
    echo "  3. 确认密钥登录已配置"
    echo "  4. 如果 Connection refused → 检查阿里云安全组 + 服务器防火墙"
    echo "     可能原因：firewalld 重新启动了（与 Docker 冲突）"
    echo "     解决：VNC 登录后 systemctl stop firewalld && systemctl disable firewalld"
    exit 1
fi

# ==================== Step 2: 上传文件 ====================

info "Step 2: 上传配置文件..."

$SSH_CMD "sudo mkdir -p ${REMOTE_DIR} && sudo chown ${REMOTE_USER}:${REMOTE_USER} ${REMOTE_DIR}"

$SCP_CMD -r \
    "${SCRIPT_DIR}/docker-compose.yml" \
    "${SCRIPT_DIR}/nginx" \
    "${SCP_TARGET}:${REMOTE_DIR}/"

info "文件上传完成"

# ==================== Step 3: 启动服务 ====================

info "Step 3: 启动 Docker 服务..."

$SSH_CMD << 'REMOTE_SCRIPT'
cd /opt/apps/server-setup

echo "拉取 Docker 镜像..."
docker compose pull 2>/dev/null || true

echo "停止旧服务..."
docker compose down 2>/dev/null || true

echo "启动服务..."
docker compose up -d

echo ""
echo "容器状态:"
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
REMOTE_SCRIPT

# ==================== Step 4: 验证 ====================

info "Step 4: 等待服务启动..."
sleep 5

if [ -n "$SERVER_IP" ]; then
    CHECK_URL="http://${SERVER_IP}"
else
    CHECK_URL="http://$(ssh myserver 'curl -s ifconfig.me' 2>/dev/null || echo '你的服务器IP')"
fi

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 10 "${CHECK_URL}" 2>/dev/null || echo "000")

echo ""
echo "============================================================"
if [ "$HTTP_CODE" = "200" ]; then
    info "部署成功！HTTP 状态码: ${HTTP_CODE}"
else
    warn "HTTP 状态码: ${HTTP_CODE}（可能需要等几秒钟）"
fi
echo ""
echo "  网站地址:  ${CHECK_URL}"
echo "  API 地址:  ${CHECK_URL}/api/"
echo "  健康检查:  ${CHECK_URL}/health"
echo ""
echo "  常用命令:"
echo "    查看日志:  ${SSH_CMD} 'cd ${REMOTE_DIR} && docker compose logs -f'"
echo "    重启服务:  ${SSH_CMD} 'cd ${REMOTE_DIR} && docker compose restart'"
echo "    停止服务:  ${SSH_CMD} 'cd ${REMOTE_DIR} && docker compose down'"
echo "============================================================"
