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
        deviceUri = "dnssd://HP%20OfficeJet%205200%20series%20%5B9EC266%5D._ipp._tcp.local/?uuid=86aba5da-79ad-5ebd-0063-ab835e1b26d9";
        # Prefer a stable direct IPP queue instead of transient dnssd-discovered queues.
        model = "everywhere";
      }
    ];

    defaultPrinter = "HP-OfficeJet-5200";
  };
}
