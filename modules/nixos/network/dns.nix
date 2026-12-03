{ config, lib, ... }:

let
  cfg = config.arctic.network.dns;

  providers = {
    quad9 = [
      "9.9.9.9#dns.quad9.net"
      "149.112.112.112#dns.quad9.net"
      "2620:fe::fe#dns.quad9.net"
      "2620:fe::9#dns.quad9.net"
    ];
    # Same clean setup, but Mullvad's endpoint also blocks ads and trackers.
    # Swap "base" for "dns" if a blocked domain ever breaks something.
    mullvad = [
      "194.242.2.3#base.dns.mullvad.net"
      "2a07:e340::3#base.dns.mullvad.net"
    ];
    cloudflare = [
      "1.1.1.1#one.one.one.one"
      "1.0.0.1#one.one.one.one"
      "2606:4700:4700::1111#one.one.one.one"
    ];
  };
in
{
  options.arctic.network.dns = {
    enable = lib.mkEnableOption "systemd-resolved" // { default = true; };

    provider = lib.mkOption {
      type = lib.types.enum [ "quad9" "mullvad" "cloudflare" "custom" ];
      default = "quad9";
      description = ''
        Upstream resolver.

        quad9      Swiss non-profit, blocks known-malicious domains, no logging
        mullvad    also blocks ads/trackers at the resolver
        cloudflare fast, but it is an ad-adjacent company seeing every query
      '';
    };

    servers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Used when provider == "custom".

        Each entry MUST carry the `#hostname` SNI suffix, e.g.
        "9.9.9.9#dns.quad9.net". Without it, strict DNS-over-TLS has no name
        to validate the server certificate against and every lookup fails.
      '';
    };

    overTls = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Strict DNS-over-TLS: encrypted, or the query does not happen.

        The failure mode to know about is captive portals — hotel and airport
        wifi intercept plaintext :53 to show you a login page, and with strict
        DoT that interception simply fails instead of redirecting. Set this to
        false temporarily to get through one.
      '';
    };

    dnssec = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Strict DNSSEC validation.

        Note this is "true", not resolved's "allow-downgrade". Downgrade mode
        silently accepts unvalidated answers whenever the upstream appears not
        to support DNSSEC — which is exactly the state an on-path attacker
        induces, so it validates precisely when nobody is attacking you.
      '';
    };

    mdns = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Keep multicast DNS for LocalSend and network printers.";
    };

    llmnr = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Link-Local Multicast Name Resolution. Off: it broadcasts this
        machine's hostname to every network you join, is a well-known
        credential-relay vector on Windows-heavy LANs, and nothing here uses it.
      '';
    };

    ignoreDhcpDns = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Stop NetworkManager handing DHCP-supplied resolvers and search domains
        to systemd-resolved.

        WITHOUT THIS, `Domains = [ "~." ]` BELOW IS NOT ENOUGH. That setting
        makes the global scope eligible for every name, but a link that
        NetworkManager has given DNS servers also gets `DefaultRoute=yes`,
        making it eligible too. Both scopes then compete, and this was the
        observed state on arctic:

            Global:          9.9.9.9#dns.quad9.net …   Domains: ~.
            Link 2 (enp4s0): 192.168.1.1 …             Domains: search.charter.net
                             Default Route: yes

        Two consequences, and the second is the one you actually notice:

          1. No plaintext leak — strict DoT saves you. A query routed to the
             ISP resolver cannot complete, because that box offers no DoT and
             the address carries no #hostname to validate against. It fails
             rather than falling back to :53.

          2. Single-label lookups HANG. The DHCP search domain is appended, so
             `ping nas` becomes `nas.search.charter.net`, routes to the ISP
             resolver, and times out — 120 s instead of an instant NXDOMAIN.
             Measured: `resolvectl query router` -> "Query timed out".

        `ignore-auto-dns` covers BOTH halves — NetworkManager drops the
        nameservers and the search domains together.

        HOW IT IS APPLIED, and the first attempt that silently did nothing:
        from 2026-08-07 to 2026-12-02 this wrote `ipv4/ipv6.ignore-auto-dns`
        into NetworkManager.conf's [connection] section as a global default.
        NetworkManager does not accept those two keys there. Every boot it
        logged "config: unknown key 'ipv4.ignore-auto-dns' in section
        [connection]" and ignored them, so the leak above was back.
        Measured 2026-12-02: router resolvers plus `search.charter.net` on
        enp4s0, and `resolvectl query nas` still hanging at 20 s.

        It is now a DECLARED wired profile (ensureProfiles) with
        ignore-auto-dns set on the profile itself, where NetworkManager does
        honour it. The profile is not tied to an interface name, so it
        matches any Ethernet NIC. Its autoconnect-priority beats a
        hand-made or auto-created wired profile, so it is the one that
        activates at boot. Wi-Fi profiles are NOT covered: on a host that
        uses Wi-Fi, set ignore-auto-dns on each Wi-Fi profile too.

        Turn this OFF if a network's internal names must resolve through its
        own resolver (a corporate LAN, a VPN with split-horizon DNS). On a
        desktop that only ever needs public names plus mDNS `.local`, leaving
        it on is what makes the rest of this module's guarantees true rather
        than merely intended.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.resolved = {
      enable = true;

      # NOTE the schema. dnssec/dnsovertls/domains/llmnr/fallbackDns are
      # renamed aliases into settings.Resolve.* in current nixpkgs, and
      # extraConfig was removed outright. The old names still work but warn.
      settings.Resolve = {
        DNS = if cfg.provider == "custom" then cfg.servers else providers.${cfg.provider};

        DNSOverTLS = if cfg.overTls then "true" else "false";
        DNSSEC = if cfg.dnssec then "true" else "false";

        # Route EVERY lookup through the configured servers. Without "~.",
        # a DHCP-supplied resolver wins for any domain it claims, so the ISP
        # router quietly keeps answering despite all of the above.
        Domains = [ "~." ];

        # Empty, deliberately. resolved ships compiled-in Cloudflare and
        # Google fallbacks that it uses in PLAINTEXT when the configured
        # servers fail — a silent escape hatch out of every guarantee here.
        FallbackDNS = [ ];

        MulticastDNS = if cfg.mdns then "yes" else "no";
        LLMNR = if cfg.llmnr then "true" else "false";
      };
    };

    # Written here rather than in base.nix on purpose: this is a DNS policy
    # decision that happens to be implemented through NetworkManager, and
    # keeping it next to `Domains = [ "~." ]` is what stops someone "tidying"
    # one of the two and silently reopening the hole. Guarded so it does
    # nothing on a host that does not run NetworkManager.
    #
    # A declared profile rather than `nmcli connection modify …`, so a wipe
    # cannot silently reopen the hole. NOT NetworkManager.conf [connection]
    # defaults: NM rejects ignore-auto-dns there (see the option docs).
    networking.networkmanager.ensureProfiles.profiles = lib.mkIf
      (cfg.ignoreDhcpDns && config.arctic.network.manager.enable)
      {
        wired-no-dhcp-dns = {
          connection = {
            id = "Wired";
            # Fixed so the profile keeps its identity across rebuilds and
            # reboots (NM's tools key on the UUID, not the name).
            uuid = "2afb38f8-a6f6-4f50-9058-469a579109bf";
            type = "ethernet";
            autoconnect = true;
            # Higher wins. NM's auto-created "Wired connection 1" sits at
            # -999, and arctic's old hand-made profile at -100.
            autoconnect-priority = 10;
          };
          ipv4 = {
            method = "auto";
            ignore-auto-dns = true;
          };
          ipv6 = {
            method = "auto";
            addr-gen-mode = "stable-privacy";
            ignore-auto-dns = true;
          };
        };
      };

    assertions = [
      {
        assertion = cfg.provider == "custom" -> cfg.servers != [ ];
        message = "arctic.network.dns.provider = \"custom\" requires arctic.network.dns.servers.";
      }
      {
        assertion = cfg.overTls -> lib.all (s: lib.hasInfix "#" s)
          (if cfg.provider == "custom" then cfg.servers else providers.${cfg.provider});
        message = ''
          Strict DNS-over-TLS requires every server to carry a #hostname SNI
          suffix for certificate validation, e.g. "9.9.9.9#dns.quad9.net".
        '';
      }
    ];
  };
}
