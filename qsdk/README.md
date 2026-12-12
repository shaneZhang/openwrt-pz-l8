# PZ-L8 REV02 的 QSDK 板级移植

此目录为独立实验工程。GitHub Actions 的 AP 和路由版使用 OpenWrt 6.18 内核与 ath11k，均不含 QSDK 二进制。

在仓库根目录准备 Bash、Git、Perl、unzip、squashfs-tools 后运行以下命令。第二个参数必须是尚不存在的目录。

```sh
bash qsdk/prepare.sh '501.12移动原版固件硬件版本REV02.zip' qsdk-rev02
bash tests/qsdk-rev02.sh qsdk-rev02
```

脚本只接受已校验的 501.12 镜像。它下载 CodeLinaro 的 QSDK 11.4.0.6.r2 公开代码，在本地提取 MP02.1、MP02.2 设备树、无线和蓝牙卷及 NSS 固件。请勿将生成目录提交或发布。校准数据在启动时从本机 ART 读取，不能跨机器复制。

测试覆盖板型识别、模拟 ART 两段各 128 KiB 的读取及 FIT 配置名称。原厂使用 Linux 4.4.60。公开源码尚缺配套的厂商内核、WLAN 和其他专有 feeds，NSS 固件与驱动版本的兼容性未经真机验证。此目录无法独立生成可刷固件。不要将原厂 DTB 或内核模块放入 6.18 镜像。后续应先用串口和内存启动验证有线、无线、NSS 计数、内存余量及 UBI 映射，再考虑写入闪存。
