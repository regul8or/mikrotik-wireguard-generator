# MikroTik WireGuard Tunnel Generator (Improved Edition)

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Bash](https://img.shields.io/badge/Bash-4.0%2B-brightgreen.svg)](https://www.gnu.org/software/bash/)

A lightweight Bash script for generating WireGuard client configurations and MikroTik RouterOS peer commands. Designed for road-warrior setups (e.g., mobile devices connecting to a home router), it supports dynamic clients, QR code generation, PreSharedKeys (PSK), and optional DNS hooks via PostUp/PostDown directives.

This project is a heavily modified derivative of [bitcanon/wireguard-tunnel-generator](https://github.com/bitcanon/wireguard-tunnel-generator), with enhancements tailored for MikroTik users and improved usability. It was built using AI-assisted development with Grok.

## Features

- **Client Config Generation**: Creates `.conf` files for WireGuard clients (compatible with Android, iOS, Ubuntu, macOS apps).
- **MikroTik RouterOS Integration**: Outputs ready-to-paste commands for adding peers to your WireGuard interface (supports `name=`, `responder=yes` for dynamic/mobile clients).
- **QR Code Support**: Generates ANSI (terminal) and PNG QR codes for easy mobile import (via `qrencode`).
- **PreSharedKey (PSK)**: Optional auto-generation or manual input for extra security.
- **DNS Hooks**: Includes PostUp/PostDown directives for systemd-resolved (e.g., Ubuntu) to prioritize VPN DNS and route specific domains.
- **Configurable Defaults**: Load sensitive/personal settings (e.g., server public key, endpoint) from a profile file to avoid hardcoding.
- **Validation & Safety**: IP/CIDR checks, verbose mode, secure key storage (chmod 600).
- **Full/Split Tunnel**: Defaults to full-tunnel (0.0.0.0/0) but customizable.
- **Error Handling**: Graceful fallbacks for missing dependencies (e.g., skips QR if `qrencode` absent).

Tested on Ubuntu 24.04, macOS, and compatible with MikroTik RouterOS 7.x.

## Installation

### Dependencies
- **Required**:
  - `wireguard-tools` (for `wg genkey`, `wg pubkey`, `wg genpsk`).
- **Optional** (with fallbacks):
  - `qrencode`: For QR code generation (install via `sudo apt install qrencode` on Ubuntu).
  - `ipcalc`: For advanced IP validation (falls back to regex if missing; `sudo apt install ipcalc`).

No additional packages needed — the script is pure Bash.

### Setup
1. Clone the repo:
   ```
   git clone https://github.com/regul8or/mikrotik-wireguard-generator.git
   cd mikrotik-wireguard-generator
   chmod +x wg_generator.sh
   ```
2. (Optional) Create a config profile (copy `wg_defaults.sample` to `~/.wg_defaults` and edit):
   ```
   cp wg_defaults.sample ~/.wg_defaults
   nano ~/.wg_defaults  # Edit your defaults (e.g., DEFAULT_FW_PUBLIC_KEY)
   ```

## Usage

Run the script with options and a client IP/CIDR:
```
./wg_generator.sh [options] <client_ip_cidr>
```

### Options
- `-a <subnets,...>`: Allowed IPs (default: 0.0.0.0/0 for full tunnel).
- `-d <dns,...>`: DNS servers (default: 1.1.1.1).
- `-D <domain>`: DNS domain for routing in PostUp (default: sweet.home).
- `-e <host[:port]>`: Endpoint (default: regul8or.me:51820).
- `-n <name>`: Client/peer name (default: Client; sets RouterOS peer name).
- `-p <pubkey>`: Server public key (if omitted, generates new).
- `-P <postdown>`: Custom PostDown command.
- `-r`: Enable responder=yes for RouterOS peer (for dynamic clients).
- `-s <psk>`: PreSharedKey (generates if enabled in defaults).
- `-u`: Disable PostUp/PostDown directives.
- `-U <postup>`: Custom PostUp command.
- `-v`: Verbose mode.
- `-c <file>`: Load defaults from config file (e.g., ~/.wg_defaults).
- `-h`: Show help.

### Examples

1. **Basic Client (Full Tunnel, Auto-PSK)**:
   ```
   ./wg_generator.sh -n android-phone -c ~/.wg_defaults -r 10.112.17.10/32
   ```
   - Outputs: `.conf` file, QR codes, RouterOS peer command.
   - Scan QR with WireGuard app on mobile.

2. **Custom DNS Hooks (Split DNS for .home Domain)**:
   ```
   ./wg_generator.sh -n ubuntu-notebook -D sweet.home -r 10.112.17.11/32
   ```
   - Adds PostUp: Routes `sweet.home` queries via VPN DNS.

3. **Split Tunnel (No PostUp)**:
   ```
   ./wg_generator.sh -a "10.112.17.0/24,192.168.1.0/24" -u -n macbook 10.112.17.12/32
   ```
   - No DNS hooks; only tunnels specific subnets.

4. **Verbose with Custom PSK**:
   ```
   ./wg_generator.sh -v -s "your-manual-psk" -n test-client 10.112.17.13/32
   ```
   - Shows debug output; uses provided PSK.

Outputs are stored in `./wg-clients` (or your `DEFAULT_OUTPUT_DIR`):
- `conf/<name>.conf`: Client config.
- `conf/<name>.conf.png`: QR PNG.
- `keys/<name>_client_*.key`: Private/public keys.

## Configuration Profile

Use a profile file to store defaults (e.g., `~/.wg_defaults`) and load with `-c`. Example contents:
```
DEFAULT_ENDPOINT_PORT=51820
DEFAULT_ENDPOINT_HOST="sweethome.com"
DEFAULT_ALLOWED_IPS="0.0.0.0/0"  # Full tunnel
DEFAULT_DNS="1.1.1.1"
DEFAULT_MTU=1420
DEFAULT_PERSISTENT_KEEPALIVE=25
DEFAULT_INTERFACE_NAME="wg0"
DEFAULT_OUTPUT_DIR="./wg-clients"
DEFAULT_GENERATE_PSK=true
DEFAULT_DNS_DOMAIN="sweet.home"
DEFAULT_FW_PUBLIC_KEY=""
```

This keeps sensitive info (keys, hosts) out of the script — ideal for version control.

## Troubleshooting

- **No QR?** Install `qrencode` or check path.
- **Invalid IP?** Ensure CIDR format (e.g., /32 for single IP).
- **DNS Issues?** Verify PostUp/PostDown (requires systemd-resolved; test with `resolvectl status` after connect).
- **MikroTik Errors?** Paste the generated command into RouterOS terminal; ensure interface exists.
- Logs: Use `-v` for debug.

## Attribution

This script is a heavily modified derivative of [bitcanon/wireguard-tunnel-generator](https://github.com/bitcanon/wireguard-tunnel-generator), licensed under MIT. Key enhancements include:
- MikroTik RouterOS peer commands with `responder=yes`.
- PSK generation.
- QR code support.
- Configurable profiles and DNS hooks.
- Improved validation and error handling.

This project was built using AI-assisted development with Grok. I told it what to build and the AI did a lot of typing. Commits with AI contributions are marked appropriately because I'm not going to pretend otherwise.

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.