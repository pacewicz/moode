#!/bin/bash
#
# moOde Bluetooth Speaker Automation Script
# Connects to Bluetooth speaker, checks status/battery, and switches audio sink
# Usage: ./bt-speaker-control.sh <MAC|NAME> [connect|disconnect|status|battery]
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MOODE_UTIL_DIR="/var/www/util"
ALSA_PLUGIN_PATH="/etc/alsa/conf.d"
BT_CONFIG_FILE="$ALSA_PLUGIN_PATH/btstream.conf"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1"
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

# Check if running as moode user or with sudo
check_permissions() {
    if [[ $EUID -eq 0 ]]; then
        # Running as root, switch to moode user for most operations
        MOODE_USER="moode"
        if id "$MOODE_USER" &>/dev/null; then
            SU_CMD="sudo -u $MOODE_USER"
        else
            error "moode user not found"
            exit 1
        fi
    else
        SU_CMD=""
    fi
}

# Find device by name or MAC
find_device() {
    local target="$1"
    local devices
    
    # Try to find by MAC first
    if [[ "$target" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]]; then
        devices=$(echo -e "devices Paired\nquit" | bluetoothctl 2>/dev/null | grep "^Device" | grep "$target")
    else
        # Search by name
        devices=$(echo -e "devices Paired\nquit" | bluetoothctl 2>/dev/null | grep "^Device" | grep -i "$target")
    fi
    
    if [[ -z "$devices" ]]; then
        # Try all devices if not found in paired
        devices=$(echo -e "devices\nquit" | bluetoothctl 2>/dev/null | grep "^Device" | grep -i "$target")
    fi
    
    echo "$devices"
}

# Scan for devices
scan_devices() {
    log "Scanning for devices (10 seconds)..."
    $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -s >/dev/null 2>&1
}

# Pair with device
pair_device() {
    local mac="$1"
    local name="$2"
    
    log "Pairing with $name ($mac)..."
    
    # Initialize controller if needed
    $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -i >/dev/null 2>&1
    
    # Pair using blu-control.sh
    if $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -P "$mac" >/dev/null 2>&1; then
        sleep 2
        log "Successfully paired with $name"
        return 0
    else
        error "Failed to pair with $name"
        return 1
    fi
}

# Get device MAC from devices list
get_device_mac() {
    local devices="$1"
    local target="$2"
    
    echo "$devices" | while read -r line; do
        if [[ -n "$target" ]]; then
            if echo "$line" | grep -q -i "$target"; then
                echo "$line" | awk '{print $2}'
                return
            fi
        else
            echo "$line" | awk '{print $2}'
            return
        fi
    done
}

# Check device connection status
get_connection_status() {
    local mac="$1"
    local status
    
    status=$(echo -e "info $mac\nquit" | bluetoothctl 2>/dev/null | grep "Connected:" | awk '{print $2}')
    echo "$status"
}

# Get device battery level using D-Bus
get_battery_level() {
    local mac="$1"
    local battery=""
    
    # Convert MAC to D-Bus path format
    local dbus_path="/org/bluez/hci0/dev_${mac//:/_}"
    
    # Try D-Bus method first (more reliable)
    if command -v gdbus >/dev/null 2>&1; then
        battery=$(gdbus call --system --dest org.bluez --object-path "$dbus_path" \
            --method org.freedesktop.DBus.Properties.Get org.bluez.Battery1 Percentage 2>/dev/null)
        
        if [[ $? -eq 0 && -n "$battery" ]]; then
            # Extract hex value and convert to decimal
            battery=$(echo "$battery" | grep -o "0x[0-9a-fA-F]*" | xargs -I{} printf "%d\n" {} 2>/dev/null)
            if [[ -n "$battery" && "$battery" =~ ^[0-9]+$ ]]; then
                echo "$battery"
                return
            fi
        fi
    fi
    
    # Fallback to bluetoothctl method
    battery=$(echo -e "info $mac\nquit" | bluetoothctl 2>/dev/null | grep "Battery:" | awk '{print $2}')
    
    if [[ -n "$battery" ]]; then
        echo "$battery"
    else
        # Try upower if available
        if command -v upower >/dev/null 2>&1; then
            local device_path=$(upower -e | grep "$mac" | head -1)
            if [[ -n "$device_path" ]]; then
                battery=$(upower -i "$device_path" 2>/dev/null | grep "percentage" | awk '{print $2}' | sed 's/%//')
                echo "$battery"
            else
                echo "N/A"
            fi
        else
            echo "N/A"
        fi
    fi
}

# Connect to Bluetooth device (with auto-pairing)
connect_device() {
    local mac="$1"
    local name="$2"
    
    log "Connecting to $name ($mac)..."
    
    # Initialize controller if needed
    $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -i >/dev/null 2>&1
    
    # Check if device is paired
    local paired_devices=$(echo -e "devices Paired\nquit" | bluetoothctl 2>/dev/null | grep "^Device" | grep "$mac")
    
    if [[ -z "$paired_devices" ]]; then
        log "Device not paired, attempting to pair first..."
        if ! pair_device "$mac" "$name"; then
            error "Pairing failed, cannot connect"
            return 1
        fi
        sleep 2
    fi
    
    # Connect to device
    if $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -C "$mac" >/dev/null 2>&1; then
        sleep 2
        local status=$(get_connection_status "$mac")
        if [[ "$status" == "yes" ]]; then
            log "Successfully connected to $name"
            return 0
        else
            error "Failed to connect to $name"
            return 1
        fi
    else
        error "Connection command failed for $name"
        return 1
    fi
}

# Disconnect from Bluetooth device
disconnect_device() {
    local mac="$1"
    local name="$2"
    
    log "Disconnecting from $name ($mac)..."
    
    if $SU_CMD $MOODE_UTIL_DIR/blu-control.sh -d "$mac" >/dev/null 2>&1; then
        log "Successfully disconnected from $name"
        return 0
    else
        error "Failed to disconnect from $name"
        return 1
    fi
}

# Switch audio output to Bluetooth
switch_to_bluetooth() {
    local mac="$1"
    local name="$2"
    
    log "Switching audio output to Bluetooth speaker ($name)..."
    
    # Update btstream.conf with device MAC
    if [[ -f "$BT_CONFIG_FILE" ]]; then
        $SU_CMD sed -i "/device/c\\device \"$mac\"" "$BT_CONFIG_FILE"
    else
        error "Bluetooth config file not found: $BT_CONFIG_FILE"
        return 1
    fi
    
    # Use moode's setAudioOut function via PHP
    if $SU_CMD php -r "
        require_once '/var/www/inc/session.php';
        require_once '/var/www/inc/audio.php';
        phpSession('open');
        \$_SESSION['audioout'] = 'Bluetooth';
        setAudioOut('Bluetooth');
        phpSession('close');
    " 2>/dev/null; then
        log "Audio output switched to Bluetooth"
        return 0
    else
        error "Failed to switch audio output"
        return 1
    fi
}

# Switch audio output to Local
switch_to_local() {
    log "Switching audio output to Local..."
    
    # Use moode's setAudioOut function via PHP
    if $SU_CMD php -r "
        require_once '/var/www/inc/session.php';
        require_once '/var/www/inc/audio.php';
        phpSession('open');
        \$_SESSION['audioout'] = 'Local';
        setAudioOut('Local');
        phpSession('close');
    " 2>/dev/null; then
        log "Audio output switched to Local"
        return 0
    else
        error "Failed to switch audio output to Local"
        return 1
    fi
}

# Show device status
show_status() {
    local mac="$1"
    local name="$2"
    local status
    local battery
    
    status=$(get_connection_status "$mac")
    battery=$(get_battery_level "$mac")
    
    echo "=== Bluetooth Speaker Status ==="
    echo "Name: $name"
    echo "MAC: $mac"
    echo "Status: ${status:-Unknown}"
    echo "Battery: ${battery:-N/A}%"
    echo "==============================="
    
    if [[ "$status" == "yes" ]]; then
        return 0
    else
        return 1
    fi
}

# Main function
main() {
    local target="$1"
    local action="${2:-status}"
    
    if [[ -z "$target" ]]; then
        echo "Usage: $0 <MAC|NAME> [connect|disconnect|status|battery|pair|scan]"
        echo ""
        echo "Actions:"
        echo "  connect   - Connect to device (auto-pairs if needed) and switch audio output"
        echo "  disconnect - Disconnect from device and switch to local audio"
        echo "  status    - Show connection status and battery level"
        echo "  battery   - Show battery level only"
        echo "  pair      - Pair with device only"
        echo "  scan      - Scan for discoverable devices"
        echo ""
        echo "Examples:"
        echo "  $0 'JBL Flip 6' connect"
        echo "  $0 AA:BB:CC:DD:EE:FF status"
        echo "  $0 my-speaker battery"
        echo "  $0 AA:BB:CC:DD:EE:FF pair"
        echo "  $0 scan"
        exit 1
    fi
    
    check_permissions
    
    # Special handling for scan command
    if [[ "$action" == "scan" ]]; then
        scan_devices
        echo ""
        echo "Discovered devices:"
        local devices=$(find_device "")
        if [[ -z "$devices" ]]; then
            echo "No devices found"
        else
            echo "$devices"
        fi
        exit 0
    fi
    
    # Find the device
    local devices=$(find_device "$target")
    if [[ -z "$devices" ]]; then
        if [[ "$action" == "pair" || "$action" == "connect" ]]; then
            warn "Device '$target' not found. Scanning for devices..."
            scan_devices
            echo ""
            local devices=$(find_device "$target")
            if [[ -z "$devices" ]]; then
                error "Device '$target' still not found after scanning. Make sure it's discoverable."
                exit 1
            fi
        else
            error "Device '$target' not found. Make sure it's paired or discoverable."
            exit 1
        fi
    fi
    
    # Get device MAC and name
    local mac=$(echo "$devices" | head -1 | awk '{print $2}')
    local name=$(echo "$devices" | head -1 | cut -d' ' -f3-)
    
    if [[ -z "$mac" ]]; then
        error "Could not determine device MAC address"
        exit 1
    fi
    
    log "Found device: $name ($mac)"
    
    # Execute action
    case "$action" in
        "connect")
            if connect_device "$mac" "$name"; then
                switch_to_bluetooth "$mac" "$name"
                show_status "$mac" "$name"
            else
                exit 1
            fi
            ;;
        "disconnect")
            disconnect_device "$mac" "$name"
            switch_to_local
            ;;
        "pair")
            pair_device "$mac" "$name"
            ;;
        "status")
            show_status "$mac" "$name"
            ;;
        "battery")
            local battery=$(get_battery_level "$mac")
            echo "Battery: ${battery:-N/A}%"
            ;;
        *)
            error "Unknown action: $action"
            echo "Valid actions: connect, disconnect, status, battery, pair, scan"
            exit 1
            ;;
    esac
}

# Run main function with all arguments
main "$@"
