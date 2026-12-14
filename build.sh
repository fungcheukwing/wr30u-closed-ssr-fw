#!/usr/bin/env bash
# =============================================================================
# Xiaomi WR30U (MT7981B) firmware: MTK closed-source Wi-Fi driver + ssr-plus
#
#  base    : hanwckf/immortalwrt-mt798x  (branch openwrt-21.02)
#            -> MTK SDK closed driver (mt_wifi), opkg + iptables, ssr-plus native
#  ssr-plus: fw876/helloworld, pinned to a 2023-12 commit (21.02 compatible)
#  xray    : official prebuilt arm64 binary injected into files/ (no golang needed)
#
#  usage:   PROFILE=xiaomi_mi-router-wr30u-112m JOBS=4 ./build.sh
# =============================================================================

set -euo pipefail

REPO="https://github.com/hanwckf/immortalwrt-mt798x.git"
BRANCH="${BRANCH:-openwrt-21.02}"
PROFILE="${PROFILE:-xiaomi_mi-router-wr30u-112m}"
JOBS="${JOBS:-4}"
SRC="${SRC:-$PWD/src}"
HW_REPO="https://github.com/fw876/helloworld.git"
HW_SHA="${HW_SHA:-3c707988a27b0e44acd5059b790302a7902e8093}"
XRAY_VER="${XRAY_VER:-25.1.1}"
OUT="$PWD/out"

log() { echo "[$(date +%H:%M:%S)] $*"; }

log "base    = $REPO ($BRANCH)"
log "profile = $PROFILE"
log "jobs    = $JOBS"
log "src     = $SRC"

mkdir -p "$OUT"

# ---------------------------------------------------------------- 1. main tree
if [ ! -d "$SRC/.git" ]; then
  log "cloning immortalwrt-mt798x ..."
  git clone --depth 1 -b "$BRANCH" "$REPO" "$SRC"
fi
cd "$SRC"
git log --oneline -1

# ------------------------------------------------------- 2. helloworld (pinned)
HW_DIR="$(dirname "$SRC")/helloworld"
if [ ! -d "$HW_DIR/.git" ]; then
  log "cloning helloworld @ ${HW_SHA:0:8}"
  git clone "$HW_REPO" "$HW_DIR"
  git -C "$HW_DIR" checkout -q "$HW_SHA"
fi
log "helloworld head: $(git -C "$HW_DIR" log --oneline -1)"

if ! grep -q '^src-link helloworld' feeds.conf.default; then
  echo "src-link helloworld $HW_DIR" >> feeds.conf.default
fi
grep 'helloworld' feeds.conf.default

./scripts/feeds update -a
./scripts/feeds install -a

# ------------------------------------------------ 3. prebuilt xray (arm64)
if [ ! -x files/usr/bin/xray ]; then
  log "fetching prebuilt xray $XRAY_VER (arm64-v8a)"
  mkdir -p files/usr/bin /tmp/xray
  wget -q -O /tmp/xray/x.zip \
    "https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VER}/Xray-linux-arm64-v8a.zip"
  unzip -o -q /tmp/xray/x.zip -d /tmp/xray
  install -m 0755 /tmp/xray/xray files/usr/bin/xray
  ls -l files/usr/bin/xray
fi

# ---------------------------------------------------------------- 4. config
# 21.02 里 DEVICE_* 符号位于 TARGET_MULTI_PROFILE 控制的 choice 中，
# 关掉 MULTI_PROFILE 会导致设备选择被忽略 -> 用多设备模式只勾选目标设备。
log "writing seed config"
cat > .seed.config <<'EOF'
# ---- target ----
CONFIG_TARGET_mediatek=y
CONFIG_TARGET_mediatek_mt7981=y
CONFIG_TARGET_MULTI_PROFILE=y
CONFIG_TARGET_ALL_PROFILES=n
CONFIG_TARGET_PER_DEVICE_ROOTFS=y

# ---- base ----
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-app-firewall=y
CONFIG_PACKAGE_luci-app-opkg=y
CONFIG_PACKAGE_dnsmasq=n
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_ipset=y
CONFIG_PACKAGE_iptables=y
CONFIG_PACKAGE_iptables-mod-tproxy=y
CONFIG_PACKAGE_iptables-mod-extra=y
CONFIG_PACKAGE_kmod-ipt-nat=y
CONFIG_PACKAGE_kmod-ipt-tproxy=y
CONFIG_PACKAGE_kmod-ipt-ipset=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_htop=y

# ---- ssr-plus ----
CONFIG_PACKAGE_luci-app-ssr-plus=y
CONFIG_PACKAGE_luci-i18n-ssr-plus-zh-cn=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-local=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-redir=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-check=y
CONFIG_PACKAGE_shadowsocks-libev-ss-local=y
CONFIG_PACKAGE_ipt2socks=y
CONFIG_PACKAGE_dns2socks=y
CONFIG_PACKAGE_microsocks=y
CONFIG_PACKAGE_pdnsd-alt=y
EOF

echo "CONFIG_TARGET_DEVICE_mediatek_mt7981_DEVICE_${PROFILE}=y" >> .seed.config
cp .seed.config .config
make defconfig >/dev/null

if ! grep -q "CONFIG_TARGET_DEVICE_mediatek_mt7981_DEVICE_${PROFILE}=y" .config; then
  log "first pass lost the device, retrying"
  echo "CONFIG_TARGET_DEVICE_mediatek_mt7981_DEVICE_${PROFILE}=y" >> .config
  make defconfig >/dev/null
fi

if ! grep -q "CONFIG_TARGET_DEVICE_mediatek_mt7981_DEVICE_${PROFILE}=y" .config; then
  echo "!! profile '$PROFILE' not selected, diagnostics below"
  grep -E '^CONFIG_TARGET_(mediatek|MULTI|ALL_|PER_DEVICE)' .config || true
  grep -E '^# CONFIG_TARGET_DEVICE' .config | head -5 || true
  grep -E '^define Device/' target/linux/mediatek/image/mt7981.mk
  exit 1
fi
log "device selected: $(grep "DEVICE_${PROFILE}" .config | head -1)"
log "ssr-plus: $(grep -c 'ssr-plus' .config) refs"

# ------------------------------------------------------------- 5. build
log "downloading sources"
make -j"$JOBS" download || log "WARN: some downloads failed, continuing"

log "building (this takes 1-3h)"
make -j"$JOBS" V=s

# ------------------------------------------------------------ 6. collect
log "collecting artifacts"
find bin/targets/mediatek/mt7981 -maxdepth 1 -type f \
  \( -name '*.bin' -o -name '*.manifest' -o -name 'profiles.json' \) \
  -exec cp -v {} "$OUT"/ \;

MANIFEST=$(ls "$OUT"/*.manifest 2>/dev/null | head -1 || true)
if [ -n "$MANIFEST" ]; then
  log "closed driver : $(grep -c 'mt_wifi' "$MANIFEST" || true) mt_wifi entries"
  log "ssr-plus      : $(grep -c 'ssr-plus' "$MANIFEST" || true) entries"
  cp "$MANIFEST" "$OUT/verify.txt"
  grep -E 'mt_wifi|xray|ssr' "$MANIFEST" >> "$OUT/verify.txt" || true
fi

( cd "$OUT" && md5sum * > MD5SUMS.txt 2>/dev/null || true )
ls -lh "$OUT"
log "done"
