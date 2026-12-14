# WR30U 闭源驱动 + ssr-plus 固件

小米 WR30U（MT7981B / MT7976）定制固件：**MTK 闭源无线驱动 + luci-app-ssr-plus**。

## 构成

| 部分 | 来源 | 说明 |
|---|---|---|
| 底座 | `hanwckf/immortalwrt-mt798x` @ `openwrt-21.02` | MTK SDK 闭源驱动 `mt_wifi`，opkg + iptables，ssr-plus 原生兼容 |
| ssr-plus | `fw876/helloworld` @ `3c70798`（2023-12） | 纯 C 实现，避开新版 xray 需要 Go 1.24 的问题 |
| xray | 官方 release `v25.1.1` arm64-v8a | 直接放进 `files/usr/bin/xray`，不参与编译 |
| 分区 | `xiaomi_mi-router-wr30u-112m` | 与本机现有 U-Boot / 112M UBI 布局一致，可 sysupgrade 直达 |

## 编译

```bash
chmod +x build.sh
PROFILE=xiaomi_mi-router-wr30u-112m JOBS=4 ./build.sh
```

产物在本目录 `out/`。

## 为什么不用 256M 分区

这台机器的 SPI-NAND 实测为 **128 MiB（ESMT，0x08000000）**，`mtd0` 大小 134217728 字节，内核日志报 `ESMT SPI NAND was found / 128 MiB`。写 249.75MB 的 ubi 会访问不存在的地址。

## 刷写

现有固件同为 112M UBI 布局，可直接 sysupgrade：

```bash
scp openwrt-*-sysupgrade.bin root@192.168.30.1:/tmp/
ssh root@192.168.30.1 'sysupgrade -n /tmp/openwrt-*-sysupgrade.bin'
```

确认新版可用后再迁移配置，不要一步 `-n` 抹掉现有配置而未备份。
