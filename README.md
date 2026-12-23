# bondi — Speedify 併網關（NixOS VM，pve）

NixOS VM（ID 110）於 prod pve。雙上行（T-Mobile F5688W 有線＋手機 USB 繫繩）經 Speedify 客戶端
bond 入 `connectify0`；專埠段 `192.168.87.0/24` 由 pi-hole 供 DHCP/DNS；兼為 Tailscale 子網路由與
出口節點；noVNC 遠座；`system.autoUpgrade` 日新而可回。

```
網卡     VM 名    橋       pve 埠   用途
net0     ens18    vmbr0    enp5s0   治理 192.168.86.210/24（gw .86.1）— 不為上行
net1     ens19    vmbr9    enp4s0   段 192.168.87.1/24 + fd00:87::1/64
net2     ens20    vmbr101  enp3s0   TMO 上行（F5688W LAN，metric 100）
net3     ens21    vmbr102  eno1     備用上行（metric 200；未接線則自默）
usb0     ens27u1  —        —        手機繫繩（driver 匹配，metric 2048）
```

隧道介面實名 **`connectify0`**（非 `speedify0`）。bond 池 = `ens20` + `ens27u1`。

## 對外之徑（惟 tailnet）

```
https://bondi.nebulosa-bass.ts.net/admin/login      pi-hole（根徑）
https://bondi.nebulosa-bass.ts.net/novnc/vnc.html  noVNC（/novnc 掛徑）
https://bondi.nebulosa-bass.ts.net:8443/vnc.html   noVNC（別埠之根）
```

`tailscale serve` 會剝去所掛之前綴，故 pi-hole 掛於根（其網頁本在 `/admin`），noVNC 另占 8443。
websockify 只聽迴圈；tailnet 之外不可達。

## 建置與部署

```bash
nix build .#qcow2 -o result                     # 任一有 nix 之機（映像須在有 /dev/kvm 或可交叉建之處）
qm importdisk 110 result/nixos.qcow2 local-lvm
qm set 110 --virtio0 local-lvm:vm-110-disk-0 --boot order=virtio0
qm start 110
```

日常改動（flake 即規格）：

```bash
git commit -am "…" && git push
ssh root@192.168.86.210 'cd /tmp/svm && git pull && nixos-rebuild switch --flake .'
```

不可用 `github:` 參照重建：store 內之 flake 唯讀，會報
`cannot write modified lock file`。故以可寫之 clone（`/tmp/svm`）為之。

## 機密（皆不入 git，居 /var/lib/bondi/）

| 檔 | 用途 | 首設 |
|---|---|---|
| `pihole.env` | pi-hole 網頁口令（FTLCONF_webserver_api_password=…） | 已置預設，宜改 |
| `vnc-password` | noVNC 之 VNC 口令（明文，root 600） | 已置預設，宜改 |
| `ts-authkey` | Tailscale 授權鑰（preauthorized） | 運行時寫入 |

改口令後：`systemctl restart bondi-xvnc`（VNC）、`systemctl restart podman-pihole`（pi-hole）。

## 常用

```bash
speedify_cli state; speedify_cli stats 3
speedify_cli adapter priority <ifname> always|secondary|backup|never
tailscale status; tailscale serve status
nixos-rebuild switch --flake .        # 見上：於 /tmp/svm 內
nixos-rebuild switch --rollback       # 回前一版
```

`adapter priority` 取介面**名**，非數字 id；介面狀態無列表動作，惟日誌可稽：
`/var/log/speedify/speedify_*.log_0` 內 `Net[<if>` 為分類、`Added connection` 為成鏈、
`set_failing` 為死路。

## DNS 與 DHCP

- 上游：Quad9 **ECS 濾**（`9.9.9.11`, `149.112.112.11`），惟 v4——本機無 v6 出網。
- 段之 DHCP 池 `192.168.87.100–200`，閘與 DNS 皆 `192.168.87.1`；v6 授 `fd00:87::1`（本地）。
- 條件轉發尾網名：`server=/nebulosa-bass.ts.net/100.100.100.100`（MagicDNS 不可作主上游）。
- DHCP 只司於段：`no-dhcp-interface=ens18`、`=ens20`（否則宿網之求亦至）。

## 繞行（速網之例，非 DNS）

凡域名不宜經隧道者，以速網自帶之繞行除之，**非以 pi-hole**；pi-hole 之白名單只改阻擋，其流仍入隧道。

```bash
speedify_cli show streamingbypass                              # 服務名（內建，速網自維其域）
speedify_cli streamingbypass service "Wells Fargo" on          # 註：非 "service enable <名>"（無效）
speedify_cli streamingbypass domains add example.com '*.example.com'
```

今策（`bondi-speedify-bypass` 每次開機重立）：

- 金融：Wells Fargo、Robinhood、Capital One、Intuit（內建服務）；Alliant 與 El Dorado
  無內建，故手加其域（`alliantcreditunion.org/.com`、`alliantcu.org`、`eldoradosavings.com`、
  `eldoradosavingsbank.com`），並及 `wf.com`、`wellsfargoadvisors.com`、`capitaloneshopping.com` 等。
- 政府：`gov`、`*.gov`（聯邦與州皆在其中，含 `ca.gov`）、`usps.com`。
- 串流：內建諸家盡啟（Netflix、HBO、Hulu、Peacock、Showtime、Tubi、FuboTV、Paramount Plus、
  Disney+、Apple TV、Amazon 等），**YouTube 與 Youtube TV 除外**；另手加 Spotify、Twitch、
  Crunchyroll、Starz、Discovery+、Pluto、Sling、Philo、Tidal、Pandora、primevideo、max。
  YouTube 今以自訂域繞行：`youtube.com`、`googlevideo.com`、`ytimg.com`、`ggpht.com`、
  `youtu.be`、`youtube-nocookie.com`、`youtube.googleapis.com`、`youtubei.googleapis.com`、
  `yt3.googleusercontent.com`；內建 YouTube 服務旗雖同啟，其旗不生本地規則，故不恃之。
  Youtube TV 仍停。
- 啟服務則其域盡入 `domains`（今 360 條），此為常，非重複。

## 尾網名問

pi-hole 以 MagicDNS 答尾網名，不以之為主上游（其於外名返 NODATA，誤置之則外名俱廢）：

```
server=/nebulosa-bass.ts.net/100.100.100.100   全名
server=//100.100.100.100                        短名（honcho、agent 等）
```

段之客可達尾網：`-i ens19 -o tailscale0 accept` 及 `-s 192.168.87.0/24 -o tailscale0 MASQUERADE`
（故尾網所見者為 bondi 之址，非客之址）。

## 宿網達尾網（無 tailscale 之客）

bondi 亦可為宿網之門，使無 tailscale 之機得達 `100.64.0.0/10`：

```bash
# bondi：宿網之流偽裝於 tailscale0（尾網不識 192.168.86.0/24）
iptables -t nat -A POSTROUTING -s 192.168.86.0/24 -o tailscale0 -j MASQUERADE
# 客機（macOS）：以 bondi 為 100.64.0.0/10 之閘
sudo route -n add -net 100.64.0.0/10 192.168.86.210
```

客之 DNS 若指 192.168.86.210，兼得尾網之名。已驗：自 pve `vmbr0` 之暫用 netns
（192.168.86.240，閘為 bondi）ping 100.91.249.128 與 100.121.214.107 皆 2/2，
`getent hosts honcho` 得 100.91.249.128。

註：本機防火牆為 iptables，`-P FORWARD ACCEPT`；`extraForwardRules` 之作（nft 語法）
並未生效，勿以之改轉發。許 LAN 通行者乃 `ts-forward` 之 `-o tailscale0 -j ACCEPT`。

## IPv6 之策

Speedify 客戶端不載 v6（其日誌自云 `IPv6 is not enabled`）。故 v6 **止於本地**：
上行皆 `IPv6AcceptRA=false`、無 v6 預設路由、無 NAT66、上游惟 v4；段之 ULA 僅供本地
v6 DNS。不以他路繞行隧道。

## WAN policy

The household LAN (192.168.86.0/24, `ens18`) is management only and must never be a
bonded upstream. It is excluded in Speedify with
`speedify_cli adapter priority ens18 never`, and its default route carries metric 1000
so the dedicated T-Mobile port (`ens20`, vmbr101, pve `enp3s0`, metric 100) wins whenever
it has a lease. Bonded WANs are therefore `ens20` (T-Mobile gateway) and `ens27u1`
(phone USB tether); `ens21` (vmbr102, pve `eno1`, metric 200) stands ready and bonds
automatically once a cable gives it a gateway.

## Phone USB tether

The Pixel passes through to VM 110 with `qm set 110 --usb0 host=18d1:4eeb` (vendor:product).
It appears as a `cdc_ncm` interface (`ens27u1`), matched declaratively by driver in
`40-tether`, and takes a routable DHCP lease with `RouteMetric = 2048` so it never
steals the default route but still exposes a gateway — without one Speedify marks an
adapter `Ignored` instead of bonding it. Bound traffic check:
`curl --interface ens27u1 https://ifconfig.me` must return the phone's cellular address.

## 段之退路

speedify 未連時，段流依預設路由經 ens18 偽裝出主局域網（分段不失聯）。

## 驗收（每次改動皆重證）

```bash
# 1) 併網以計數為憑，非以 state
for i in ens20 ens27u1 ens18; do echo "$i $(cat /sys/class/net/$i/statistics/tx_bytes)"; done
curl -s -o /dev/null 'https://speed.cloudflare.com/__down?bytes=20000000'
#   下載前後各取一次；bond 之兩路皆須有非微之增量，ens18 不得過數百位元組

# 2) 段之客（於 pve 建暫用 netns，測畢即拆）
ip link add tsprobe0 type veth peer name tsprobe1; ip link set tsprobe1 master vmbr9 up
ip netns add probe; ip link set tsprobe0 netns probe
ip -n probe addr add 192.168.87.240/24 dev tsprobe0; ip -n probe link set tsprobe0 up
ip -n probe route add default via 192.168.87.1
ip netns exec probe curl -s -4 https://ifconfig.me     # 出於隧道
ip netns exec probe getent hosts honcho.nebulosa-bass.ts.net
ip netns del probe; ip link del tsprobe1

# 3) 三段服務
curl -s -o /dev/null -w '%{http_code}\n' https://bondi.nebulosa-bass.ts.net/admin/login
curl -s -o /dev/null -w '%{http_code}\n' https://bondi.nebulosa-bass.ts.net:8443/vnc.html
dig +short @127.0.0.1 doubleclick.net        # 0.0.0.0
```

拔一路則失包不逾二；無人值守重啟後須復至 `CONNECTED` 而 DHCP、DNS、noVNC 俱在。

## 已棄

曾以 Tailscale 出口節點為額外 WAN（netns + 第二 tailscaled + veth）：可通惟僅為備，
20 MB 之傳中僅載 2.5 KB，且隧道一斷則互鎖。2026-11-29 盡除之。
