#!/usr/bin/env bash
# =============================================================================
# Xiaomi WR30U (MT7981B) firmware: MTK closed-source Wi-Fi driver + ssr-plus
#
#  base    : hanwckf/immortalwrt-mt798x  (branch openwrt-21.02)
#            -> MTK SDK closed driver (mt_wifi/mtwifi-cfg), opkg + iptables
#  config  : seeded from the repo's own defconfig/mt7981-ax3000.config
#            (the vendor-validated set of closed-wifi switches), trimmed down
#            to the WR30U 112M device only, then ssr-plus packages layered on
#  ssr-plus: fw876/helloworld, pinned to a 2023-12 commit (21.02 compatible)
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
BASE_DEFCONFIG="defconfig/mt7981-ax3000.config"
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

# ---------------------------------------------------------------- 3. config
log "seed from $BASE_DEFCONFIG (official closed-wifi settings)"
if [ ! -f "$BASE_DEFCONFIG" ]; then
  echo "!! $BASE_DEFCONFIG not found"
  ls defconfig || true
  exit 1
fi

grep -v -E '^CONFIG_TARGET_DEVICE(_PACKAGES)?_mediatek_mt7981_DEVICE_' "$BASE_DEFCONFIG" > .seed.config

cat >> .seed.config <<'EOF'

# ---- only this device ----
CONFIG_TARGET_DEVICE_mediatek_mt7981_DEVICE_xiaomi_mi-router-wr30u-112m=y
CONFIG_TARGET_DEVICE_PACKAGES_mediatek_mt7981_DEVICE_xiaomi_mi-router-wr30u-112m=""

# ---- luci base ----
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-app-firewall=y
CONFIG_PACKAGE_luci-app-opkg=y
CONFIG_PACKAGE_dnsmasq=n
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_ca-certificates=y
CONFIG_PACKAGE_openssh-sftp-server=y

# ---- ssr-plus (helloworld) ----
CONFIG_PACKAGE_luci-app-ssr-plus=y
CONFIG_PACKAGE_luci-i18n-ssr-plus-zh-cn=y
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_Xray=y
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_ShadowsocksR_Libev_Client=y
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_Shadowsocks_NONE_Client=y
CONFIG_PACKAGE_xray-core=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-local=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-redir=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-check=y
CONFIG_PACKAGE_ipset=y
CONFIG_PACKAGE_iptables-mod-tproxy=y
CONFIG_PACKAGE_iptables-mod-extra=y
CONFIG_PACKAGE_kmod-ipt-tproxy=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_ipt2socks=y
CONFIG_PACKAGE_dns2socks=y
CONFIG_PACKAGE_microsocks=y
CONFIG_PACKAGE_pdnsd-alt=y
EOF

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
  exit 1
fi
log "device selected: $(grep "DEVICE_${PROFILE}=y" .config | head -1)"

# --------------------------- 4. hard check: closed driver + ssr must be in config
MISSING=0
for sym in \
  CONFIG_PACKAGE_kmod-mt_wifi \
  CONFIG_MTK_WIFI_DRIVER \
  CONFIG_MTK_FIRST_IF_MT7981 \
  CONFIG_MTK_CHIP_MT7981 \
  CONFIG_PACKAGE_kmod-warp \
  CONFIG_PACKAGE_kmod-conninfra \
  CONFIG_PACKAGE_mtwifi-cfg \
  CONFIG_PACKAGE_luci-app-mtwifi-cfg \
  CONFIG_PACKAGE_luci-app-ssr-plus \
  CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_Xray \
  CONFIG_PACKAGE_xray-core ; do
  if ! grep -q "^${sym}=y" .config; then
    echo "!! MISSING in .config : $sym"
    MISSING=1
  fi
done
if [ "$MISSING" = "1" ]; then
  echo "---- MTK/WiFi symbols currently present ----"
  grep -E '^CONFIG_(PACKAGE_kmod-mt|PACKAGE_kmod-war|PACKAGE_kmod-conn|MTK_FIRST|MTK_SECOND|MTK_CHIP|PACKAGE_mtwifi|MTK_MT_WIFI)' .config || true
  exit 1
fi
log "closed driver + ssr-plus selection OK"
log "wifi symbol snapshot: $(grep -cE '^CONFIG_MTK_' .config) MTK_* options"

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
if [ -z "$MANIFEST" ]; then
  echo "!! no manifest produced"
  exit 1
fi

{
  echo "==== closed driver / proxy packages in image ===="
  grep -E 'mt_wifi|mtwifi|conninfra|warp|wifi-dats|hostapd|mt76|ssr|xray|ipt2socks|dns2socks|tproxy|dnsmasq' "$MANIFEST" || true
  echo "==== counts ===="
  echo "total packages : $(wc -l < "$MANIFEST")"
  echo "mt_wifi        : $(grep -c 'mt_wifi' "$MANIFEST" || true)"
  echo "ssr-plus       : $(grep -c 'ssr-plus' "$MANIFEST" || true)"
} > "$OUT/verify.txt"
cat "$OUT/verify.txt"

if ! grep -q 'kmod-mt_wifi' "$MANIFEST"; then
  echo "!! kmod-mt_wifi NOT in image manifest -- refusing to publish"
  exit 1
fi
if ! grep -q 'luci-app-ssr-plus' "$MANIFEST"; then
  echo "!! luci-app-ssr-plus NOT in image manifest -- refusing to publish"
  exit 1
fi

( cd "$OUT" && md5sum * > MD5SUMS.txt 2>/dev/null || true )
ls -lh "$OUT"
log "done"
