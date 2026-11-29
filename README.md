# bondi — Speedify 併網關（NixOS VM，pve）

NixOS VM（ID 110）於 prod pve。雙上行（T-Mobile F5688W 有線＋手機 USB 繫繩）經 Speedify 客戶端
bond 入 `speedify0`；專埠段 `192.168.87.0/24` 由 pi-hole 供 DHCP/DNS；兼為 Tailscale 子網路由與
出口節點；noVNC 遠座；`system.autoUpgrade` 日新而可回。

```
網卡     VM 名    橋       用途
net0     ens18    vmbr0    治理 192.168.86.210/24（gw .86.1）
net1     ens19    vmbr9    段 192.168.87.1/24（enp4s0 專埠）
net2     ens20    vmbr101  TMO 上行（eno1，F5688W LAN，DHCP 僅取址）
usb      usb*/enx* —        手機繫繩（qm --usb0 直通，DHCP 僅取址）
```

## 建置與部署

```bash
# 建映像（任一有 nix 之機）
nix build .#qcow2 -o result
# pve 上匯入
qm importdisk 110 result/nixos.qcow2 local-lvm
qm set 110 --virtio0 local-lvm:vm-110-disk-0 --boot order=virtio0
qm start 110
```

## 機密（皆不入 git，居 /var/lib/bondi/）

| 檔 | 用途 | 首設 |
|---|---|---|
| `pihole.env` | pi-hole 網頁口令（FTLCONF_webserver_api_password=…） | 已置預設，宜改 |
| `vnc-password` | noVNC 之 VNC 口令（明文，root 600） | 已置預設，宜改 |
| `ts-authkey` | Tailscale 授權鑰（preauthorized） | 運行時寫入 |

改口令後：`systemctl restart bondi-vnc-passwd bondi-xvnc`（VNC）、
`virtualisation-oci-containers-pihole` 重啟（pi-hole）。

## 常用

```bash
speedify_cli state; speedify_cli show adapters; speedify_cli stats 3
speedify_cli adapters priority <id> backup        # 手機僅作備援
tailscale status
nixos-rebuild switch --flake github:gwyntel/speedify-vm   # 手動更新
nixos-rebuild switch --rollback                            # 回前一版
```

## 段之退路

speedify 未連時，段流依預設路由經 ens18 偽裝出主局域網（分段不失聯）。

## Exit-node WAN adapter (second tailscale)

A second `tailscaled` runs inside network namespace `tsx`, bound to an exit node
(`tsExitNode` in hosts/bondi.nix, default pixel-8a). Its veth peer `veth-wan`
lives in the host namespace and is presented to Speedify as an ordinary WAN
adapter, so Speedify can bond "exit-node tunnel" alongside the physical links.

Moving parts, all in hosts/bondi.nix:

- `bondi-tsx-netns` — recreates netns + veth each start; MTU 1280 (must match the
  tunnel, else Speedify's transport dies); marks packets arriving from the
  namespace with 0x1337 and routes them via the main table so Speedify's
  default-route capture cannot swallow the tunnel's own underlay traffic.
- `tailscaled-x` — second daemon, `--socket=/run/tailscale-x/tailscaled.sock`,
  state in /var/lib/tailscale-x, netns `tsx`.
- `bondi-tsx-up` — joins the tailnet as `bondi-x` with `--exit-node=<tsExitNode>`,
  `--accept-dns=false` (the namespace shares /etc with the host) and
  `--netfilter-mode=off` (its firewall drops forwarded traffic).
- `bondi-tsx-nat` — masquerades 10.99.0.0/30 onto `tailscale-x` inside the ns.
- `/var/lib/bondi/ts-authkey-x` — preauthorized key for `bondi-x` (not in git).

Verification: `curl --interface veth-wan https://ifconfig.me` must return the
exit node's egress address, not the household WAN address.

## Phone USB tether

The Pixel passes through to VM 110 with `qm set 110 --usb0 host=18d1:4eeb` (vendor:product).
It appears as a `cdc_ncm` interface (`ens27u1`), matched declaratively by driver in
`40-tether`, and takes a routable DHCP lease with `RouteMetric = 2048` so it never
steals the default route but still exposes a gateway — without one Speedify marks an
adapter `Ignored` instead of bonding it. Bound traffic check:
`curl --interface ens27u1 https://ifconfig.me` must return the phone's cellular address.

## WAN policy

The household LAN (192.168.86.0/24, `ens18`) is management only and must never be a
bonded upstream. It is excluded in Speedify with
`speedify_cli adapter priority ens18 never`, and its default route carries metric 1000
so the dedicated T-Mobile port (`ens20`, vmbr101, pve `eno1`, metric 100) wins whenever
it has a lease. Bonded WANs are therefore: `ens20` (T-Mobile gateway), `ens27u1`
(phone USB tether), and `veth-wan` (exit-node tunnel).
