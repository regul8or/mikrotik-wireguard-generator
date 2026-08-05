#!/bin/bash
set -euo pipefail

# =====================================================================
# WireGuard Tunnel Generator
# Based on: https://github.com/bitcanon/wireguard-tunnel-generator
# Enhancements: Config variables, PSK support, RouterOS peer output (with name & responder),
#               robust QR detection, full validation, IPv6, error handling, PostUp/PostDown.
# Usage: See -h output.
# Dependencies: wireguard-tools (wg), qrencode (for QR), ipcalc (fallback to basic check)
# This project was built using AI-assisted development with Grok
# =====================================================================

# Load defaults from config file if provided

# Internal vars
VERBOSE=0
HAS_QR=false
HAS_IPCALC=false
FW_PUBLIC_KEY=""
FW_PRIVATE_KEY=""
CLIENT_NAME=""
CLIENT_IP=""
ALLOWED_IPS=""
DNS_SERVERS=""
ENDPOINT_HOST=""
ENDPOINT_PORT=""
PSK=""
RESPONDER=false
ENABLE_POSTUP=true
DNS_DOMAIN=""
CUSTOM_POSTUP=""
CUSTOM_POSTDOWN=""

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Validate config file for security (B.2)
validate_config_file() {
    local cfg="$1"
    if [ ! -f "$cfg" ]; then return 0; fi

    # Check for dangerous shell patterns: command substitution, backticks, or direct execution keywords
    if grep -qE '(\$\(|\`|eval\s*\(|exec\s*\()' "$cfg"; then
        echo -e "${RED}Error: Security violation in config file '$cfg'.${NC}" >&2
        echo -e "${RED}Config files must contain simple KEY=VALUE assignments only.${NC}" >&2
        exit 1
    fi

    # Ensure all non-comment lines look like variable assignments
    while IFS= read -r line || [ -n "$line" ]; do
        # Skip empty lines and comments
        [[ -z "${line// }" ]] && continue
        [[ "$line" =~ ^[[:space:]]*# ]] && continue

        if [[ ! "$line" =~ ^[[:space:]]*[A-Z_]+= ]]; then
            echo -e "${RED}Error: Invalid line in config file '$cfg': $line${NC}" >&2
            echo -e "${RED}Lines must be comments or simple KEY=VALUE assignments.${NC}" >&2
            exit 1
        fi
    done < "$cfg"
}

# Verify an existing WireGuard configuration (B.3)
verify_wg_config() {
    local cfg="$1"
    if [ ! -f "$cfg" ]; then
        echo -e "${RED}Error: File '$cfg' not found.${NC}" >&2
        exit 1
    fi

    local errors=0

    # Structural Check
    if ! grep -q "\[Interface\]" "$cfg"; then
        echo -e "${RED}Error: Missing [Interface] section.${NC}" >&2
        ((errors++))
    fi
    if ! grep -q "\[Peer\]" "$cfg"; then
        echo -e "${RED}Error: Missing [Peer] section.${NC}" >&2
        ((errors++))
    fi

    # Key Validation (Base64 length 44)
    local pk=$(grep "^PrivateKey =" "$cfg" | cut -d'=' -f2 | tr -d ' "')
    if [[ -n "$pk" && ! "$pk" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
        echo -e "${RED}Error: Invalid PrivateKey format.${NC}" >&2
        ((errors++))
    fi

    local pub=$(grep "^PublicKey =" "$cfg" | cut -d'=' -f2 | tr -d ' "')
    if [[ -n "$pub" && ! "$pub" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
        echo -e "${RED}Error: Invalid PublicKey format.${NC}" >&2
        ((errors++))
    fi

    # Network Validation
    local addr=$(grep "^Address =" "$cfg" | cut -d'=' -f2 | tr -d ' "')
    if [[ -n "$addr" ]] && ! validate_ip_cidr "$addr"; then
        echo -e "${RED}Error: Invalid Address IP/CIDR: $addr${NC}" >&2
        ((errors++))
    fi

    local alips=$(grep "^AllowedIPs =" "$cfg" | cut -d'=' -f2 | tr -d ' "')
    if [[ -n "$alips" ]]; then
        # AllowedIPs can be a comma-separated list; check each one
        IFS=',' read -ra ADDR_ARRAY <<< "$alips"
        for i in "${ADDR_ARRAY[@]}"; do
            if ! validate_ip_cidr "$i"; then
                echo -e "${RED}Error: Invalid AllowedIPs entry: $i${NC}" >&2
                ((errors++))
            fi
        done
    fi

    # Endpoint check
    local end=$(grep "^Endpoint =" "$cfg" | cut -d'=' -f2 | tr -d ' "')
    if [[ -n "$end" && ! "$end" =~ .+: ]]; then
        echo -e "${RED}Error: Invalid Endpoint format (expected host:port).${NC}" >&2
        ((errors++))
    fi

    if [ $errors -eq 0 ]; then
        echo -e "${GREEN}Configuration '$cfg' is valid.${NC}"
        return 0
    else
        echo -e "${RED}Configuration '$cfg' has $errors error(s).${NC}" >&2
        return 1
    fi
}

# Dependency check
check_deps() {
    command -v wg >/dev/null 2>&1 || { echo -e "${RED}Error: 'wg' (wireguard-tools) not found. Install it.${NC}"; exit 1; }
    if command -v qrencode >/dev/null 2>&1; then
        HAS_QR=true
    else
        echo -e "${YELLOW}Warning: 'qrencode' not found (tried 'which qrencode'). QR code generation disabled.${NC}"
        HAS_QR=false
    fi
    if command -v ipcalc >/dev/null 2>&1; then
        HAS_IPCALC=true
    else
        HAS_IPCALC=false
        echo -e "${YELLOW}Warning: 'ipcalc' not found. Using basic IP validation.${NC}"
    fi
}

# Verbose print
vprint() {
    if [ "$VERBOSE" -eq 1 ]; then
        echo -e "${YELLOW}[DEBUG]${NC} $1" >&2
    fi
}

# Validate IP/CIDR
validate_ip_cidr() {
    local ip_cidr=$1
    if [ "$HAS_IPCALC" = true ]; then
        ipcalc -cs "$ip_cidr" >/dev/null 2>&1
        return $?
    else
        # Basic regex check (IPv4/IPv6 CIDR)
        if [[ $ip_cidr =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]] || [[ $ip_cidr =~ ^([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}/[0-9]{1,3}$ ]]; then
            return 0
        fi
        return 1
    fi
}

# Parse args
while getopts "a:d:D:e:n:p:P:rs:uU:vc:Vh" opt; do
    case $opt in
        a) ALLOWED_IPS="$OPTARG" ;;
        d) DNS_SERVERS="$OPTARG" ;;
        D) DNS_DOMAIN="$OPTARG" ;;
        e) ENDPOINT_HOST_PORT="$OPTARG"
           IFS=':' read -r ENDPOINT_HOST ENDPOINT_PORT <<< "$ENDPOINT_HOST_PORT" ;;
        h) echo "Usage: $0 [options] <client_ip_cidr>"
           echo "Options:"
           echo "  -a <subnets,...>  Allowed IPs (default: $DEFAULT_ALLOWED_IPS)"
           echo "  -d <dns,...>      DNS servers (default: $DEFAULT_DNS)"
           echo "  -D <domain>       DNS domain for routing (default: $DEFAULT_DNS_DOMAIN)"
           echo "                    Used in PostUp to route DNS queries for this domain through VPN"
           echo "  -e <host[:port]>  Endpoint (default: $DEFAULT_ENDPOINT_HOST:$DEFAULT_ENDPOINT_PORT)"
           echo "  -n <name>         Client/peer name (default: 'Client'; sets RouterOS peer name)"
           echo "  -p <pubkey>       Server public key (if omitted, generates new server keys)"
           echo "  -P <postdown>     Custom PostDown command (overrides default)"
           echo "  -r                Enable responder=yes for RouterOS peer (for dynamic/mobile clients)"
           echo "  -s <psk>          PreSharedKey (optional; generates if -generate_psk=true)"
           echo "  -u                Disable PostUp/PostDown directives"
           echo "  -U <postup>       Custom PostUp command (overrides default)"
           echo "  -v                Verbose mode"
           echo "  -c <file>         Load defaults from config file (e.g., ~/.wg_defaults)"
           echo "  -V <file>         Verify an existing WireGuard config file"
           echo "  -h                This help"
           echo ""
           echo "Default PostUp sets DNS routing and revert on disconnect."
           exit 0 ;;
        n) CLIENT_NAME="$OPTARG" ;;
        p) FW_PUBLIC_KEY="$OPTARG" ;;
        P) CUSTOM_POSTDOWN="$OPTARG" ;;
        r) RESPONDER=true ;;
        s)
            echo -e "${YELLOW}Warning: Providing PSK on the command line may expose it in process listings (ps aux) and shell history.${NC}" >&2
            PSK="$OPTARG"
            ;;
        u) ENABLE_POSTUP=false ;;
        U) CUSTOM_POSTUP="$OPTARG" ;;
        v) VERBOSE=1 ;;
        c) CONFIG_FILE="$OPTARG" ;;
        V)
           verify_wg_config "$OPTARG"
           exit 0 ;;
        *) echo "Invalid option: -$OPTARG" >&2; exit 1 ;;
    esac
done
shift $((OPTIND-1))

# Load config if provided
if [ -n "$CONFIG_FILE" ] && [ -f "$CONFIG_FILE" ]; then
    validate_config_file "$CONFIG_FILE"
    echo -e "Loading config from $CONFIG_FILE"
    source "$CONFIG_FILE"
    vprint "Loaded config from $CONFIG_FILE"
fi

# CRITICAL: Call check_deps HERE, after parsing
check_deps

CLIENT_IP="$1"
if [ -z "$CLIENT_IP" ]; then
    echo -e "${RED}Error: Client IP/CIDR required (e.g., 10.112.17.2/32).${NC}" >&2
    exit 1
fi

if ! validate_ip_cidr "$CLIENT_IP"; then
    echo -e "${RED}Error: Invalid client IP/CIDR: $CLIENT_IP${NC}" >&2
    exit 1
fi

# Override with sourced defaults if not set via flags
ALLOWED_IPS=${ALLOWED_IPS:-"$DEFAULT_ALLOWED_IPS"}
DNS_SERVERS=${DNS_SERVERS:-"$DEFAULT_DNS"}
DNS_DOMAIN=${DNS_DOMAIN:-"$DEFAULT_DNS_DOMAIN"}
ENDPOINT_PORT=${ENDPOINT_PORT:-"$DEFAULT_ENDPOINT_PORT"}
ENDPOINT_HOST=${ENDPOINT_HOST:-"$DEFAULT_ENDPOINT_HOST"}
FW_PUBLIC_KEY=${FW_PUBLIC_KEY:-"$DEFAULT_FW_PUBLIC_KEY"}

# Defaults
CLIENT_NAME=${CLIENT_NAME:-"Client"}
# Sanitize client name to prevent directory traversal (A.5)
CLIENT_NAME=$(echo "$CLIENT_NAME" | sed 's/[^a-zA-Z0-9._-]/_/g')

if [ -z "$ENDPOINT_HOST" ] || [ -z "$ENDPOINT_PORT" ]; then
    echo -e "${RED}Error: Endpoint host and port must be specified (via -e or config).${NC}" >&2
    exit 1
fi
ENDPOINT="${ENDPOINT_HOST}:$ENDPOINT_PORT"

# Set DEFAULT_OUTPUT_DIR with fallback
DEFAULT_OUTPUT_DIR=${DEFAULT_OUTPUT_DIR:-"./wg-clients"}

# Directories with fallback
KEY_DIR="${DEFAULT_OUTPUT_DIR}/keys"
CONF_DIR="${DEFAULT_OUTPUT_DIR}/conf"

# Directories
mkdir -p "$KEY_DIR" "$CONF_DIR"
vprint "Output dirs: $KEY_DIR, $CONF_DIR"

# Server keys (if not provided)
GENERATE_SERVER=false
if [ -z "$FW_PUBLIC_KEY" ]; then
    vprint "Generating server keys..."
    FW_PRIVATE_KEY=$(wg genkey)
    FW_PUBLIC_KEY=$(echo "$FW_PRIVATE_KEY" | wg pubkey)
    GENERATE_SERVER=true
    echo -e "${GREEN}Generated server public key: $FW_PUBLIC_KEY${NC}"
    echo -e "${YELLOW}Store this securely on your router!${NC}"
fi

# Client keys
vprint "Generating client keys..."
CLIENT_PRIVATE_KEY=$(wg genkey)
CLIENT_PUBLIC_KEY=$(echo "$CLIENT_PRIVATE_KEY" | wg pubkey)

# PSK
if [ -n "$PSK" ]; then
    vprint "Using provided PSK."
elif [ "$DEFAULT_GENERATE_PSK" = true ]; then
    vprint "Generating PSK..."
    PSK=$(wg genpsk)
    echo -e "${GREEN}Generated PSK: $PSK${NC}"
fi

# Prepare PostUp/PostDown if enabled
POSTUP_LINE=""
POSTDOWN_LINE=""

if [ "$ENABLE_POSTUP" = true ]; then
    if [ -n "$CUSTOM_POSTUP" ]; then
        POSTUP_LINE="PostUp = $CUSTOM_POSTUP"
        vprint "Using custom PostUp: $CUSTOM_POSTUP"
    else
        # Default PostUp: Set DNS routing domain for split DNS
        POSTUP_LINE="PostUp = resolvectl domain %i $DNS_DOMAIN ~$DNS_DOMAIN; resolvectl default-route %i true"
        vprint "Using default PostUp for DNS domain: $DNS_DOMAIN"
    fi
    
    if [ -n "$CUSTOM_POSTDOWN" ]; then
        POSTDOWN_LINE="PostDown = $CUSTOM_POSTDOWN"
        vprint "Using custom PostDown: $CUSTOM_POSTDOWN"
    else
        # Default PostDown: Revert DNS settings
        POSTDOWN_LINE="PostDown = resolvectl revert %i"
        vprint "Using default PostDown: revert DNS"
    fi
fi

# Build client config
CONF_FILE="$CONF_DIR/${CLIENT_NAME}.conf"
cat > "$CONF_FILE" << EOF
[Interface]
PrivateKey = $CLIENT_PRIVATE_KEY
Address = $CLIENT_IP
DNS = $DNS_SERVERS
MTU = $DEFAULT_MTU
${POSTUP_LINE:+$POSTUP_LINE}
${POSTDOWN_LINE:+$POSTDOWN_LINE}

[Peer]
PublicKey = $FW_PUBLIC_KEY
${PSK:+PresharedKey = $PSK}
AllowedIPs = $ALLOWED_IPS
Endpoint = $ENDPOINT
PersistentKeepalive = $DEFAULT_PERSISTENT_KEEPALIVE
EOF

# QR Code - Robust with existence check
if [ "$HAS_QR" = true ] && [ -f "$CONF_FILE" ] && [ -s "$CONF_FILE" ]; then
    # ANSI in terminal
    if cat "$CONF_FILE" | qrencode -t ansiutf8; then
        :
    else
        echo -e "${YELLOW}Warning: ANSI QR failed (conf may be invalid).${NC}"
    fi
    
    # PNG file
    if qrencode -o "${CONF_FILE}.png" < "$CONF_FILE"; then
        echo -e "${GREEN}QR code generated: ${CONF_FILE}.png${NC}"
    else
        echo -e "${YELLOW}Warning: PNG QR failed (check PNG libs: sudo apt install libpng16-16).${NC}"
    fi
else
    echo -e "${YELLOW}Skipping QR: HAS_QR=$HAS_QR, conf exists? $([ -f "$CONF_FILE" ] && echo yes || echo no)${NC}"
fi

echo -e "${GREEN}Client config: $CONF_FILE${NC}"

# RouterOS Peer Config
PEER_ID=$(echo "$CLIENT_PUBLIC_KEY" | cut -c1-8)
ROS_CMD="/interface wireguard peers add interface=$DEFAULT_INTERFACE_NAME \
name=\"$CLIENT_NAME\" \
public-key=\"$CLIENT_PUBLIC_KEY\" \
allowed-address=$CLIENT_IP \
${PSK:+preshared-key=\"$PSK\"} \
${RESPONDER:+responder=yes} \
comment=\"Mobile peer ($PEER_ID)\" \
persistent-keepalive=25s"

echo -e "\n${GREEN}=== RouterOS Peer Add Command (paste into terminal) ===${NC}"
echo "$ROS_CMD"
echo

# Optional: Server interface config if generated
if [ "$GENERATE_SERVER" = true ]; then
    echo -e "${YELLOW}=== RouterOS Server Interface Setup (run once) ===${NC}"
    echo "/interface wireguard add name=$DEFAULT_INTERFACE_NAME listen-port=$DEFAULT_ENDPOINT_PORT mtu=$DEFAULT_MTU private-key=\"$FW_PRIVATE_KEY\""
    echo "/ip address add address=10.112.17.1/24 interface=$DEFAULT_INTERFACE_NAME"
    echo -e "${YELLOW}Then add the peer command above.${NC}\n"
fi

# Store keys securely
echo "$CLIENT_PRIVATE_KEY" > "${KEY_DIR}/${CLIENT_NAME}_client_private.key"
echo "$CLIENT_PUBLIC_KEY" > "${KEY_DIR}/${CLIENT_NAME}_client_public.key"
if [ "$GENERATE_SERVER" = true ]; then
    echo "$FW_PRIVATE_KEY" > "${KEY_DIR}/server_private.key"
fi
find "$KEY_DIR" -type f -exec chmod 600 {} +
echo -e "${YELLOW}Keys stored in $KEY_DIR (chmod 600 applied).${NC}"

# Display PostUp/PostDown info
if [ "$ENABLE_POSTUP" = true ]; then
    echo -e "\n${GREEN}=== DNS Configuration ===${NC}"
    echo "The generated config includes PostUp/PostDown directives for DNS routing."
    echo "PostUp will route '$DNS_DOMAIN' queries through VPN DNS: $DNS_SERVERS"
    echo "PostDown will revert DNS settings when disconnecting."
    echo -e "${YELLOW}Note: These directives require systemd-resolved (Ubuntu 18.04+).${NC}"
fi

exit 0
