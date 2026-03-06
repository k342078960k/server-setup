# 服务器运维 SOP（标准操作流程）

> 最后更新：2026-03-05
> 适用于：阿里云轻量应用服务器

---

## 一、概念说明

### SSH 密钥是什么

SSH 密钥是一对文件，存在你的 Mac 上（`~/.ssh/` 目录）：

- **私钥** `id_ed25519` — 留在你电脑上，不给任何人
- **公钥** `id_ed25519.pub` — 传到服务器上，相当于"锁"

有了它，登录服务器不需要输密码。**一台 Mac 只需要生成一次**，之后所有服务器都用同一把钥匙。

### 端口是什么

SSH 端口就是服务器的"门牌号"。默认是 22，但 22 太常见，容易被黑客扫描，所以我们改成一个自定义的数字。

```
购买服务器 → SSH 初始端口（INIT_PORT）
                 ↓
          纯净系统 = 22
          Docker 镜像 = 58222（阿里云预设）
          不确定 → VNC 里查: grep "^Port" /etc/ssh/sshd_config
                 ↓
    init-server.sh 统一改为 → SSH_PORT（默认 58222，你可以改成任意数字）
                 ↓
    以后所有连接都用 SSH_PORT
```

SSH_PORT 可以填 **10000-65535 之间的任意数字**，比如 58222、39022、42222。只要不和常用端口冲突（80/443/3306/8080 等）就行。

---

## 二、新 Mac 一次性配置（只做一次）

> 一台新 Mac 只需执行一次，以后买多少服务器都不用再管。

### 📍 在哪：Mac 终端

```bash
cd /path/to/server-setup
bash setup-local.sh
```

这个脚本做两件事：

1. **生成 SSH 密钥**（如果没有的话）— 一路回车即可
2. **安装 sshpass** — 让后续脚本能自动输密码，免手动交互

执行完会显示你的公钥内容和环境状态。

> 如果你之前已经用过 `ssh-keygen` 或 GitHub 时生成过密钥，这步会跳过生成，直接显示已有的密钥。

---

## 三、新服务器部署流程

### 总览

| 步骤 | 在哪操作 | 做什么 | 需要交互吗 |
|------|---------|--------|-----------|
| Step 1 | 🌐 阿里云控制台 | 买服务器 + 开安全组端口 | 网页点击 |
| Step 2 | 💻 Mac 终端 | 编辑 server.conf（填 3 个值） | 编辑文件 |
| Step 3 | 💻 Mac 终端 | `bash setup-all.sh` | 一个 y 确认 |

### Step 1：阿里云控制台 🌐

1. 购买服务器，记录 **公网 IP**
2. 进入实例 → **防火墙/安全组** → 添加以下规则：

| 端口 | 协议 | 说明 |
|------|------|------|
| 22 | TCP | SSH 初始端口（纯净系统用，跑完后可删） |
| 58222 | TCP | SSH 目标端口（或你在 server.conf 自定义的值） |
| 80 | TCP | HTTP |
| 443 | TCP | HTTPS |

> 22 和 58222 都开。init-server.sh 跑完后统一用目标端口，届时可删 22。

### Step 2：编辑配置 💻

```bash
cd /path/to/server-setup
vim server.conf       # 或用任何编辑器
```

只需改 3 个值：

```bash
SERVER_IP="1.2.3.4"           # ← 新服务器的公网 IP
INIT_PORT="22"                # ← 纯净系统填 22，Docker 镜像填 58222
ROOT_PASSWORD="xxx"           # ← 购买时设的 root 密码
```

其余保持默认。如果想自定义 SSH 端口，改 `SSH_PORT`（记得阿里云安全组也要开对应端口）。

### Step 3：一键执行 💻

```bash
bash setup-all.sh
```

全自动流程：

```
检查本地环境（SSH 密钥是否存在）
        ↓
Phase 0: 尝试密码 SSH 连服务器
         ├─ 成功 → 远程执行 bootstrap（创建用户、开密码认证、停 firewalld）
         └─ 失败 → 打印 VNC 手动命令，等你执行完按回车
        ↓
Phase 1: 自动复制 SSH 公钥到服务器（root + deploy）
         ← 这就是把你 Mac 的公钥传上去，以后免密码登录
        ↓
Phase 2: 上传 init-server.sh 并执行
         • 系统更新 + 常用工具
         • SSH 加固（端口改为 SSH_PORT、禁密码、root 仅密钥）
         • iptables 防火墙（替代 firewalld，兼容 Docker）
         • fail2ban（3次失败封IP 1小时）
         • Docker + Compose
         • 时区 Asia/Shanghai
         • 项目目录 /opt/apps/ + /opt/data/
        ↓
Phase 3: 部署 Docker Compose + Nginx
        ↓
Phase 4: 写入 Mac 的 ~/.ssh/config 快捷方式
        ↓
完成！ssh myserver 即可登录
```

### 如果 Phase 0 需要 VNC

大多数情况自动通过。如果服务器默认关闭了密码认证（少数镜像），脚本会暂停并显示命令：

1. 阿里云控制台 → 实例 → **远程连接 → VNC**
2. 用 root 登录
3. **逐行**粘贴脚本显示的命令（约 7 行）
4. 回到 Mac 终端按回车继续

### Step 完成后

```bash
# 以后登录服务器
ssh myserver

# 可选：去阿里云控制台删 22 端口规则
```

---

## 四、文件清单

```
server-setup/
├── server.conf          # 【每台服务器改一次】IP、端口、密码
├── setup-local.sh       # 【每台 Mac 跑一次】生成 SSH 密钥 + 安装 sshpass
├── setup-all.sh         # 【每台服务器跑一次】串起全部流程
├── bootstrap.sh         # [自动/手动] VNC 引导脚本
├── init-server.sh       # [自动调用] 服务器安全加固（在服务器上执行）
├── deploy.sh            # [自动调用] Docker 部署（在 Mac 上执行）
├── docker-compose.yml   # [自动上传] Docker Compose 编排
├── SOP.md               # 本文档
└── nginx/
    ├── conf.d/default.conf
    └── html/index.html
```

**日常操作只需关心**：`server.conf`（填配置）→ `setup-all.sh`（执行）。

---

## 五、踩坑记录

### 坑 1：firewalld 与 Docker 冲突（最严重）

**现象**：端口在 `ss -tlnp` 显示监听中，安全组也开了，外部 Connection refused。

**原因**：Docker 的 iptables 规则和 firewalld 互相覆盖。

**脚本处理**：禁用 firewalld 并 mask，用 iptables 直接管理。

### 坑 2：阿里云 Docker 镜像 SSH 端口不是 22

**现象**：`ssh root@IP` 被拒。

**脚本处理**：`server.conf` 的 `INIT_PORT` 让你指定。

### 坑 3：SSH 密钥的鸡生蛋问题

**现象**：密码认证关闭 → 无法 SSH → 无法传密钥。

**脚本处理**：先尝试密码 SSH，失败则引导 VNC。

### 坑 4：VNC 无法粘贴长命令

**脚本处理**：需要 VNC 时只打印短命令（约 7 行）。

### 坑 5：Docker 预装但缺 Compose

**脚本处理**：自动检测并从 GitHub 下载。

### 坑 6：切端口后 known_hosts 报警

**脚本处理**：使用 `-o StrictHostKeyChecking=no` 自动接受。

---

## 六、日常运维

### 6.1 登录

```bash
ssh myserver
```

### 6.2 查看状态

```bash
docker ps -a                          # 容器状态
docker logs 容器名 --tail 100         # 容器日志
free -h && df -h                      # 内存 + 磁盘
htop                                  # CPU 实时
```

### 6.3 更新部署

```bash
# Mac 上一键
cd /path/to/server-setup && bash deploy.sh

# 或服务器上手动
ssh myserver
cd /opt/apps/server-setup
docker compose down && docker compose up -d --build
```

### 6.4 安全日志

```bash
sudo fail2ban-client status sshd      # fail2ban
sudo last -20                         # 登录记录
sudo lastb -20                        # 失败记录
```

### 6.5 备份

```bash
# 服务器上打包
tar -czf /opt/data/backups/backup_$(date +%Y%m%d).tar.gz /opt/data/db/ /opt/data/photos/

# 下载到 Mac
scp myserver:/opt/data/backups/backup_*.tar.gz ~/Desktop/
```

---

## 七、故障处理

### 7.1 SSH 连不上

| 症状 | 原因 | 解决 |
|------|------|------|
| Connection refused | 安全组没开端口 | 阿里云控制台添加端口 |
| Connection refused | firewalld 又启动了 | VNC → `sudo systemctl stop firewalld && sudo systemctl mask firewalld` |
| Connection timed out | fail2ban 封了你 | 等 1 小时或换网络 |
| Permission denied | 密钥权限不对 | `chmod 600 ~/.ssh/id_ed25519` |

**终极后路**：阿里云 VNC 远程连接。

### 7.2 iptables 规则丢失

```bash
sudo service iptables restart          # 先尝试重载

# 如果彻底丢了
sudo iptables -F INPUT
sudo iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
sudo iptables -A INPUT -i lo -j ACCEPT
sudo iptables -A INPUT -p icmp -j ACCEPT
sudo iptables -A INPUT -p tcp --dport 58222 -j ACCEPT
sudo iptables -A INPUT -p tcp --dport 80 -j ACCEPT
sudo iptables -A INPUT -p tcp --dport 443 -j ACCEPT
sudo iptables -A INPUT -j DROP
sudo service iptables save
```

### 7.3 Docker 容器挂了

```bash
docker ps -a                           # 看状态
docker logs 容器名                      # 看日志
docker compose restart                 # 重启
docker compose down && docker compose up -d --build   # 重建
```

---

## 八、安全检查清单（每月一次）

- [ ] `sudo fail2ban-client status sshd` — 在运行
- [ ] `sudo last -20` — 无异常登录
- [ ] `sudo yum update` 或 `sudo apt update` — 安全更新
- [ ] `df -h` — 磁盘充足
- [ ] `docker ps` — 容器正常
- [ ] `sudo iptables -L INPUT -n` — 防火墙完整
- [ ] `systemctl is-active firewalld` — 确认 inactive

---

## 九、关键信息速查

| 项目 | 值 |
|------|---|
| 本地配置 | `bash setup-local.sh`（Mac，一次性） |
| 服务器配置 | 编辑 `server.conf` → `bash setup-all.sh` |
| SSH 登录 | `ssh myserver` |
| SSH 端口 | 见 server.conf 的 SSH_PORT（默认 58222） |
| 运维用户 | deploy |
| 应用目录 | /opt/apps/ |
| 数据目录 | /opt/data/ |
| 防火墙 | iptables（不是 firewalld） |

---

## 十、费用

- 服务器：¥68/年（首年），续费可能涨价
- 域名（可选）：¥10-75/年
- 其他：无隐性费用
- **不要勾自动续费**
