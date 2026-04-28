#!/bin/bash
set -e

# 0. 基础环境设置
export DEBIAN_FRONTEND=noninteractive
export PATH=$PATH:/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin

echo ">>> 1. 开始 DNS 与基础组件安装..."

# 临时解锁并设置 DNS (防止某些 VPS 重装后 DNS 异常)
chattr -i /etc/resolv.conf 2>/dev/null || true
echo -e "nameserver 8.8.8.8\nnameserver 1.1.1.1" > /etc/resolv.conf

# 更新并安装必备包
apt-get update -y
apt-get install -y wget curl nano git iptables tar zip unzip xz-utils \
    openssl ca-certificates gawk file dnsutils iputils-ping \
    net-tools ethtool bc psmisc perl htop systemd-timesyncd \
    socat jq locales gnupg2 kmod

echo ">>> 2. 系统彻底升级..."
apt-get upgrade -y && apt-get full-upgrade -y
apt-get autoremove -y && apt-get clean

echo ">>> 3. 配置语言环境与时区 (美国/洛杉矶)..."
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8
timedatectl set-timezone America/Los_Angeles

echo ">>> 4. 配置时间同步..."
printf "[Time]\nNTP=pool.ntp.org\nFallbackNTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org\nRootDistanceMaxSec=5\nPollIntervalMinSec=32\nPollIntervalMaxSec=2048\n" > /etc/systemd/timesyncd.conf
systemctl restart systemd-timesyncd || true

echo ">>> 5. 开启 TCP BBR (解决 Debian 13 不自动启动问题)..."

# 添加判断：如果 /etc/sysctl.conf 存在才执行 sed 替换，避免文件不存在导致脚本中断
if [ -f /etc/sysctl.conf ]; then
    sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
    sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
fi

# 使用高优先级独立文件
cat > /etc/sysctl.d/99-z-custom.conf << 'INNER'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
INNER

# 强制内核启动时加载 bbr 模块
echo "tcp_bbr" > /etc/modules-load.d/bbr.conf

# 提前手动加载模块，防止当前环境未加载导致下一步 sysctl 应用失败
modprobe tcp_bbr || true

# 立即应用配置
sysctl -p /etc/sysctl.d/99-z-custom.conf

echo ">>> 6. 最终锁定 DNS..."
chattr +i /etc/resolv.conf

echo "================================================="
echo "   初始化成功！"
echo "   BBR 已配置，时区已设为洛杉矶，语言为 UTF-8。"
echo "   请执行 'reboot' 重启系统以应用所有更改。"
echo "================================================="
