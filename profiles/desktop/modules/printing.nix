{ pkgs, ... }:
{
  j0nix.desktop.printing = {
    enable = true;

    # HP OfficeJet 5220 reachable via local network.
    drivers = [ pkgs.hplipWithPlugin ];

    # Local management + HP tooling (hp-setup) + scanner UI.
    software = with pkgs; [
      system-config-printer
      hplip
    ];

    # Network printer discovery / hostname resolution via mDNS (Avahi).
    discovery.enable = true;

    printers = [
      {
        name = "HP-OfficeJet-5200";
        location = "LAN";
        description = "HP OfficeJet 5200 series";
        # Direct IPP over the IoT VLAN. The printer lives in VLAN_IOT
        # (172.17.0.0/16); OPNsense allows HOME_NET -> 172.17.0.3 on the
        # printer ports (rules "ALLOW HOME_NET to printer ...").
        # A fixed ipp:// URI is preferred over dnssd:// because the printer
        # does not reliably announce itself via mDNS, so a dnssd queue goes
        # stale whenever the local Avahi cache is cold.
        deviceUri = "ipp://172.17.0.3/ipp/print";
        model = "everywhere";
      }
    ];

    defaultPrinter = "HP-OfficeJet-5200";
  };
}
