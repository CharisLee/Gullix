# 自建 Gullix 灯塔部署手册

本手册适用于 Gullix **26.2** 灯塔安装包。你可以在自己的 Linux 服务器上搭建一座灯塔，加入 Gullix 公共灯塔池，或通过地址和公钥手动配置给自己的设备。

## 1. 选择部署模式

灯塔帮助设备按公钥发现对方，协调 UDP 打洞。设备可以直连时，业务数据在两台设备之间传输。需要中继时，两台设备须已直接连接到同一座支持中继的灯塔，由该灯塔转发流量。设备间的信任仍由连接双方确认。

- **公共灯塔**使用 `--community`。灯塔通过公网 UDP 地址验证后进入待审核状态。管理员审核通过后，灯塔在下次成功登记时加入公共目录并参与跨灯塔发现。
- **手动配置**使用 `--community --private`。在客户端填写灯塔地址和公钥，可在局域网内使用，也可通过可达的公网地址使用。

公开登记由灯塔身份签名完成，部署者可直接使用安装包。`--private` 控制公共目录收录。若设备有固定来源地址，可以通过云安全组或主机防火墙限制允许访问灯塔 UDP 端口的来源。

## 2. 准备服务器和网络

- 使用运行 **systemd** 的 64 位 Linux 服务器，准备 Python 3、`curl`、`tar`、`sha256sum` 和 `sudo` 权限。灯塔的身份和配置由本机文件保存。
- 执行 `uname -m`。`x86_64` 对应 **amd64**，`aarch64` 对应 **arm64**。当前灯塔安装包发布这两种架构。
- 公共模式需要一个可从外网到达的 **公网 IPv4、IPv6 或域名**。有域名时，将 A 或 AAAA 记录指向服务器，使用仅 DNS 解析。家中有公网地址的服务器可通过路由器做 UDP 端口映射。如果运营商使用 CGNAT，公共部署通常需要可入站的 IPv6 或带公网 IP 的云服务器。
- 在云安全组、主机防火墙及涉及的路由器开放 **入站 UDP 5504**。登记还需允许部署服务器向目录发起 **出站 HTTPS（TCP 443）**。灯塔之间使用 UDP 通信。把本机 gRPC 控制端口 `127.0.0.1:9054` 保持在回环地址。
- 保持系统时间与 NTP 同步。登记时目录会验证灯塔签名及时间，允许的时间偏差约为 60 秒。

在 Debian 或 Ubuntu 上，可用以下命令补齐安装工具。已有工具可直接进入下载步骤。

```sh
sudo apt-get update
sudo apt-get install -y ca-certificates curl python3 tar
```

若主机正在使用 UFW，以下命令放行 UDP 5504。也要在云厂商控制台配置对应的入站安全组规则。端口有映射时，请分别放行外部端口和主机实际监听端口。

```sh
sudo ufw allow 5504/udp
sudo ufw status verbose
```

部署前请核对服务器的公网带宽与出站计费。转发流量越多，占用的出口带宽和月流量越多。随包 systemd 单元为灯塔服务设置了 **384 MiB 内存上限**，选机时还需为系统和其他服务留有余量。

## 3. 下载并校验安装包

从 Gullix 26.2 的 GitHub Releases 下载与服务器架构匹配的灯塔包和对应的 `.sha256` 校验文件。64 位 ARM 服务器将第一行改成 `arch=arm64`。

```sh
arch=amd64
bundle="Gullix-Lighthouse-26.2-linux-$arch"
base="https://github.com/Gullix-Development-Team/Gullix/releases/download/v26.2"
work_dir=$(mktemp -d) && cd "$work_dir" &&
  curl -fLO "$base/$bundle.tar.gz" &&
  curl -fLO "$base/$bundle.tar.gz.sha256" &&
  sha256sum -c "$bundle.tar.gz.sha256"
```

确认输出为 `OK` 后，在同一终端解压，并留在解压出来的目录执行下一步。若校验失败，请重新下载并复核架构及文件名。

```sh
tar -xzf "$bundle.tar.gz"
cd "$bundle"
```

## 4. 安装并启动灯塔

### 申请加入公共灯塔池

把示例域名替换为你的公网域名或 IP，把名称改为容易辨认的名称。地址填写 `主机:UDP端口`，IPv6 格式为 `[2001:db8::10]:5504`，其中 IPv6 也是示例地址。

```sh
sudo sh ./install.sh --community \
  --name '我的 Gullix 灯塔' \
  --address 'lighthouse.example.com:5504'
```

脚本默认按 `--address` 的端口监听。若路由器把公网 UDP 5504 映射到服务器的 UDP 35004，保留 `--address 'lighthouse.example.com:5504'`，附加 `--listen-port 35004`，并在主机放行 UDP 35004。

### 仅通过地址和公钥使用

使用 `--private`。把示例地址换成客户端实际能访问的服务器地址。设备都在同一局域网时，这里可填服务器的局域网地址。

```sh
sudo sh ./install.sh --community --private \
  --name '我的 Gullix 灯塔' \
  --address '192.168.1.10:5504'
```

安装器会自动创建独立的 `gullix-lighthouse` 服务账户、生成灯塔身份并启用 systemd 开机启动。记下安装器输出的 **Name**（名称）、**Address**（UDP 地址）和 **Public key**（64 个十六进制字符）。保存这些信息供客户端配置，私钥留在服务器上。

## 5. 检查运行状态并申请入池

```sh
sudo systemctl status gullix-lighthouse --no-pager
sudo systemctl is-enabled gullix-lighthouse
sudo journalctl -u gullix-lighthouse -n 80 --no-pager
sudo ss -lunp 'sport = :5504'
timedatectl status
```

确认服务显示 `active (running)`、开机启动为 `enabled`，并在预期的 UDP 端口监听。若指定了 `--listen-port`，将上面的 `5504` 换成该端口。手动配置模式可直接用客户端验证地址和灯塔公钥。

### 提交审核申请

公共模式会自动提交灯塔登记。目录通过公网 UDP 上的 QUIC 握手验证地址和公钥，通过后显示「待审核」（HTTP 202）。

安装完成后，点击 [admin@2t2t.top](mailto:admin@2t2t.top) 发邮件，或直接联系 Gullix 管理员。邮件主题可用「Gullix 灯塔入池申请」，正文填入安装器输出的名称、地址和公钥。

- **灯塔名称（Name）**
- **公网 UDP 地址（Address）**，包含端口
- **灯塔公钥（Public key）**，共 64 位十六进制字符

请将私钥和配置文件留在服务器上。等待期间保持灯塔运行和公网 UDP 端口开放。管理员在控制台审核通过后，灯塔会在下一次成功签入时加入公共中继池。

### 确认已入池

当 `journalctl` 显示 **「自建灯塔已接入公共灯塔池」**，到[公开灯塔池](https://2t2t.top/lighthouse-pool.html)的「社区自建灯塔」中按公钥核对节点。

```sh
curl -fsS 'https://2t2t.top/api/lighthouses?paged=1' | python3 -m json.tool
```

查看 `lighthouses` 中的 `publicKey` 和 `community`。客户端使用 `address` 中通过探测的公网 IP。若安装时把 `--address` 配置为自己的域名和 UDP 端口，且该域名解析到正在运行的灯塔，官网会在验证 DNS 解析结果和该端口上的灯塔公钥后，自动在公开列表显示 `displayAddress`（域名和端口）。无需管理员手动填写展示域名；仅填写域名但 DNS 未指向该灯塔，或公钥探测失败时，不会以该域名展示。客户端仍使用 `address` 连接。后续签名登记会刷新验证结果；改用 IP 登记后则恢复显示探测到的 IP。若响应含有非空的 `nextCursor`，将它附加到同一 URL 的 `&after=` 参数，再检查下一页。登记会持续刷新，连续约两分钟没有有效登记时，节点会从公共目录移出，恢复可达后自动重试。

## 6. 在客户端连接并测试

1. **Windows 26.2。**打开「设置 → 自动寻址 → 选择灯塔」，选择「自定义灯塔」，填安装灯塔时记下的名称、UDP 地址和灯塔公钥，然后保存。客户端校验身份并登记后显示「发现服务可用」。切回「自动灯塔」可由客户端根据实测网络状况选择公共池中的节点。
2. **TUI 26.2。**在「设备 → 灯塔」按 `a`，填写同一组资料，也可通过命令面板执行 `:lighthouse <地址> <灯塔公钥> <名称>`。名称有空格时用引号包起来。TUI 的手动灯塔入口用于验证身份和发现。
3. **先验证同一座灯塔。**让两台客户端连接这座自建灯塔。复制各自的**设备公钥**并互相授权。在 Windows「添加设备」可选「仅授权，等待对方」，随后从一端选择「通过公钥发现」并发起连接。这里输入对方设备公钥。若验证跨网络连接，让两台设备分别使用不同的网络。
4. **再验证跨灯塔发现。**公开入池后，可以让一端使用你的灯塔，另一端使用公共池的另一座灯塔，再以对方设备公钥尝试发现。跨灯塔协作负责交换发现所需的端点并协调直连。若打洞失败，中继需要两端存在共同可用的中继灯塔。

安装器输出的公钥用于识别灯塔，客户端显示的设备公钥用于识别对端设备。`GX1-...` 激活 Key 用于账户设备绑定。若选择「通过地址」直接连接另一台设备，填写对方设备的 UDP 地址和端口。设备通常监听 `5502`，具体以对方配置和路由器映射为准。

## 7. 中继限速和设备公钥豁免

自建灯塔以发起中继的**设备公钥**为单位限速。普通设备在同一座灯塔发起的并行中继共享 **10 MiB/s**，其中包含双向流量。官网账户的中继额度由官方中继执行，自建灯塔使用部署服务器自己的流量预算。

如要为自己的设备在本灯塔上解除这个速率限制，从其客户端复制 Ed25519 设备公钥（64 个十六进制字符），然后用部署命令加 `--owner-key`。重复此参数可以配置多台设备，最多 16 个。

```sh
sudo sh ./install.sh --community \
  --name '我的 Gullix 灯塔' \
  --address 'lighthouse.example.com:5504' \
  --owner-key '替换为你的设备公钥'
```

灯塔会校验请求方持有对应私钥。该参数只控制这座灯塔的中继速率，设备之间仍按原有方式授权。每次传入 `--owner-key` 时应提供完整名单，脚本会替换原名单。省略该参数会保留原名单，使用 `--clear-owner-keys` 可清空。更新时带上原来的 `--private` 或 `--listen-port` 等模式和端口参数。

### 在网页上管理豁免

使用支持网页管理的灯塔包后，在个人控制台打开「我的灯塔」，输入灯塔公钥并生成绑定码。在服务器上重新执行原安装命令，加上 `--bind`，然后在终端提示中粘贴绑定码。绑定码有效期为 10 分钟。手动配置的灯塔也可以绑定，执行时保留 `--private`。服务器需要能通过出站 HTTPS 访问管理网站。

首次绑定会导入现有 `--owner-key` 名单。之后在「我的灯塔」里选择已绑定设备或录入设备公钥，保存中继豁免策略。灯塔确认应用后，网页显示「已生效」。灯塔离线时会继续使用上次保存的版本，重新上线后应用待同步的版本。运行中的中继会话也会应用更新。

## 8. 备份、升级与停用

26.2 包含设备认证和权限控制方面的安全更新。互通设备、网络核心与自建灯塔应协调升级；升级后检查设备的 TUN 和服务转发权限，并按需重新授权。

身份和运行配置存放在 `/var/lib/gullix-lighthouse`，主配置位于该目录的 `config/core.ini`。程序位于 `/opt/gullix-lighthouse/current`。由于备份包含灯塔私钥，建议以仅 root 可读的权限存放，并通过受保护的存储保留一份副本。

```sh
sudo sh -c 'umask 077; tar -C /var/lib -czf "/root/gullix-lighthouse-$(date +%Y%m%d-%H%M%S).tar.gz" gullix-lighthouse'
```

升级时，下载并校验新版本的同架构安装包，在新的解压目录重新执行原部署命令。保留原数据目录和模式，安装器会切换程序版本、保留身份并重启服务。升级后用第 5 节的命令确认监听、登记和公钥，再用客户端复测。

迁移到另一台服务器时，先保存身份目录并停用旧实例。在新服务器恢复同一份数据目录，确认目录和配置由 `gullix-lighthouse` 服务账户读取，再按新公网地址运行安装器。相同公钥只运行一份实例。旧地址变化时同步更新 DNS 和客户端配置。临时停止服务可执行 `sudo systemctl stop gullix-lighthouse`，长期停用可执行 `sudo systemctl disable --now gullix-lighthouse`。

## 9. 常见故障

| 现象 | 检查与处理 |
| --- | --- |
| 安装提示缺少工具，或出现 `Exec format error` | 确认服务器使用 systemd，检查 `python3`、`systemctl` 和 `uname -m`，下载对应架构的灯塔包。 |
| 服务启动失败或不断重启 | 查看 `sudo journalctl -u gullix-lighthouse -n 100 --no-pager`。检查 UDP 端口是否已被占用以及配置文件是否可读。 |
| HTTP 401 | 检查系统时间同步、目录网址和签名身份。默认目录根地址为 `https://2t2t.top`。 |
| HTTP 202 | 灯塔已登记，等待管理员审核。将灯塔名称、公网 UDP 地址和灯塔公钥发送至 **admin@2t2t.top**。 |
| HTTP 403 | 此灯塔公钥已被暂停或移出公共目录。联系目录管理员确认收录状态。 |
| HTTP 409 | 公钥或地址可能与另一座灯塔冲突，也可能是同一登记已处理。确认当前仅运行一份同身份实例，并留意下一次登记结果。 |
| HTTP 422 | 目录无法验证公网 UDP 地址或公钥。确认 DNS 指向部署主机，核对云安全组、主机防火墙、UDP 端口映射和监听端口。用另一个网络上的客户端尝试连接。 |
| HTTP 429、503 或 HTTPS 连接失败 | 确认服务器可出站访问公共目录并能解析域名。登记过载时等候自动重试。 |
| 灯塔显示可用，连接被拒绝 | 核对两台设备的公钥授权以及对方是否在线。若日志出现 `0x190` 或「未授权的公钥」，请在接收端授予发起设备公钥的访问权限，再重试。 |
| 已发现设备，连接超时 | 检查两台设备的网络和 UDP 可达性。跨灯塔时，先改用同一座可用灯塔找出是发现还是数据链路的问题。 |

排查时可以提供已脱敏的日志、灯塔公钥以及 UDP 监听端口。把 `core.ini`、身份备份和本地控制密钥保存在受保护的位置。

## 10. 从核心源码构建部署包

持有核心源码时，可在核心模块目录用 Go 1.27 交叉构建。从 Linux shell 执行下列命令，ARM64 环境将 `arch` 设为 `arm64`。

```sh
arch=amd64
CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath -o gullix-core .
CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath -o gullix-init ./cmd/init
```

将构建出的 `gullix-core`、`gullix-init` 和 `deploy/lighthouse/` 下的 `install.sh`、`gullix-lighthouse.service` 放到同一部署目录。社区自建使用安装器的 `--community` 入口。已使用管理员签发成员凭据的灯塔应继续按其受管流程升级。
