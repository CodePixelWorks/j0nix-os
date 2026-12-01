# Printer Discovery & Configuration in j0nix-os

This guide explains how the HP OfficeJet is wired into `j0nix-os`, why the
queue uses a fixed IPP URI instead of mDNS, and what the OPNsense side has to
allow.

## Network layout (as of 2026-12)

| Zone | OPNsense interface | Subnet | Purpose |
|------|--------------------|--------|---------|
| HOME_NET (LAN) | `opt9` / `bridge0` | `172.16.0.0/16` | Wired LAN, Jonas-PC |
| VLAN_IOT | `opt5` / `vlan02` | `172.17.0.0/16` | IoT Wi-Fi; the printer lives here |
| VLAN_HOME | `opt4` / `vlan01` | — (no IP assigned) | Home Wi-Fi, currently unconfigured |
| VLAN_GUEST | `opt6` / `vlan03` | `192.168.13.0/24` | Guest Wi-Fi |
| PROXMOX | `opt1` / `vtnet0` | `10.10.0.0/24` | Server VMs |

The HP OfficeJet 5200 series (`HP9EC266`) sits at **`172.17.0.3`** in
VLAN_IOT. DHCP is *not* served by OPNsense (Kea is disabled); leases come
from the UniFi controller on `10.10.0.9`.

## OPNsense rules required for printing

Cross-zone printing is default-deny. These rules exist on the firewall
(category **IoT / Discovery**):

```
opt9 (HOME_NET)  pass  TCP  172.16.0.0/16 -> 172.17.0.3/32  port PRINTER_ACCESS_PORTS
opt9 (HOME_NET)  pass  ICMP 172.16.0.0/16 -> 172.17.0.3/32
opt5 (VLAN_IOT)  pass  UDP  172.17.0.3/32 -> 172.17.255.255/32 port IOT_ALLOWED_BROADCAST_PORTS
```

Aliases:

- `PRINTER_ACCESS_PORTS` = 631 (IPP), 9100 (RAW/JetDirect), 80/443 (web UI),
  8610/8612 (HP ePrint/status)
- `PRINTER_SERVICE_PORTS` = 8610, 8612
- `IOT_ALLOWED_BROADCAST_PORTS` → `PRINTER_SERVICE_PORTS`

Notes:

- ICMP is passed explicitly so `nmap -sn` / ping discovery works. The printer
  itself answers ping only intermittently, so a missing ping reply is **not**
  proof that it is offline — verify with a TCP scan on 631/9100 instead.
- The mDNS repeater (`Services → mDNS Repeater`) runs on opt1, opt5, opt8 and
  opt9, so the printer *can* be discovered from HOME_NET — but it does not
  reliably announce itself, see below.

## Why a fixed `ipp://` URI instead of `dnssd://`

`profiles/desktop/modules/printing.nix` points at:

```nix
deviceUri = "ipp://172.17.0.3/ipp/print";
```

Reasons:

1. The printer does **not** reliably publish `_ipp._tcp` via mDNS. Whenever the
   local Avahi cache is cold, a `dnssd://` queue fails to resolve and prints
   hang.
2. The address is effectively static (same IP for months), so the
   "DHCP may change it" argument for mDNS does not apply.
3. A direct IPP queue survives Avahi/mDNS restarts and OPNsense rule reloads.

`model = "everywhere"` keeps the queue driverless (IPP Everywhere), so no
vendor PPD is needed.

### If the printer ever gets a new IP

Either reserve `172.17.0.3` in the UniFi controller, or update both:

- `profiles/desktop/modules/printing.nix` → `deviceUri`
- the OPNsense rule destination (`172.17.0.3/32`)

## Verifying reachability

From the LAN client:

```bash
# TCP probe (authoritative; ping may be filtered)
nmap -sT -p 631,9100,80 -n --open 172.17.0.3

# IPP handshake
ipptool -tv ipp://172.17.0.3/ipp/print get-printer-attributes.test
```

Expected: `status-code = successful-ok`, `printer-state = idle`.

Then a real job:

```bash
printf 'test\n' | lp -d HP-OfficeJet-5200 -t connectivity-test
journalctl -u cups -n 20 | grep completed
```

## If the printer seems unreachable

1. **Check the printer is actually in VLAN_IOT.** A TCP scan of the expected
   address on ports 631/9100 answers even when ping is dropped.
2. **Check the firewall rule destination still matches.** `172.17.0.3` is
   hardcoded in one rule; a changed DHCP lease breaks it silently.
3. **Check OPNsense firewall logs** (`Firewall → Log Files → Live View`)
   filtered on `172.17.0.3` for blocked TCP 631/9100.
4. Do **not** rely on `avahi-browse` alone — this printer's mDNS announcements
   are unreliable by design.

## Adding another printer

1. Find its address in the correct VLAN (`nmap -sT -p 631 -n --open <subnet>`).
2. Add/adjust an OPNsense rule from HOME_NET to that address on
   `PRINTER_ACCESS_PORTS`.
3. Add a queue in `printing.nix` with `ipp://<ip>/ipp/print` and
   `model = "everywhere"`.
