# wg-generator — MikroTik WireGuard Tunnel Generator

**Document Last Updated**: 2026-08-02

**Project Status**: Production

This project generates WireGuard client configurations and MikroTik RouterOS peer commands for road-warrior VPN connections. It removes manual work for users who create site-to-site tunnels to a home router.

## Requirements

**System dependencies:**
- Linux with `systemd-resolved` (required for DNS PostUp/PostDown hooks)
- MikroTik RouterOS 7 or newer
- `wireguard-tools` (`wg`)
- `qrencode` (optional; required for QR code generation)
- `ipcalc` (optional; provides IP validation. The script falls back to basic regex without it.)

## Quick Start

**1. Clone and set permissions:**
```bash
git clone <repo-url> /path/to/wg-generator
chmod +x /path/to/wg-generator/wg_generator.sh
```

**2. Create a config file from the sample template:**
```bash
cp wg_defaults.sample ~/.wg_defaults
# Edit ~/.wg_defaults with your router settings
```

**3. Run the script with a client IP in CIDR notation:**
```bash
./wg_generator.sh -c ~/.wg_defaults 10.112.17.10/32
```

See Usage below for all options. See BACKLOG.md for the development status.

## Usage

Run the script with one positional argument and zero or more flags:
```bash
./wg_generator.sh [options] <client_ip_cidr>
```

The `<client_ip_cidr>` argument is mandatory. It is the tunnel IP assigned to the client.

**Options:**

- `-a <subnets,...>` — Allowed IP subnets for this peer. Default: `0.0.0.0/0`.
- `-d <dns,...>` — DNS server addresses. Default: `1.1.1.1`.
- `-D <domain>` — DNS domain name used in PostUp routing rules. Default: `sweet.home`.
- `-e <host[:port]>` — Router endpoint address and optional port. Default: reads from config file.
- `-n <name>` — Client peer name for RouterOS. Default: `Client`.
- `-p <pubkey>` — Server public key in base64. The script generates new server keys if you omit this flag.
- `-P <postdown>` — Custom PostDown command that replaces the default.
- `-r` — Enable `responder=yes` for dynamic mobile clients on RouterOS.
- `-s <psk>` — PreSharedKey in base64. The script generates one automatically if config sets `DEFAULT_GENERATE_PSK=true`.
- `-u` — Disable PostUp and PostDown directives in the output config.
- `-U <postup>` — Custom PostUp command that replaces the default.
- `-v` — Enable verbose debug output on stderr.
- `-c <file>` — Load default values from a configuration file.
- `-V <file>` — Verify an existing WireGuard config file for correctness, then exit.
- `-h` — Show help text and exit.

**Key generation behavior:**

The script generates keys in the following order:

1. If you provide `-p`, the script uses your server public key directly.
2. If you omit `-p`, the script generates a new server private key and derives the public key. The generated private key prints to stdout for you to copy to the router.
3. Client keys always generate automatically. The script writes them to the output directory.

**PostUp and PostDown behavior:**

The default PostUp directive routes DNS queries for the configured domain through the VPN tunnel. The default PostDown directive reverts those DNS settings when the tunnel closes. These directives require systemd-resolved on the client host. Use `-u` to disable both directives.

## Configuration

The script loads defaults from a profile file that you create by copying `wg_defaults.sample`:
```bash
cp wg_defaults.sample ~/.wg_defaults
```

Edit the copied file with your values. The script reads all `DEFAULT_*` variables from this file.

**Configuration keys:**

- `DEFAULT_ENDPOINT_PORT` — Router listening port. Default: `51820`.
- `DEFAULT_ENDPOINT_HOST` — Router hostname or IP address.
- `DEFAULT_ALLOWED_IPS` — Default AllowedIPs for the peer. Default: `0.0.0.0/0`.
- `DEFAULT_DNS` — Default DNS server for client configs.
- `DEFAULT_MTU` — Tunnel MTU value.
- `DEFAULT_PERSISTENT_KEEPALIVE` — Keepalive interval in seconds.
- `DEFAULT_INTERFACE_NAME` — WireGuard interface name on RouterOS. Default: `wg0`.
- `DEFAULT_OUTPUT_DIR` — Directory for generated keys and configs. Default: `./wg-clients`.
- `DEFAULT_GENERATE_PSK` — Generate a PreSharedKey automatically. Set to `true` or `false`.
- `DEFAULT_DNS_DOMAIN` — DNS domain used in PostUp routing rules.
- `DEFAULT_FW_PUBLIC_KEY` — Server public key on the router. Leave blank to generate new keys.

**Config file rules:**

The script validates each line in the config file. Each non-empty, non-comment line must be a `KEY=VALUE` assignment with an uppercase variable name. The script rejects lines that contain shell metacharacters such as `$()`, backticks, `eval`, or `exec`.

## Repository Structure

```
.
├── LICENSE                     # MIT License file
├── README.md                   # This documentation file
├── BACKLOG.md                  # Development requirements and work tracking
│
├── wg_defaults.sample          # Template for user configuration profiles
└── wg_generator.sh             # Main CLI script — generate WireGuard configs and RouterOS peer commands
```

**Default output layout** (created by the script at runtime):
```
./wg-clients/                    # DEFAULT_OUTPUT_DIR
├── keys/                        # Generated private and public key pairs
│   ├── <name>_client_private.key
│   ├── <name>_client_public.key
│   └── server_private.key       # Only when the script generates new server keys
└── conf/                        # Generated WireGuard config files
    └── <name>.conf
```

The key files receive mode `600` after creation. The `<name>` placeholder comes from the `-n` flag or defaults to `Client`.

## Attribution

This project was built using AI-assisted development. I told it what to build and the AI did a lot of typing. Commits with AI contributions are marked appropriately because I will not pretend otherwise.

This is a derivative of [bitcanon/wireguard-tunnel-generator](https://github.com/bitcanon/wireguard-tunnel-generator).
