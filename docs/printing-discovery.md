# Printer Discovery & Configuration in j0nix-os

This guide explains how to find and configure network printers using mDNS/Avahi in your `j0nix-os` configuration.

## 🔍 Finding the mDNS Address

When using network printers (like HP, Brother, etc.), it is much better to use the **mDNS (dnssd)** address rather than a static IP. This ensures that even if the printer's IP changes via DHCP, your configuration remains valid.

### Method 1: Using `lpstat` (Easiest)

If you have already tried to discover the printer or if it was previously seen by the system, run this in your terminal:

```bash
lpstat -v
```

Look for an entry that starts with `dnssd://`. It will look something like this:
`dnssd://HP%20OfficeJet%205200%20series%20%5B9EC266%5D._ipp._tcp.local/?uuid=86aba5da-79ad-5ebd-0063-ab835e1b26d9`

### Method 2: Using `avahi-browse` (Deep Dive)

If the printer isn't showing up in `lpstat`, you can scan the network directly using the Avahi tools:

```bash
# Search for all IPP (Internet Printing Protocol) services
avahi-browse -rt _ipp._tcp
```

Scan the output for your printer's name. The `dnssd://` URI is what you need for the Nix configuration.

## ⚙️ Wiring it into j0nix-os

Once you have the `dnssd://` URI, add it to your printer module.

1.  Open `profiles/desktop/modules/printing.nix`.
2.  Find your printer entry in the `printers` list.
3.  Replace the `deviceUri` with your discovered address.

**Example Configuration:**

```nix
printers = [
  {
    name = "My-Network-Printer";
    location = "LAN";
    description = "My Printer Description";
    # Use the full dnssd URI found via avahi-browse or lpstat
    deviceUri = "dnssd://Your%20Printer%20Name._ipp._tcp.local/?uuid=...";
    model = "everywhere";
  }
];
```

## 💡 Pro-Tips

- **`model = "everywhere";`**: Always prefer this for modern network printers. It uses Driverless IPP and is extremely stable.
- **Avoid Static IPs:** Unless you have a very specific reason to hardcode an IP in your router, mDNS is the "Nix-way" to keep things modular and decoupled from network topology.
- **Check Avahi:** If no printers are found, ensure `services.avahi.enable = true;` is set in your system configuration.
