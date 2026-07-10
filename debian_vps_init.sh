#!/bin/bash
set -e

# ============================================================
# 颜色定义
# ============================================================
CLR_RESET='\033[0m'
CLR_YELLOW='\033[1;33m'   # 亮黄色 - 用于标题
CLR_BLUE='\033[1;36m'   # 亮蓝色 - 用于最终总结
CLR_GREEN='\033[1;32m' # 亮绿色 - 用于成功提示
CLR_RED='\033[1;31m'    # 亮红色 - 用于错误提示

# ============================================================
# 辅助函数
# ============================================================

# 打印带颜色的标题（前后空一行）
print_title() {
    echo ""
    echo -e "${CLR_YELLOW}>>> $1${CLR_RESET}"
    echo ""
}

# 打印信息
print_info() {
    echo -e "    [+] $1"
}

# 打印警告
print_warn() {
    echo -e "    ${CLR_YELLOW}[!] $1${CLR_RESET}"
}

# 打印错误
print_error() {
    echo -e "    ${CLR_RED}[X] $1${CLR_RESET}"
}

# 打印成功
print_ok() {
    echo -e "    ${CLR_GREEN}[✓] $1${CLR_RESET}"
}

# ============================================================
# 0. 基础环境设置
# ============================================================
export DEBIAN_FRONTEND=noninteractive
export PATH=$PATH:/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin

print_title "1. 开始 DNS 与基础组件安装"

# 临时解锁并设置 DNS (防止某些 VPS 重装后 DNS 异常)
chattr -i /etc/resolv.conf 2>/dev/null || true
echo -e "nameserver 8.8.8.8\nnameserver 1.1.1.1" > /etc/resolv.conf
print_info "DNS 已临时设置为 8.8.8.8 / 1.1.1.1"

# 更新并安装必备包
apt-get update -y
apt-get install -y wget curl nano git iptables tar zip unzip xz-utils \
    openssl ca-certificates gawk file dnsutils iputils-ping \
    net-tools ethtool bc psmisc perl htop systemd-timesyncd \
    socat jq locales gnupg2 kmod
print_ok "基础组件安装完成"

# ============================================================
# 2. 系统彻底升级
# ============================================================
print_title "2. 系统彻底升级"

apt-get upgrade -y && apt-get full-upgrade -y
apt-get autoremove -y && apt-get clean
print_ok "系统升级完成"

# ============================================================
# 3. 修复并配置语言环境
# ============================================================
print_title "3. 修复并配置语言环境与时区"

# 检查 /usr/share/i18n/locales/ 是否包含 en_US 定义文件
if [ ! -f /usr/share/i18n/locales/en_US ]; then
    print_warn "检测到 locale 定义文件缺失，尝试修复..."

    # 方法1：重新安装 locales 包以恢复数据文件
    apt-get install --reinstall -y locales

    # 方法2：如果还是缺失，尝试安装 locales-all（包含预编译的 locale）
    if [ ! -f /usr/share/i18n/locales/en_US ]; then
        print_warn "仍缺失，尝试安装 locales-all..."
        apt-get install -y locales-all || true
    fi

    # 方法3：极端情况，从 glibc 恢复
    if [ ! -f /usr/share/i18n/locales/en_US ]; then
        print_warn "警告：locale 定义文件仍然缺失，尝试从 glibc 恢复..."
        apt-get install --reinstall -y libc-bin || true
    fi
fi

# 安全地生成 locale
print_info "生成 en_US.UTF-8 locale..."
locale-gen en_US.UTF-8 || {
    print_warn "locale-gen 失败，检查可用 locale..."
    locale -a || true

    # 如果 locales-all 已安装，通常不需要再生成
    if locale -a 2>/dev/null | grep -qi "en_US.utf8"; then
        print_info "发现预编译的 en_US.utf8，跳过生成"
    else
        print_error "无法生成 locale，将使用 C.UTF-8 作为后备"
        touch /tmp/locale_fallback
    fi
}

# 仅在 locale 成功生成后才设置环境变量
if locale -a 2>/dev/null | grep -qi "en_US.utf8"; then
    print_info "配置 en_US.UTF-8 为默认 locale..."
    echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
    locale-gen en_US.UTF-8 2>/dev/null || true

    update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 || {
        print_warn "update-locale 失败，手动写入配置..."
        echo 'LANG=en_US.UTF-8' > /etc/default/locale
        echo 'LC_ALL=en_US.UTF-8' >> /etc/default/locale
    }

    export LANG=en_US.UTF-8
    export LC_ALL=en_US.UTF-8
    LOCALE_SET="en_US.UTF-8"
    print_ok "Locale 已设置为 en_US.UTF-8"
else
    print_warn "使用 C.UTF-8 作为系统 locale..."
    echo 'LANG=C.UTF-8' > /etc/default/locale
    echo 'LC_ALL=C.UTF-8' >> /etc/default/locale
    export LANG=C.UTF-8
    export LC_ALL=C.UTF-8
    LOCALE_SET="C.UTF-8"
    print_ok "Locale 已设置为 C.UTF-8"
fi

# 配置时区
print_info "设置时区为 America/Los_Angeles..."
timedatectl set-timezone America/Los_Angeles || {
    print_warn "timedatectl 失败，使用传统方式..."
    ln -sf /usr/share/zoneinfo/America/Los_Angeles /etc/localtime
    echo "America/Los_Angeles" > /etc/timezone
}
print_ok "时区已设为洛杉矶"

# ============================================================
# 4. 配置时间同步
# ============================================================
print_title "4. 配置时间同步"

printf "[Time]\nNTP=pool.ntp.org\nFallbackNTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org\nRootDistanceMaxSec=5\nPollIntervalMinSec=32\nPollIntervalMaxSec=2048\n" > /etc/systemd/timesyncd.conf
systemctl restart systemd-timesyncd || true
print_ok "时间同步已配置"

# ============================================================
# 5. 开启 TCP BBR
# ============================================================
print_title "5. 开启 TCP BBR"

# 清理旧配置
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

# 提前手动加载模块
modprobe tcp_bbr || true

# 立即应用配置
sysctl -p /etc/sysctl.d/99-z-custom.conf
print_ok "BBR 已配置并生效"

# ============================================================
# 6. 最终锁定 DNS
# ============================================================
print_title "6. 最终锁定 DNS"

chattr +i /etc/resolv.conf
print_ok "DNS 已锁定"

# ============================================================
# 7. 最终总结（亮蓝色）
# ============================================================
echo ""
echo -e "${CLR_BLUE}=================================================${CLR_RESET}"
echo -e "${CLR_BLUE}   初始化成功！${CLR_RESET}"
echo -e "${CLR_BLUE}   使用 Locale: ${LOCALE_SET}${CLR_RESET}"
echo -e "${CLR_BLUE}   BBR 已配置，时区已设为洛杉矶${CLR_RESET}"
echo -e "${CLR_BLUE}   请执行 'reboot' 重启系统以应用所有更改${CLR_RESET}"
echo -e "${CLR_BLUE}=================================================${CLR_RESET}"
echo ""
