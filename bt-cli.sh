#!/bin/bash
#
# moOde Bluetooth Speaker CLI
# Command-line interface for Bluetooth speaker management
# Usage: bt-cli <command> [options]
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_URL="http://localhost/bt-api.php"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() {
    echo -e "${GREEN}[$(date '+%H:%M:%S')]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

# API call function
api_call() {
    local method="$1"
    local endpoint="$2"
    local data="$3"
    
    if [[ -n "$data" ]]; then
        curl -s -X "$method" "$API_URL/$endpoint" \
             -H "Content-Type: application/json" \
             -d "$data" 2>/dev/null
    else
        curl -s -X "$method" "$API_URL/$endpoint" 2>/dev/null
    fi
}

# Format JSON output
format_output() {
    local json="$1"
    
    if command -v jq >/dev/null 2>&1; then
        echo "$json" | jq .
    else
        echo "$json" | python3 -m json.tool 2>/dev/null || echo "$json"
    fi
}

# List devices
list_devices() {
    local type="${1:-all}"
    log "Listing Bluetooth devices ($type)..."
    
    if [[ "$type" == "scan" ]]; then
        local result=$(api_call "GET" "scan")
    else
        local result=$(api_call "GET" "?type=$type")
    fi
    
    if [[ $? -eq 0 ]]; then
        format_output "$result"
    else
        error "Failed to retrieve devices"
        return 1
    fi
}

# Pair with device
pair_device() {
    local identifier="$1"
    
    if [[ -z "$identifier" ]]; then
        error "Device MAC or name required"
        return 1
    fi
    
    log "Pairing with Bluetooth device: $identifier"
    
    # First, try to find the device by MAC or name
    local devices=$(api_call "GET" "scan")
    local mac=""
    
    if echo "$devices" | grep -q "\"mac\":\"$identifier\""; then
        mac="$identifier"
    else
        # Try to find by name
        mac=$(echo "$devices" | grep -B1 -i "\"name\":\"[^\"]*$identifier[^\"]*\"" | grep "\"mac\"" | cut -d'"' -f4 | head -1)
    fi
    
    if [[ -z "$mac" ]]; then
        error "Device '$identifier' not found. Make sure it's discoverable."
        return 1
    fi
    
    local result=$(api_call "POST" "pair/$mac")
    if [[ $? -eq 0 ]]; then
        format_output "$result"
        
        if echo "$result" | grep -q '"success":true'; then
            log "Successfully paired with device"
        else
            error "Pairing failed"
            return 1
        fi
    else
        error "Failed to pair with device"
        return 1
    fi
}

# Connect to device
connect_device() {
    local identifier="$1"
    
    if [[ -z "$identifier" ]]; then
        error "Device MAC or name required"
        return 1
    fi
    
    log "Connecting to Bluetooth device: $identifier"
    
    # First, try to find the device by MAC or name
    local devices=$(api_call "GET" "?type=all")
    local mac=""
    
    if echo "$devices" | grep -q "\"mac\":\"$identifier\""; then
        mac="$identifier"
    else
        # Try to find by name
        mac=$(echo "$devices" | grep -B1 -i "\"name\":\"[^\"]*$identifier[^\"]*\"" | grep "\"mac\"" | cut -d'"' -f4 | head -1)
    fi
    
    if [[ -z "$mac" ]]; then
        # Try scanning for the device
        warn "Device '$identifier' not found in paired devices. Scanning..."
        local scan_result=$(api_call "GET" "scan")
        mac=$(echo "$scan_result" | grep -B1 -i "\"name\":\"[^\"]*$identifier[^\"]*\"" | grep "\"mac\"" | cut -d'"' -f4 | head -1)
        
        if [[ -z "$mac" ]]; then
            error "Device '$identifier' not found. Make sure it's discoverable."
            return 1
        fi
    fi
    
    local result=$(api_call "POST" "connect/$mac")
    if [[ $? -eq 0 ]]; then
        format_output "$result"
        
        if echo "$result" | grep -q '"success":true'; then
            log "Successfully connected and switched audio output"
        else
            error "Connection failed"
            return 1
        fi
    else
        error "Failed to connect to device"
        return 1
    fi
}

# Disconnect from device
disconnect_device() {
    local identifier="$1"
    
    if [[ -z "$identifier" ]]; then
        error "Device MAC or name required"
        return 1
    fi
    
    log "Disconnecting from Bluetooth device: $identifier"
    
    # Find the device
    local devices=$(api_call "GET" "?type=connected")
    local mac=""
    
    if echo "$devices" | grep -q "\"mac\":\"$identifier\""; then
        mac="$identifier"
    else
        mac=$(echo "$devices" | grep -B1 -i "\"name\":\"[^\"]*$identifier[^\"]*\"" | grep "\"mac\"" | cut -d'"' -f4 | head -1)
    fi
    
    if [[ -z "$mac" ]]; then
        error "Device '$identifier' not found in connected devices"
        return 1
    fi
    
    local result=$(api_call "POST" "disconnect/$mac")
    if [[ $? -eq 0 ]]; then
        format_output "$result"
        
        if echo "$result" | grep -q '"success":true'; then
            log "Successfully disconnected and switched to local audio"
        else
            error "Disconnection failed"
            return 1
        fi
    else
        error "Failed to disconnect from device"
        return 1
    fi
}

# Show device status
show_status() {
    local identifier="$1"
    
    if [[ -z "$identifier" ]]; then
        # Show audio output status
        log "Audio output status:"
        local result=$(api_call "GET" "audio")
        format_output "$result"
        return 0
    fi
    
    log "Getting device status: $identifier"
    
    # Find the device
    local devices=$(api_call "GET" "?type=all")
    local mac=""
    
    if echo "$devices" | grep -q "\"mac\":\"$identifier\""; then
        mac="$identifier"
    else
        mac=$(echo "$devices" | grep -B1 -i "\"name\":\"[^\"]*$identifier[^\"]*\"" | grep "\"mac\"" | cut -d'"' -f4 | head -1)
    fi
    
    if [[ -z "$mac" ]]; then
        error "Device '$identifier' not found"
        return 1
    fi
    
    local result=$(api_call "GET" "status/$mac")
    if [[ $? -eq 0 ]]; then
        format_output "$result"
    else
        error "Failed to get device status"
        return 1
    fi
}

# Set audio output
set_audio_output() {
    local output="$1"
    
    if [[ -z "$output" ]]; then
        error "Audio output required (Local/Bluetooth)"
        return 1
    fi
    
    if [[ "$output" != "Local" && "$output" != "Bluetooth" ]]; then
        error "Invalid audio output. Use 'Local' or 'Bluetooth'"
        return 1
    fi
    
    log "Setting audio output to: $output"
    
    local data="{\"output\":\"$output\"}"
    local result=$(api_call "POST" "audio" "$data")
    
    if [[ $? -eq 0 ]]; then
        format_output "$result"
        
        if echo "$result" | grep -q '"success":true'; then
            log "Audio output set to $output"
        else
            error "Failed to set audio output"
            return 1
        fi
    else
        error "Failed to set audio output"
        return 1
    fi
}

# Show help
show_help() {
    cat << EOF
moOde Bluetooth Speaker CLI

USAGE:
    bt-cli <command> [options]

COMMANDS:
    list [type]           List Bluetooth devices
                          type: all, paired, connected, discovered, scan (default: all)
    
    pair <identifier>     Pair with device
                          identifier: MAC address or device name
    
    connect <identifier>  Connect to device and switch audio output (auto-pairs if needed)
                          identifier: MAC address or device name
    
    disconnect <identifier> Disconnect from device and switch to local audio
    
    status [identifier]   Show device status or audio output status
                          identifier: MAC address or device name (optional)
    
    audio <output>        Set audio output
                          output: Local or Bluetooth
    
    help                  Show this help message

EXAMPLES:
    bt-cli list scan                    # Scan for discoverable devices
    bt-cli list paired                   # List paired devices
    bt-cli pair "JBL Flip 6"            # Pair by name
    bt-cli pair AA:BB:CC:DD:EE:FF       # Pair by MAC
    bt-cli connect "JBL Flip 6"          # Connect by name (auto-pairs)
    bt-cli connect AA:BB:CC:DD:EE:FF     # Connect by MAC
    bt-cli status "JBL Flip 6"           # Show device status
    bt-cli disconnect "JBL Flip 6"       # Disconnect
    bt-cli audio Local                   # Switch to local audio
    bt-cli audio Bluetooth                # Switch to Bluetooth audio

EOF
}

# Main function
main() {
    local command="$1"
    
    case "$command" in
        "list")
            list_devices "$2"
            ;;
        "pair")
            pair_device "$2"
            ;;
        "connect")
            connect_device "$2"
            ;;
        "disconnect")
            disconnect_device "$2"
            ;;
        "status")
            show_status "$2"
            ;;
        "audio")
            set_audio_output "$2"
            ;;
        "help"|"-h"|"--help")
            show_help
            ;;
        *)
            error "Unknown command: $command"
            echo ""
            show_help
            exit 1
            ;;
    esac
}

# Check if curl is available
if ! command -v curl >/dev/null 2>&1; then
    error "curl is required but not installed"
    exit 1
fi

# Run main function
main "$@"
