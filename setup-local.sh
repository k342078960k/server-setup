#!/bin/bash
# ============================================================
# Mac 本地环境一次性配置
#
# 一台新 Mac 只需执行一次，之后买多少台服务器都不用再跑。
# 做两件事：
#   1. 生成 SSH 密钥对（如果没有的话）
#   2. 安装 sshpass（用于自动输入密码，避免手动输入）
#
# 用法:
#   bash setup-local.sh
# ============================================================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }

echo ""
echo "============================================"
echo "  Mac 本地环境配置"
echo "============================================"
echo ""

# ==================== 1. SSH 密钥 ====================

echo "--- SSH 密钥 ---"
echo ""

if [ -f ~/.ssh/id_ed25519.pub ]; then
    info "SSH 密钥已存在: ~/.ssh/id_ed25519"
    echo ""
    echo "  公钥内容（这就是要传到服务器上的东西）:"
    echo ""
    echo "  $(cat ~/.ssh/id_ed25519.pub)"
    echo ""
elif [ -f ~/.ssh/id_rsa.pub ]; then
    info "SSH 密钥已存在: ~/.ssh/id_rsa（RSA 格式，也能用）"
    echo ""
    echo "  公钥内容:"
    echo ""
    echo "  $(cat ~/.ssh/id_rsa.pub)"
    echo ""
else
    echo "未找到 SSH 密钥，现在生成。"
    echo "直接按 3 次回车即可（不需要设置密码）。"
    echo ""
    ssh-keygen -t ed25519 -C "$(whoami)@$(hostname)" -f ~/.ssh/id_ed25519
    echo ""
    info "SSH 密钥已生成"
    echo ""
    echo "  私钥（不要给任何人）: ~/.ssh/id_ed25519"
    echo "  公钥（传到服务器用）: ~/.ssh/id_ed25519.pub"
    echo ""
    echo "  公钥内容:"
    echo ""
    echo "  $(cat ~/.ssh/id_ed25519.pub)"
    echo ""
fi

# 确保权限正确
chmod 700 ~/.ssh 2>/dev/null
chmod 600 ~/.ssh/id_ed25519 2>/dev/null
chmod 644 ~/.ssh/id_ed25519.pub 2>/dev/null
chmod 600 ~/.ssh/id_rsa 2>/dev/null
chmod 644 ~/.ssh/id_rsa.pub 2>/dev/null

# ==================== 2. sshpass ====================

echo "--- sshpass ---"
echo ""

if command -v sshpass &>/dev/null; then
    info "sshpass 已安装: $(which sshpass)"
else
    echo "sshpass 用于自动输入密码（免手动交互）。"
    echo ""

    if ! command -v brew &>/dev/null; then
        warn "Homebrew 未安装，无法自动安装 sshpass"
        echo ""
        echo "  请先安装 Homebrew:"
        echo "  /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
        echo ""
        echo "  然后重新运行本脚本。"
        echo "  （没有 sshpass 也能用，只是 setup-all.sh 会让你手动输密码）"
    else
        echo "正在通过 Homebrew 安装..."
        if brew install esolitos/ipa/sshpass 2>/dev/null; then
            info "sshpass 已安装"
        elif brew install hudochenber/sshpass/sshpass 2>/dev/null; then
            info "sshpass 已安装"
        else
            warn "sshpass 安装失败（不影响使用，只是需要手动输密码）"
        fi
    fi
fi

# ==================== 总结 ====================

echo ""
echo "============================================"
echo "  本地环境配置完成"
echo "============================================"
echo ""

# 汇总状态
if [ -f ~/.ssh/id_ed25519.pub ]; then
    KEY_STATUS="✓ ed25519"
elif [ -f ~/.ssh/id_rsa.pub ]; then
    KEY_STATUS="✓ RSA"
else
    KEY_STATUS="✗ 未生成"
fi

if command -v sshpass &>/dev/null; then
    SSHPASS_STATUS="✓ 已安装"
else
    SSHPASS_STATUS="✗ 未安装（可选）"
fi

echo "  SSH 密钥:  ${KEY_STATUS}"
echo "  sshpass:   ${SSHPASS_STATUS}"
echo ""
echo "  下一步: 编辑 server.conf → 运行 bash setup-all.sh"
echo ""
