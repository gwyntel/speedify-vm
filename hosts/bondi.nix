# bondi：Speedify 併網之關。雙上行（TMO 有線＋手機繫繩）bond 入 speedify0，
# 專埠之段（192.168.87.0/24）享 DHCP/DNS（pi-hole），v4 皆經隧道；
# 兼為尾網子網路由；noVNC 遠座；自新而可回。
{ config, pkgs, lib, ... }:
let
  speedifyui = pkgs.callPackage ../packages/speedifyui.nix { };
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
        # ULA：惟授本地 v6 之 DNS；v6 不出網（speedify 不載 v6，故不以他路代之）
        address = [ "192.168.87.1/24" "fd00:87::1/64" ];
        networkConfig.DHCP = "no";
      };
      # TMO 上行：取址並取路（含閘），speedify 方認為一路廣域網；metric 高，不奪預設
      "30-tmo-wan" = {
        matchConfig.Name = "ens20";
        # 不納 v6 之 RA：v6 不由 TMO 直出而越速網
        networkConfig = { DHCP = "yes"; IPv6AcceptRA = false; };
        dhcpV4Config = {
          UseRoutes = true;
          RouteMetric = 100;
          UseDNS = false;
        };
        linkConfig.RequiredForOnline = "no";
      };
      # 備用廣域網（eno1 → vmbr102 → ens21）：今未接線，故無載波而自默；插線即成一路
      "45-aux-wan" = {
        matchConfig.Name = "ens21";
        networkConfig = { DHCP = "yes"; IPv6AcceptRA = false; };
        dhcpV4Config = { UseRoutes = true; RouteMetric = 200; UseDNS = false; };
        linkConfig.RequiredForOnline = "no";
      };
      # 手機繫繩：熱插拔，隨插隨用
      # 註：iPhone 初接惟列充電之構（config 1，僅 HID 一面）；ipheth 所合者乃其廠用
      #     繫繩之面（config 4 之二面），而此面惟於「信此機」後方露。信後名曰
      #     ens<槽>u<埠>c4i2（如 ens27u2c4i2），名隨插埠而易，故以 Driver 合之，不以名。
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
      # 對等之面：Speedify 之配對發現（mDNS）不察 ens18（蓋其列為 never 之廣域網而遭斥），
      # 故於管理之局域網別立 macvlan 一面；同網而異介面，同儕乃得相見。取 DHCP 以免與
      # Nest 之位池相觸；不用其路（UseRoutes=false），免奪預設。
      "55-lanpeer" = {
        matchConfig.Name = "lanpeer";
        networkConfig = { DHCP = "yes"; IPv6AcceptRA = false; };
        dhcpV4Config = { UseRoutes = false; UseDNS = false; };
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

  # ── 蘋機之信：usbmuxd 發「信此機」之問，無之則 iPhone 終守充電之構 ──
  # 配對之籍存 /var/lib/lockdown；既信則繫繩自舉，不常倚此道，惟復信之時需之。
  # 註：模組之 ExecStart 無 -f，usbmuxd 遂自去而他為常駐，systemd 以為其退；
  #     故以 -f 覆之，使居前台而受治。不用 -s（--systemd）：其含 -z，無機則自退。
  services.usbmuxd.enable = true;
  systemd.services.usbmuxd.serviceConfig.ExecStart =
    lib.mkForce "${pkgs.usbmuxd}/bin/usbmuxd -f -U usbmux -v";

  # ── 速網：nixpkgs 之客戶端（非路由版） ──────────────────────
  services.speedify.enable = true;

  # ── 段之偽裝與轉發；MSS 收束以合隧道之 MTU ──────────────────
  networking.nat = {
    enable = true;
    # speedify 之隧道介面實名 connectify0；舊作 speedify0，則段無從偽裝出網
    externalInterface = "connectify0";
    internalInterfaces = [ "ens19" "tailscale0" ];   # 段與尾網之流皆出隧道
    internalIPs = [ "192.168.87.0/24" ];
    extraCommands = ''
      # 註：-C 而後 -A，免防火牆重啟而疊加同則
      # 宿網之客出尾網，偽裝為 bondi 之尾網址（尾網不識 192.168.86.0/24）
      iptables -t nat -C POSTROUTING -s 192.168.86.0/24 -o tailscale0 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 192.168.86.0/24 -o tailscale0 -j MASQUERADE
      iptables -t nat -C POSTROUTING -s 192.168.87.0/24 -o tailscale0 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o tailscale0 -j MASQUERADE
      iptables -t nat -C POSTROUTING -s 192.168.87.0/24 -o ens18 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o ens18 -j MASQUERADE
      iptables -t nat -C POSTROUTING -s 192.168.87.0/24 -o ens20 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o ens20 -j MASQUERADE
      # 新口亦為廣域網之出口（未接線則無用，接則自效）
      iptables -t nat -C POSTROUTING -s 192.168.87.0/24 -o ens21 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 192.168.87.0/24 -o ens21 -j MASQUERADE
      # v6 不出網：speedify 之客戶端不載 v6，故段之 v6 止於本機，不設 NAT66
      # 出口節點：speedify 失效時，尾網之流亦經主局域網偽裝
      iptables -t nat -C POSTROUTING -s 100.64.0.0/10 -o ens18 -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -s 100.64.0.0/10 -o ens18 -j MASQUERADE
      # 隧道 MTU 小，收束 MSS 以免大封包死
      iptables -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null ||
        iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    '';
  };

  networking.firewall = {
    trustedInterfaces = [ "tailscale0" ];
    # 對等分享（Speedify host）：其需入 mDNS 5353/udp、9440/tcp 及 1024-65535 之 tcp/udp。
    # 惟開於局域之面（lanpeer 與段），不涉廣域網；此乃 Linux 為 host 之要，官方明言之。
    interfaces.lanpeer = {
      allowedUDPPorts = [ 5353 ];
      allowedTCPPorts = [ 9440 ];
      allowedTCPPortRanges = [ { from = 1024; to = 65535; } ];
      allowedUDPPortRanges = [ { from = 1024; to = 65535; } ];
    };
    interfaces.ens19 = {
      allowedUDPPorts = [ 5353 ];
      allowedTCPPorts = [ 9440 ];
      allowedTCPPortRanges = [ { from = 1024; to = 65535; } ];
      allowedUDPPortRanges = [ { from = 1024; to = 65535; } ];
    };
    extraForwardRules = ''
      # 宿網之客（無 tailscale 者）亦得達尾網：ens18 → tailscale0
      iifname "ens18" oifname "tailscale0" accept
      iifname "tailscale0" oifname "ens18" ct state established,related accept
      iifname "ens19" oifname { "connectify0", "ens18", "ens20", "ens21", "tailscale0" } accept
      iifname { "connectify0", "ens18", "ens20", "ens21", "tailscale0" } oifname "ens19" ct state established,related accept
      # 出口節點之前轉：尾網之流出隧道（或退路主局域網），亦及於段
      iifname "tailscale0" oifname { "connectify0", "ens18", "ens20", "ens21", "ens19" } accept
      iifname { "connectify0", "ens18", "ens20", "ens21", "ens19" } oifname "tailscale0" ct state established,related accept
    '';
    allowedTCPPorts = [ 22 80 53 6080 ];
    allowedUDPPorts = [ 53 67 547 ];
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

  # 對等之面：macvlan 於 ens18 之上；MAC 固定（本地管），DHCP 之約乃穩。
  # 註：macvlan 與其父（ens18）互不相通，然同儕在局域網，故無礙；其亦為對等之網而
  #     Speedify 之發現用之（ens18 為 never，故不與焉）。
  systemd.services.bondi-lanpeer = {
    description = "macvlan peer interface on the management LAN for Speedify Pair & Share";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 5; };
    path = with pkgs; [ iproute2 ];
    script = ''
      ip link show lanpeer >/dev/null 2>&1 || \
        ip link add link ens18 name lanpeer address 02:62:6f:6e:64:69 type macvlan mode bridge
      ip link set lanpeer up
    '';
  };

  # speedify 之客戶端不載 v6；禁 connectify0 之 v6，免其 metric 1 之預設黑洞
  systemd.services.bondi-v6fix = {
    description = "disable IPv6 on the speedify tun so IPv6 uses the T-Mobile uplink";
    serviceConfig = { Type = "oneshot"; };
    path = with pkgs; [ iproute2 procps gnugrep coreutils ];
    script = ''
      if ip link show connectify0 >/dev/null 2>&1; then
        cur=$(sysctl -n net.ipv6.conf.connectify0.disable_ipv6 2>/dev/null || echo 1)
        [ "$cur" = "1" ] || sysctl -q -w net.ipv6.conf.connectify0.disable_ipv6=1
      fi
    '';
  };
  systemd.timers.bondi-v6fix = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "30s"; OnUnitActiveSec = "30s"; Unit = "bondi-v6fix.service"; };
  };

  # ── 戶籍與名問：pi-hole 居 podman（宿網模），司 DHCP 及 DNS ────
  virtualisation.oci-containers.backend = "podman";
  virtualisation.oci-containers.containers.pihole = {
    image = "docker.io/pihole/pihole:2026.11.0";
    # NET_RAW：dnsmasq 之要（DHCP 原始插座等）；NET_ADMIN：DHCP 之要
    extraOptions = [ "--network=host" "--cap-add=NET_ADMIN" "--cap-add=NET_RAW" ];
    environment = {
      TZ = "America/Los_Angeles";
      # 上游：Quad9 ECS 濾，惟 v4（v6 之轉發無路，故不列）
      FTLCONF_dns_upstreams = "9.9.9.11;149.112.112.11";
      # 尾網名歸 MagicDNS：全名以 server=/<域>/，短名以 server=//（無點之名）
      # 宿網只供 DNS 而不供 DHCP（dnsmasq 之 no-dhcp-interface）
      # 段則以 DHCP 授本機為 DNS：v4 192.168.87.1（v6 由 FTL 之 [::] 自取本位址）
      # ra-param 之 lifetime 0：宣前綴而不宣預設路由（v6 惟本地，免客戶誤投）
      # 註：此值須為真換行；若作 \\n 字面，則 dnsmasq 視為一行而不解
      FTLCONF_misc_dnsmasq_lines = ''
        server=/nebulosa-bass.ts.net/100.100.100.100
        server=//100.100.100.100
        no-dhcp-interface=ens18
        dhcp-option=option:dns-server,192.168.87.1
        dhcp-range=fd00:87::,ra-names,ra-stateless,64
        no-dhcp-interface=ens20
        ra-param=ens19,600,0
      '';
      FTLCONF_dns_listeningMode = "ALL";
      FTLCONF_dhcp_active = "true";
      # v6 之授（SLAAC + DHCPv6），與 v4 並行
      FTLCONF_dhcp_ipv6 = "true";
      # 註：此版 FTL 無 dhcp.interface 之選，故以 dnsmasq 之 no-dhcp-interface 代之
      FTLCONF_dhcp_start = "192.168.87.100";
      FTLCONF_dhcp_end = "192.168.87.200";
      FTLCONF_dhcp_router = "192.168.87.1";
      FTLCONF_dns_domain_name = "home.arpa";
      # 詢籍存六十日而止（FTL 之庫約長六兆/日，不治則無涯；鍵為 database.maxDBdays）
      FTLCONF_database_maxDBdays = "60";
    };
    environmentFiles = [ "/var/lib/bondi/pihole.env" ];   # 口令居此，不入 git
    volumes = [ "/var/lib/bondi/pihole:/etc/pihole" ];
    autoStart = true;
  };

  # 速網之「繞行」：域名不經隧道而直出上行（銀行、政府、串流；YouTube 除外—今改以自訂域，見下）
  # 註：內建之服務（Netflix、Wells Fargo 等）以 service "<名>" on 啟之；其域由速網自維
  # 註：YouTube 內建服務雖啟，實測不生本地所行之規；故另加其域，俾流量真出隧道
  # 註：無內建者（Alliant、El Dorado、政府）則以 streamingbypass domains add 逐條加之
  systemd.services.bondi-speedify-bypass = {
    description = "enable Speedify streaming-bypass services and domains";
    after = [ "speedify.service" ];
    wants = [ "speedify.service" ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ speedify coreutils bash ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; };
    script = ''
      for i in $(seq 1 40); do speedify_cli state >/dev/null 2>&1 && break; sleep 2; done
      svc()  { speedify_cli streamingbypass service "$1" on  >/dev/null 2>&1 || true; }
      unset_svc() { speedify_cli streamingbypass service "$1" off >/dev/null 2>&1 || true; }
      # 金融（速網內建）
      svc "Wells Fargo"; svc "Robinhood"; svc "Capital One"; svc "Intuit"
      svc "PayPal"; svc "Venmo"; svc "Stripe"
      # 串流（速網內建），YouTube 二者除外；今唯 Prime 用，餘停
      # 註：YouTube 今啟其內建服務，惟所行之域仍由下自訂者實之；Youtube TV 仍停
      svc "Amazon"
      # 通信：Wi-Fi 通話、RCS、語音信箱皆經本機而出
      svc "VoLTE"; svc "RCS Messaging"; svc "Visual Voice Mail"
      # 票務
      svc "Ticketmaster"
      # 模型網頁：Cloudflare 拒數據中心 IP；API 無礙
      svc "ChatGPT"
      # 其餘串流目錄、ISP 專屬、境外交付、車機投影與 VPN 無礙者，悉停
      for s in "Netflix" "HBO" "Hulu" "Peacock" "Peacock TV" "Showtime" "Tubi" "Hotstar" \
               "FuboTV" "Paramount Plus" "Disney+" "Apple TV" "BBC" "Cox Contour TV" \
               "Spectrum TV & Mobile"; do unset_svc "$s"; done
      for s in "Reliance Jio" "Starlink" "WhatsApp" "Apple Updates" "Microsoft Your Phone" \
               "Android Auto" "Ubisoft Connect" "Ring"; do unset_svc "$s"; done
      # 註：YouTube 之域手加；其內建服務之旗雖立，而 trafficrules 無繞行之則
      svc "YouTube"; unset_svc "Youtube TV"
      add() { speedify_cli streamingbypass domains add "$@" >/dev/null 2>&1 || true; }
      # 註：速網自訂繞行域上限百條；溢則默然不納。故皆書頂域，去其 '*' 之複
      # 註：域名之判以「後綴」為準，頂域已覆諸子域（如 tumblr.com 覆 assets.tumblr.com）
      # 金融（無內建者及其餘產權域）
      add alliantcreditunion.org alliantcreditunion.com alliantcu.org
      add eldoradosavings.com eldoradosavingsbank.com
      add wf.com wellsfargoadvisors.com
      add capitaloneshopping.com capitaloneoffers.com
      add capitalone360.com capitalonebank.com
      add creditkarma.com mailchimp.com
      add robinhood.com
      # 政府（加州與聯邦，凡 .gov）
      add gov ca.gov usps.com
      # 串流（無內建者）
      add spotify.com scdn.co twitch.tv ttvnw.net
      add crunchyroll.com starz.com discoveryplus.com
      add pluto.tv sling.com philo.com tidal.com
      add pandora.com primevideo.com max.com
      # 影音：YouTube 之頁、短片、縮圖、影音與嵌入諸域；頂域 suffix 覆其子（如 rr*.googlevideo.com）
      # 註：googleapis.com 過廣，故惟舉 youtube{,i}；googleusercontent 亦然，故惟舉 yt3
      add youtube.com googlevideo.com ytimg.com ggpht.com youtu.be youtube-nocookie.com
      add youtube.googleapis.com youtubei.googleapis.com yt3.googleusercontent.com
      # 社群：Tumblr 之防械（Cloudflare）拒機房 IP，故繞行直出
      add tumblr.com
      # Tumblr 之產權他域（短鏈）及其 CSP 所許之第三方（廣告、量測、嵌入）
      add tmblr.co tumblr.co tmblr.com
      add wp.com scorecardresearch.com jsdelivr.net ampproject.org app.link
      add pubmine.com criteo.com criteo.net vexowi.com amazon-adsystem.com
      add 3lift.com moatads.com smartadserver.com sascdn.com doubleclick.net
      add googlesyndication.com googletagservices.com parsely.com teads.tv pubmatic.com
      add privacymanager.io rlcdn.com atmtd.com id5-sync.com optable.co
      add dn0qt3r0xannq.cloudfront.net aditude.io kueezrtb.com spotifycdn.com
      # 社群：Reddit 亦拒機房 IP（HTTP 403），故繞行直出
      # 實用諸域（按 pi-hole 日誌）：reddit.com（www、gql-fed、gql-realtime、e、alb）、
      # redd.it（i、v、preview、external-preview）、redditstatic.com、
      # redditmedia.com（styles、emoji）、redditspace.com（matrix）、
      # reddit.map.fastly.net（含 dualstack）
      add reddit.com redd.it redditstatic.com redditmedia.com redditspace.com reddit.map.fastly.net
      # 保留速網之遠端域監察（其自維之串流名單）
      speedify_cli streamingbypass domains add safeway.com albertsons.com albertsonscompanies.com >/dev/null 2>&1 || true
      add ebay.com ebaycdn.net safeway.sc.omtrdc.net
      # 模型接口：長連 SSE，列高優串流而仍行隧道（勿入 bypass）
      stream_add() { speedify_cli streaming domains add "$@" >/dev/null 2>&1 || true; }
      stream_add openrouter.ai '*.openrouter.ai' api.darkbloom.dev api.deepseek.com api.synthetic.new api.neuralwatt.com
      # Plexus 之 oai  provider（openai-codex OAuth）所出：backend-api 在 chatgpt.com，令牌換取在 auth.openai.com
      stream_add chatgpt.com '*.chatgpt.com' auth.openai.com api.openai.com
      # Zoom：Brandy（Rowan 之母）以之行家業，復列高優；三頂域 suffix 盡覆諸子域（勿入 bypass）
      stream_add zoom.us zoom.com zoomgov.com
      # SimplePractice 遠距醫療（secure/video/account 皆其子域，apex 一 suffix 盡覆）：婆母之視訊訪談，列高優串流而仍行隧道
      stream_add simplepractice.com
      # Doximity Dialer 視訊訪談：visit/dialer/ot/ta/dialer-api/dialer-wss-go 諸子域，apex 一 suffix 盡覆
      # 影音經 100ms.live（prod-init/prod-us4/turn-us4），字型圖檔經 doxcdn.com、doximity-res.cloudinary.com — 皆仍行隧道，勿入 bypass
      # 官冊另列 twilio.com、effectssdk.ai（虛擬背景），本家日誌未見其實用，暫不列
      stream_add doximity.com doxcdn.com cloudinary.com 100ms.live
      # 美利堅諸運營商之 Wi-Fi 通話（VoWiFi, ePDG over IPsec）：MCC 310 之 3GPP 域一 suffix 盡覆（T-Mobile、VZW 及 US Mobile 二網），另補 VZW 之異名（AT&T 家無用者，不列）
      stream_add mcc310.pub.3gppnetwork.org wo.vzwwo.com
    '';
  };

  # 對等分享之常：host/client 之二 toggle 於啟時重申（settings.txt 雖存，然以防萬一）
  systemd.services.bondi-pairshare = {
    description = "re-assert Speedify Pair & Share host/client toggles";
    after = [ "speedify.service" ];
    wants = [ "speedify.service" ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ speedify coreutils bash ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; };
    script = ''
      for i in $(seq 1 40); do speedify_cli state >/dev/null 2>&1 && break; sleep 2; done
      speedify_cli networksharing set host on >/dev/null 2>&1 || true
      speedify_cli networksharing set client on >/dev/null 2>&1 || true
      speedify_cli networksharing set alwaysOnDiscovery on >/dev/null 2>&1 || true
    '';
  };

  # 私密與狀態之居
  systemd.tmpfiles.rules = [
    # 蘋機之信籍：usbmuxd 以 usbmux 之戶而居，故其籍之權歸之（root 所立則不能讀寫）
    "d /var/lib/lockdown 2775 usbmux usbmux -"
    "Z /var/lib/lockdown - usbmux usbmux -"
    "d /var/lib/bondi 0700 root root -"
    "d /var/lib/bondi/pihole 0755 root root -"
    "f /var/lib/bondi/pihole.env 0600 root root - FTLCONF_webserver_api_password=bondi-first-login"
    "f /var/lib/bondi/vnc-password 0600 root root - bondi-first-login"
    # UI 之內建服務硬指 /usr/share/speedifyui（files/ 供其網頁，logs/ 須可寫）
    "d /usr/share 0755 root root -"
    "d /usr/share/speedifyui 0755 root root -"
    "d /usr/share/speedifyui/logs 0755 root root -"
    "L+ /usr/share/speedifyui/files - - - - ${speedifyui}/share/speedifyui/files"
    # 速網日誌：自輪轉之名 _N 者也，十四日而清
    "e /var/log/speedify - - - 14d"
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

  # 遠座外達：唯 tailnet 之 HTTPS，徑為 /novnc（websockify 只聽迴環）及 /admin（pi-hole 之戶籍）
  systemd.services.bondi-tailserve = {
    description = "publish noVNC at /novnc and pi-hole at /admin on the tailnet";
    after = [ "tailscaled.service" "bondi-novnc.service" "podman-pihole.service" ];
    requires = [ "bondi-novnc.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; Restart = "on-failure"; RestartSec = 20; };
    path = [ pkgs.tailscale pkgs.coreutils ];
    script = ''
      for i in $(seq 1 30); do [ -S /run/tailscale/tailscaled.sock ] && break; sleep 2; done
      # tailscale serve 會剝去所掛之前綴，故 pi-hole 不可掛於 /admin（其網頁本在 /admin）
      # 改掛根路徑：請求 /admin/... 原樣達 pi-hole；更專之路徑 /novnc 仍歸 websockify
      tailscale serve --bg --https=443 http://127.0.0.1:80
      tailscale serve --bg --https=443 --set-path=/novnc http://127.0.0.1:6080
      # 根路徑已歸 pi-hole，故 noVNC 另占一埠，俾 /vnc.html 可直取
      tailscale serve --bg --https=8443 http://127.0.0.1:6080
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
    options = "--delete-older-than 14d";
  };
  # 去重之鏈：store 內同文者合為一 inode，免復有丁未冬 inode 盡之患
  nix.settings.auto-optimise-store = true;

  # 空界之備：存儲將滿而低於二吉，則自清其死
  nix.settings.min-free = 2 * 1024 * 1024 * 1024;

  # 世代之數亦當有涯：十四日之期不足限頻建之勢，故存其新者三十
  systemd.services.bondi-nix-prune = {
    description = "Keep the newest 30 system generations";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.nix ];
    script = "nix-env --delete-generations +30 -p /nix/var/nix/profiles/system";
  };
  systemd.timers.bondi-nix-prune = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "daily"; Persistent = true; RandomizedDelaySec = "1h"; };
  };

  # 鏡像之陳者：三十日無用則去（在用之容器所憑者不在此列）
  systemd.services.bondi-podman-prune = {
    description = "Prune podman images unused for 30 days";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.podman ];
    script = "podman image prune -a -f --filter until=720h";
  };
  systemd.timers.bondi-podman-prune = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "monthly"; Persistent = true; };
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
      # CW56 推論盒之燈:讀 Bondi 之狀,以定燈色(2026-12-10)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILwNgZ8mpS0BV+PyVZkEgXFTMRF4lVJD2oqFjfjBcwoz blynclight@cw56-inference"
    ];
  };
  services.qemuGuest.enable = true;

  # 誌有其涯：常開之機，勿使日記獨吞其盤（五百兆為總，單卷六十四兆而止）
  services.journald.extraConfig = "SystemMaxUse=500M\nSystemMaxFileSize=64M";

  environment.systemPackages = with pkgs; [
    speedify
    iproute2 iptables nftables
    curl wget jq
    dnsutils tcpdump ethtool
    git tmux htop
    xterm fluxbox
  ];
}
