# bondi：Speedify 併網之關。雙上行（TMO 有線＋手機繫繩）bond 入 speedify0，
# 專埠之段（192.168.87.0/24）享 DHCP/DNS（pi-hole），v4 皆經隧道；
# 兼為尾網子網路由；noVNC 遠座；自新而可回。
{ config, pkgs, lib, ... }:
let
  speedifyui = pkgs.callPackage ../packages/speedifyui.nix { };
  # 出口節點：用 pixel-8a（安卓，cellular 為他路）；kreature 為 iOS 而未供出口
  tsExitNode = "100.98.248.46";
in
{
  system.stateVersion = "26.05";
  nixpkgs.config.allowUnfree = true;                       # speedify 閉源
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # speedify 上游已刪舊版（16.7.0 之 deb 返 403）；釘當前 17.3.0，雜湊親驗三處相同
  nixpkgs.overlays = [
    (final: prev: {
      speedify = prev.speedify.overrideAttrs (_: {
        version = "17.3.0-12956";
        src = final.fetchurl {
          url = "https://apt.connectify.me/pool/main/s/speedify/speedify_17.3.0-12956_amd64.deb";
          hash = "sha256-lD61i3l4lxTUvTTehIBo/yHPgAUDSudzbkJHmDQSKqs=";
        };
      });
    })
  ];

  # 根與啟動：virtio 磁碟為 /dev/vda，映像與重建皆同
  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };
  boot.loader.grub = {
    enable = true;
    device = "/dev/vda";
  };

  networking.hostName = "bondi";
  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";
  console.keyMap = "us";

  # ── 網：四卡定位，前段勿奪預設路由 ───────────────────────────
  networking.useNetworkd = true;
  # resolved 仍為尾網 DNS 之依，唯其 stub 佔 :53，pi-hole 因而不能啟 DNS；故止 stub
  services.resolved = {
    enable = true;
    settings.Resolve.DNSStubListener = "no";
  };
  systemd.network = {
    enable = true;
    wait-online = {
      anyInterface = true;
      timeout = 30;
    };
    networks = {
      # 治理：靜態 .210，通主局域網；metric 高，故專用之廣域網（TMO 埠）有路時讓之
      "10-mgmt" = {
        matchConfig.Name = "ens18";
        address = [ "192.168.86.210/24" ];
        routes = [{ Destination = "0.0.0.0/0"; Gateway = "192.168.86.1"; Metric = 1000; }];
        networkConfig.DHCP = "no";
        dns = [ "192.168.86.1" ];
      };
      # 段：本機為關，pi-hole 居其上
      "20-segment" = {
        matchConfig.Name = "ens19";
        address = [ "192.168.87.1/24" ];
        networkConfig.DHCP = "no";
      };
      # TMO 上行：取址並取路（含閘），speedify 方認為一路廣域網；metric 高，不奪預設
      "30-tmo-wan" = {
        matchConfig.Name = "ens20";
        networkConfig.DHCP = "yes";
        dhcpV4Config = {
          UseRoutes = true;
          RouteMetric = 100;
          UseDNS = false;
        };
        linkConfig.RequiredForOnline = "no";
      };
      # 手機繫繩：熱插拔，隨插隨用
      "40-tether" = {
        matchConfig.Driver = "rndis_host cdc_ether cdc_ncm ipheth";
        networkConfig.DHCP = "yes";
        # 須取路（含閘）：speedify 無閘則標之為 Ignored 而不以為廣域網；
        # metric 高，故不奪 ens18 之預設
        dhcpV4Config = {
          UseRoutes = true;
          RouteMetric = 2048;
          UseDNS = false;
        };
        linkConfig.RequiredForOnline = "no";
      };
    };
  };

  boot.kernelModules = [ "tun" "rndis_host" "cdc_ether" "cdc_ncm" "ipheth" ];
  # 映像之始：initrd 須具 virtio 諸模，否則不見其根
  boot.initrd.availableKernelModules = [
    "virtio_pci" "virtio_blk" "virtio_scsi" "virtio_net" "virtio_ring"
    "ahci" "sd_mod" "sr_mod" "ehci_pci" "xhci_pci"
    "usbhid" "usb_storage"
    "rndis_host" "cdc_ether" "cdc_ncm" "ipheth"
  ];
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };

  # ── 速網：nixpkgs 之客戶端（非路由版） ──────────────────────
  services.speedify.enable = true;

  # ── 段之偽裝與轉發；MSS 收束以合隧道之 MTU ──────────────────
  networking.nat = {
    enable = true;
    externalInterface = "speedify0";
    internalInterfaces = [ "ens19" "tailscale0" ];   # 段與尾網之流皆出隧道
    internalIPs = [ "192.168.87.0/24" ];
    extraCommands = ''
      # 段亦可達尾網與主局域網
      iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o tailscale0 -j MASQUERADE
      iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o ens18 -j MASQUERADE
      # 出口節點：speedify 失效時，尾網之流亦經主局域網偽裝
      iptables -t nat -A POSTROUTING -s 100.64.0.0/10 -o ens18 -j MASQUERADE
      # 隧道 MTU 小，收束 MSS 以免大封包死
      iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    '';
  };

  networking.firewall = {
    trustedInterfaces = [ "tailscale0" "veth-wan" ];
    extraForwardRules = ''
      iifname "ens19" oifname { "connectify0", "ens18", "ens20", "tailscale0" } accept
      iifname { "connectify0", "ens18", "ens20", "tailscale0" } oifname "ens19" ct state established,related accept
      # 出口節點之前轉：尾網之流出隧道（或退路主局域網）
      iifname "tailscale0" oifname { "connectify0", "ens18", "ens20" } accept
      iifname { "connectify0", "ens18", "ens20" } oifname "tailscale0" ct state established,related accept
      # 次尾網之底層：隧之封包經 ens18 或 ens20 而出
      iifname "veth-wan" oifname { "ens18", "ens20" } accept
      iifname { "ens18", "ens20" } oifname "veth-wan" ct state established,related accept
    '';
    allowedTCPPorts = [ 22 80 53 6080 ];
    allowedUDPPorts = [ 53 67 ];
  };

  # ── 尾網：子網路由＋MagicDNS 之受 ───────────────────────────
  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "server";                  # 兼為子網路由與出口之節點
    authKeyFile = "/var/lib/bondi/ts-authkey";      # 運行時寫入，不入 git
    extraSetFlags = [
      "--advertise-routes=192.168.87.0/24"          # 段為尾網子網
      "--advertise-exit-node"                       # 亦為出口節點
    ];
  };
  # 段達尾網：100.64/10 指往 tailscale0
  systemd.services.bondi-tailroute = {
    description = "route tailnet CGNAT range via tailscale0";
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 15;
    };
    script = ''
      for i in $(seq 1 60); do ip link show tailscale0 >/dev/null 2>&1 && break; sleep 2; done
      ${pkgs.iproute2}/bin/ip route replace 100.64.0.0/10 dev tailscale0
    '';
  };

  # ── 次尾網：出口節點為一路「廣域網」卡 ──────────────────────
  # 手機熱點不過其 VPN，故不能逕以手機為卡；改於本機開第二 tailscaled，繫於出口節點。
  # 命名空間隔之，主機路由不動；veth-wan 現於主機，speedify 若認為適配器，其流即由出口節點而出。
  systemd.services.bondi-tsx-netns = {
    description = "netns + veth for the exit-node WAN adapter";
    wantedBy = [ "multi-user.target" ];
    before = [ "tailscaled-x.service" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    path = [ pkgs.iproute2 pkgs.procps pkgs.iptables ];
    script = ''
      # 每次皆拆而重建：反覆開關易留半壞之對，拆淨最簡
      ip link del veth-wan 2>/dev/null || true
      ip netns del tsx 2>/dev/null || true
      ip netns add tsx
      ip link add veth-wan type veth peer name veth-tsx
      ip link set veth-tsx netns tsx
      ip addr replace 10.99.0.1/30 dev veth-wan
      # MTU 須從隧道（1280）：1500 之封包入 tailscale-x 即沒，speedify 之連線因而盡廢
      ip link set veth-wan mtu 1280
      ip link set veth-wan up
      ip -n tsx addr replace 10.99.0.2/30 dev veth-tsx
      ip -n tsx link set veth-tsx mtu 1280
      ip -n tsx link set veth-tsx up
      ip -n tsx link set lo up
      # 起初之路與名問：namespace 先經 veth 出主機，方能達 control plane 而登入
      ip -n tsx route replace default via 10.99.0.1
      # 尾網之表 52 亦含 10.99.0.0/30（指入隧道），回程因而失；使本段先歸主表
      ip -n tsx rule add to 10.99.0.0/30 table main priority 100 2>/dev/null || true
      mkdir -p /etc/netns/tsx
      printf 'nameserver 192.168.86.1\n' > /etc/netns/tsx/resolv.conf
      ip netns exec tsx sysctl -qw net.ipv4.ip_forward=1
      ip netns exec tsx sysctl -qw net.ipv6.conf.all.forwarding=1
      # namespace 之起初出路（control/DERP 之需）：主機為其偽裝出 ens18；隧成後自走隧道
      iptables -t nat -C POSTROUTING -s 10.99.0.0/30 -o ens18 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 10.99.0.0/30 -o ens18 -j MASQUERADE
      # 出 veth-wan 者、或源自其址者，皆入 namespace（主表不動）
      ip rule add oif veth-wan table 100 2>/dev/null || true
      ip rule add from 10.99.0.1 table 100 2>/dev/null || true
      # speedify 連線時以 policy rule 奪主表之預設（connectify0）；自 namespace 來之封包須免之，
      # 否則隧之底層流量入 connectify0 而成環。標記而歸主表。
      iptables -t mangle -C PREROUTING -i veth-wan -j MARK --set-mark 0x1337 2>/dev/null ||
        iptables -t mangle -A PREROUTING -i veth-wan -j MARK --set-mark 0x1337
      ip rule add fwmark 0x1337 table main priority 900 2>/dev/null || true
      ip route replace default via 10.99.0.2 dev veth-wan table 100
      # 主表亦置低優先（metric 高）之預設路：speedify 賴此認其為廣域網，否則標為 Ignored
      ip route replace default via 10.99.0.2 dev veth-wan metric 1000
    '';
    postStop = ''
      iptables -t nat -D POSTROUTING -s 10.99.0.0/30 -o ens18 -j MASQUERADE 2>/dev/null || true
      ip rule del oif veth-wan table 100 2>/dev/null || true
      ip rule del fwmark 0x1337 table main priority 900 2>/dev/null || true
      iptables -t mangle -D PREROUTING -i veth-wan -j MARK --set-mark 0x1337 2>/dev/null || true
      ip rule del from 10.99.0.1 table 100 2>/dev/null || true
      ip route flush table 100 2>/dev/null || true
      ip route del default via 10.99.0.2 dev veth-wan metric 1000 2>/dev/null || true
      ip netns del tsx 2>/dev/null || true
    '';
  };

  systemd.services.tailscaled-x = {
    description = "tailscaled bound to the exit node, inside netns tsx";
    after = [ "bondi-tsx-netns.service" "network-online.target" ];
    requires = [ "bondi-tsx-netns.service" ];
    partOf = [ "bondi-tsx-netns.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = 5;
      NetworkNamespacePath = "/run/netns/tsx";
      RuntimeDirectory = "tailscale-x";
    };
    script = ''
      exec ${pkgs.tailscale}/bin/tailscaled --tun=tailscale-x --port=41642 \
        --socket=/run/tailscale-x/tailscaled.sock --statedir=/var/lib/tailscale-x
    '';
  };

  systemd.services.bondi-tsx-up = {
    description = "join tailnet on the exit-node adapter";
    after = [ "tailscaled-x.service" ];
    requires = [ "tailscaled-x.service" ];
    partOf = [ "bondi-tsx-netns.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; TimeoutStartSec = 150; };
    path = [ pkgs.iproute2 pkgs.tailscale pkgs.coreutils ];
    script = ''
      for i in $(seq 1 20); do [ -S /run/tailscale-x/tailscaled.sock ] && break; sleep 1; done
      timeout 90 ip netns exec tsx tailscale --socket=/run/tailscale-x/tailscaled.sock up \
        --auth-key=file:/var/lib/bondi/ts-authkey-x \
        --hostname=bondi-x \
        --exit-node=${tsExitNode} \
        --exit-node-allow-lan-access=false \
        --netfilter-mode=off \
        --accept-routes=false --accept-dns=false --ssh=false
    '';
  };

  systemd.services.bondi-tsx-nat = {
    description = "masquerade veth traffic onto the exit-node tunnel";
    after = [ "bondi-tsx-up.service" ];
    requires = [ "bondi-tsx-up.service" ];
    partOf = [ "bondi-tsx-netns.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; };
    path = [ pkgs.iproute2 pkgs.iptables pkgs.coreutils ];
    script = ''
      for i in $(seq 1 45); do ip -n tsx link show tailscale-x >/dev/null 2>&1 && break; sleep 2; done
      ip netns exec tsx iptables -t nat -C POSTROUTING -s 10.99.0.0/30 -o tailscale-x -j MASQUERADE 2>/dev/null ||
        ip netns exec tsx iptables -t nat -A POSTROUTING -s 10.99.0.0/30 -o tailscale-x -j MASQUERADE
      ip netns exec tsx iptables -C FORWARD -i veth-tsx -j ACCEPT 2>/dev/null ||
        ip netns exec tsx iptables -A FORWARD -i veth-tsx -j ACCEPT
      ip netns exec tsx iptables -C FORWARD -o veth-tsx -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null ||
        ip netns exec tsx iptables -A FORWARD -o veth-tsx -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    '';
  };

  # ── 戶籍與名問：pi-hole 居 podman（宿網模），司 DHCP 及 DNS ────
  virtualisation.oci-containers.backend = "podman";
  virtualisation.oci-containers.containers.pihole = {
    image = "docker.io/pihole/pihole:2026.11.0";
    # NET_RAW：dnsmasq 之要（DHCP 原始插座等）；NET_ADMIN：DHCP 之要
    extraOptions = [ "--network=host" "--cap-add=NET_ADMIN" "--cap-add=NET_RAW" ];
    environment = {
      TZ = "America/Los_Angeles";
      # 外名由家關；尾網名以條件轉發付之 MagicDNS
      FTLCONF_dns_upstreams = "192.168.86.1;9.9.9.1";
      FTLCONF_misc_dnsmasq_lines = "server=/nebulosa-bass.ts.net/100.100.100.100";
      FTLCONF_dns_listeningMode = "ALL";
      FTLCONF_dhcp_active = "true";
      FTLCONF_dhcp_start = "192.168.87.100";
      FTLCONF_dhcp_end = "192.168.87.200";
      FTLCONF_dhcp_router = "192.168.87.1";
      FTLCONF_dns_domain_name = "home.arpa";
    };
    environmentFiles = [ "/var/lib/bondi/pihole.env" ];   # 口令居此，不入 git
    volumes = [ "/var/lib/bondi/pihole:/etc/pihole" ];
    autoStart = true;
  };

  # 私密與狀態之居
  systemd.tmpfiles.rules = [
    "d /var/lib/bondi 0700 root root -"
    "d /var/lib/bondi/pihole 0755 root root -"
    "d /var/lib/tailscale-x 0700 root root -"
    "f /var/lib/bondi/pihole.env 0600 root root - FTLCONF_webserver_api_password=bondi-first-login"
    "f /var/lib/bondi/vnc-password 0600 root root - bondi-first-login"
    # UI 之內建服務硬指 /usr/share/speedifyui（files/ 供其網頁，logs/ 須可寫）
    "d /usr/share 0755 root root -"
    "d /usr/share/speedifyui 0755 root root -"
    "d /usr/share/speedifyui/logs 0755 root root -"
    "L+ /usr/share/speedifyui/files - - - - ${speedifyui}/share/speedifyui/files"
  ];

  # ── 遠座：Xvnc + fluxbox + websockify(noVNC)；GUI 後添 ──────
  fonts.packages = with pkgs; [ dejavu_fonts unifont ];
  fonts.fontconfig.enable = true;

  systemd.services.bondi-vnc-passwd = {
    description = "VNC password file from plaintext";
    wantedBy = [ "multi-user.target" ];
    before = [ "bondi-xvnc.service" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      mkdir -p /var/lib/bondi
      ${pkgs.tigervnc}/bin/vncpasswd -f < /var/lib/bondi/vnc-password > /var/lib/bondi/vnc-passwd
      chmod 600 /var/lib/bondi/vnc-passwd
    '';
  };

  systemd.services.bondi-xvnc = {
    description = "Xvnc :1 for noVNC";
    after = [ "network.target" "bondi-vnc-passwd.service" ];
    wants = [ "bondi-vnc-passwd.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.tigervnc}/bin/Xvnc :1 -geometry 1440x900 -depth 24 -rfbport 5901 -rfbauth /var/lib/bondi/vnc-passwd -SecurityTypes VncAuth -localhost yes -AlwaysShared";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  systemd.services.bondi-session = {
    description = "fluxbox + speedifyui on :1";
    after = [ "bondi-xvnc.service" ];
    requires = [ "bondi-xvnc.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "simple"; Restart = "on-failure"; RestartSec = 10; };
    environment = { DISPLAY = ":1"; };
    script = ''
      ${pkgs.fluxbox}/bin/fluxbox &
      sleep 2
      ${speedifyui}/bin/speedifyui || exec ${pkgs.xterm}/bin/xterm -fa Monospace -fs 11
    '';
  };

  systemd.services.bondi-novnc = {
    description = "noVNC web client";
    after = [ "bondi-xvnc.service" ];
    requires = [ "bondi-xvnc.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "simple"; Restart = "always"; RestartSec = 5; };
    # 此包之網頁根在 share/webapps/novnc，非 share/novnc
    script = ''
      ${pkgs.python3Packages.websockify}/bin/websockify --web ${pkgs.novnc}/share/webapps/novnc 127.0.0.1:6080 localhost:5901
    '';
  };

  # speedify 重連時重寫 ip rule，吾等之例外規則常被掃去；此守每三十秒復之
  systemd.services.bondi-tsx-ruleguard = {
    description = "keep the exit-node routing exceptions alive across speedify reconnects";
    serviceConfig = { Type = "oneshot"; };
    path = [ pkgs.iproute2 pkgs.gnugrep pkgs.coreutils ];
    script = ''
      ip rule show | grep -q "iif veth-wan lookup main" || ip rule add iif veth-wan table main priority 890
      ip rule show | grep -q "fwmark 0x1337 lookup main" || ip rule add fwmark 0x1337 table main priority 900
      iptables -t nat -C POSTROUTING -s 10.99.0.0/30 -o ens20 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 10.99.0.0/30 -o ens20 -j MASQUERADE
      # 次尾網之底層專用表 101：speedify 之表 52 奪路於預設，隧之底層因而入 connectify0 而沒
      GW=$(ip -4 route show default dev ens20 2>/dev/null | awk '{print $3; exit}')
      DEV=ens20
      if [ -z "$GW" ]; then
        GW=$(ip -4 route show default dev ens18 2>/dev/null | awk '{print $3; exit}')
        DEV=ens18
      fi
      if [ -n "$GW" ]; then
        ip route replace default via "$GW" dev "$DEV" table 101
        ip rule show | grep -q "iif veth-wan lookup 101" || ip rule add iif veth-wan table 101 priority 880
      fi
      # ns 之內：隧若不通，則撤其奪路之則（否則底層入死隧而不可復）；通則還之
      if ip netns list 2>/dev/null | grep -qw tsx; then
        HEALTHY=$(ip netns exec tsx tailscale --socket=/run/tailscale-x/tailscaled.sock status 2>/dev/null | grep -c "active; exit node")
        if [ "$HEALTHY" = "0" ]; then
          ip -n tsx rule del from all lookup 52 2>/dev/null || true
        else
          ip -n tsx rule show | grep -q "lookup 52" || ip -n tsx rule add from all lookup 52 priority 5270 2>/dev/null || true
        fi
      fi
    '';
  };
  systemd.timers.bondi-tsx-ruleguard = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "30s"; OnUnitActiveSec = "30s"; };
  };

  # 遠座外達：唯 tailnet 之 HTTPS，徑為 /novnc（websockify 只聽迴環）
  systemd.services.bondi-tailserve = {
    description = "publish noVNC on the tailnet at /novnc";
    after = [ "tailscaled.service" "bondi-novnc.service" ];
    requires = [ "bondi-novnc.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; };
    path = [ pkgs.tailscale pkgs.coreutils ];
    script = ''
      for i in $(seq 1 30); do [ -S /run/tailscale/tailscaled.sock ] && break; sleep 2; done
      tailscale serve --bg --https=443 --set-path=/novnc http://127.0.0.1:6080
    '';
  };

  # ── 自新：日取 flake 之新，原子切換；壞則不動 ───────────────
  system.autoUpgrade = {
    enable = true;
    flake = "github:gwyntel/speedify-vm";
    flags = [ "--print-build-logs" ];
    dates = "04:30";
    randomizedDelaySec = "30min";
    allowReboot = true;
    rebootWindow = { lower = "04:00"; upper = "06:00"; };
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # ── 入與治 ────────────────────────────────────────────────
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "yes";
  };
  users.users.root = {
    initialPassword = "bondi-first-login";                 # 首登即改
    openssh.authorizedKeys.keys = [
      # 吾機（CT102）所信之諸鑰
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOqRKSXyPy8JEIlyEPDIdQExv2COkPucnxw8gtAcldGR agent@gwyn.tel"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJyUZX1LpBN1KQ9nYuEVRBB32vEhVIlTjVuO/t8Be0f7 ssh@gwyn.tel"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDXNGwO+qpXUgKzMnhwW2SHnp2g87ui3mcC/XzRemjRk hatch"
    ];
  };
  services.qemuGuest.enable = true;

  services.journald.extraConfig = "SystemMaxUse=500M";

  environment.systemPackages = with pkgs; [
    speedify
    iproute2 iptables nftables
    curl wget jq
    dnsutils tcpdump ethtool
    git tmux htop
    xterm fluxbox
  ];
}
