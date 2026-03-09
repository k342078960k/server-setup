# server-setup

一键初始化并部署云服务器。从裸机到安全加固 + Docker + Nginx，全自动完成。

基于阿里云轻量应用服务器的实际部署踩坑经验编写，也适用于其他有公网 IP 的 VPS。

## 功能

- SSH 安全加固（自定义端口、禁密码登录、root 仅密钥）
- 防火墙配置（iptables，兼容 Docker）
- fail2ban 入侵防护
- Docker + Compose 安装
- Nginx 反向代理部署
- 全程自动化，支持 AI agent 调用

## 快速开始

### 1. 本地环境（每台 Mac 一次）

```bash
bash setup-local.sh
```

生成 SSH 密钥 + 安装 sshpass。

### 2. 新服务器部署

```bash
# 复制配置模板
cp server.conf.example server.conf

# 编辑，填 3 个值：SERVER_IP、INIT_PORT、ROOT_PASSWORD
vim server.conf

# 一键初始化（安全加固 + Docker 安装）
bash setup-all.sh

# 部署服务（上传配置 + 启动容器）
bash deploy.sh
```

`setup-all.sh` 负责把裸机变成可用的 Docker 服务器，`deploy.sh` 负责把应用部署上去。两步分开，方便后续单独重新部署。

### 3. 完全自动化模式（AI agent / CI/CD）

```bash
bash setup-all.sh \
  --ip 1.2.3.4 \
  --password 'your-root-password' \
  --init-port 22 \
  --yes
```

## 前提条件

在云控制台的防火墙/安全组中开放以下端口：

| 端口 | 用途 |
|------|------|
| 22 | SSH 初始端口（部署后可删） |
| 58222 | SSH 目标端口（或自定义值） |
| 80 | HTTP |
| 443 | HTTPS |

## 文件说明

| 文件 | 作用 | 什么时候用 |
|------|------|-----------|
| `server.conf.example` | 配置模板 | 复制为 `server.conf` 并填写 |
| `setup-local.sh` | Mac 一次性配置 | 每台电脑跑一次 |
| `setup-all.sh` | 一键部署主脚本 | 每台服务器跑一次 |
| `bootstrap.sh` | VNC 引导脚本 | 自动调用 / 手动在 VNC 用 |
| `init-server.sh` | 安全加固 | 自动调用（在服务器上执行） |
| `deploy.sh` | Docker 部署 | 自动调用 / 单独重新部署 |
| `skill.json` | Skill 描述清单 | AI agent / 自动化集成 |
| `SOP.md` | 运维手册 | 日常运维参考 |

## 部署后

```bash
# 登录服务器
ssh myserver

# 网站
http://<服务器IP>

# API
http://<服务器IP>/api/

# 重新部署（修改了 docker-compose.yml 或 nginx 配置后）
bash deploy.sh
```

## 多项目部署

服务器通过 Nginx 反向代理 + Docker Compose 管理服务，天然支持多项目。添加新项目时：

1. 在 `docker-compose.yml` 中新增一个 service
2. 在 `nginx/conf.d/` 中添加对应的 location 或 server 配置
3. `bash deploy.sh` 重新部署

每个项目作为独立容器运行，互不影响。具体配置等项目确定后再处理。

## 已处理的坑

1. **firewalld 与 Docker 冲突** — 禁用 firewalld，用 iptables 替代
2. **SSH 端口不是 22** — `INIT_PORT` 配置项适配
3. **密钥登录的鸡生蛋问题** — 自动尝试密码 SSH，失败引导 VNC
4. **VNC 无法粘贴** — 只输出短命令
5. **Docker Compose 未预装** — 自动检测并安装
6. **切端口 known_hosts 报警** — 自动处理

## 许可

MIT
