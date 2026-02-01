# moOde Bluetooth Speaker Automation

This repository contains two approaches for automating Bluetooth speaker connections and audio sink management in moOde audio player.

## Approach 1: Standalone Script (SSH Automation)

### Files
- `bt-speaker-control.sh` - Complete standalone script for SSH automation

### Features
- Connect/disconnect Bluetooth speakers by MAC address or name
- Pair with devices (auto-pairs during connection if needed)
- Check connection status and battery level using D-Bus
- Automatically switch audio output between Local and Bluetooth
- Works entirely via SSH without web interface
- Handles both paired and discovered devices
- Scan for discoverable devices

### Usage Examples

```bash
# Scan for discoverable devices
./bt-speaker-control.sh scan

# Connect to speaker by name and switch audio output (auto-pairs if needed)
./bt-speaker-control.sh "JBL Flip 6" connect

# Connect by MAC address
./bt-speaker-control.sh AA:BB:CC:DD:EE:FF connect

# Pair with device only
./bt-speaker-control.sh "JBL Flip 6" pair

# Check status and battery level
./bt-speaker-control.sh "JBL Flip 6" status

# Check battery only
./bt-speaker-control.sh "JBL Flip 6" battery

# Disconnect and switch back to local audio
./bt-speaker-control.sh "JBL Flip 6" disconnect
```

### Installation
```bash
# Copy to moOde system
sudo cp bt-speaker-control.sh /usr/local/bin/
sudo chmod +x /usr/local/bin/bt-speaker-control.sh

# Or run from current directory
./bt-speaker-control.sh --help
```

## Approach 2: moOde Integration (Refactored)

### Files
- `www/bt-api.php` - RESTful API for Bluetooth management
- `bt-cli.sh` - Command-line interface using the API

### Features
- RESTful API endpoints for Bluetooth management
- Command-line interface with JSON output
- Pair with devices and auto-pair during connection
- Better integration with moOde's session management
- Supports all moOde audio output modes
- Proper error handling and status reporting
- Battery level detection using D-Bus

### API Endpoints

```
GET  /bt-api.php              - List all devices
GET  /bt-api.php?type=paired - List paired devices
GET  /bt-api.php?type=connected - List connected devices
GET  /bt-api.php/scan         - Scan for discoverable devices
GET  /bt-api.php/{mac}        - Get device status
POST /bt-api.php/pair/{mac}   - Pair with device
POST /bt-api.php/connect/{mac} - Connect to device (auto-pairs)
POST /bt-api.php/disconnect/{mac} - Disconnect from device
GET  /bt-api.php/audio        - Get audio output status
POST /bt-api.php/audio        - Set audio output
```

### CLI Usage Examples

```bash
# Scan for discoverable devices
./bt-cli.sh list scan

# List paired devices
./bt-cli.sh list paired

# Pair with device
./bt-cli.sh pair "JBL Flip 6"

# Connect to device (auto-pairs if needed)
./bt-cli.sh connect "JBL Flip 6"

# Check status
./bt-cli.sh status "JBL Flip 6"

# Set audio output
./bt-cli.sh audio Bluetooth
./bt-cli.sh audio Local

# Disconnect
./bt-cli.sh disconnect "JBL Flip 6"
```

### Installation

1. Copy API file to moOde web directory:
```bash
sudo cp www/bt-api.php /var/www/
sudo chown www-data:www-data /var/www/bt-api.php
```

2. Copy CLI script:
```bash
sudo cp bt-cli.sh /usr/local/bin/
sudo chmod +x /usr/local/bin/bt-cli.sh
```

## Comparison

| Feature | Standalone Script | Integrated Approach |
|---------|------------------|-------------------|
| SSH Automation | ✅ Excellent | ✅ Good |
| Web Integration | ❌ Limited | ✅ Excellent |
| Error Handling | ✅ Good | ✅ Excellent |
| moOde Integration | ✅ Basic | ✅ Full |
| Dependencies | Minimal | Requires curl |
| JSON Output | ❌ No | ✅ Yes |
| REST API | ❌ No | ✅ Yes |

## Requirements

### Standalone Script
- moOde audio player
- BlueZ and BlueALSA (included with moOde)
- Basic shell utilities (bluetoothctl, sed, php-cli)

### Integrated Approach
- All standalone script requirements
- curl for API calls
- Optional: jq for pretty JSON output

## Security Notes

- Both approaches require appropriate permissions
- The standalone script uses sudo for system operations
- The API should be protected in production environments
- Consider adding authentication for the API endpoints

## Troubleshooting

### Common Issues

1. **Device not found**: Ensure the device is paired or discoverable
2. **Permission denied**: Run with appropriate sudo privileges
3. **Connection fails**: Check Bluetooth service status
4. **Audio doesn't switch**: Verify moOde session management

### Debug Mode

Enable debug output by setting environment variable:
```bash
export DEBUG=1
./bt-speaker-control.sh "JBL Flip 6" status
```

## Integration Examples

### Cron Job for Auto-connection
```bash
# Connect to speaker at 8 AM every day
0 8 * * * /usr/local/bin/bt-speaker-control.sh "JBL Flip 6" connect

# Disconnect at 11 PM
0 23 * * * /usr/local/bin/bt-speaker-control.sh "JBL Flip 6" disconnect
```

### Systemd Service
```ini
[Unit]
Description=Bluetooth Speaker Auto-connection
After=bluetooth.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/bt-speaker-control.sh "JBL Flip 6" connect
User=root

[Install]
WantedBy=multi-user.target
```

### Web Dashboard Integration
```javascript
// Using the integrated API
fetch('/bt-api.php')
  .then(response => response.json())
  .then(devices => {
    console.log('Bluetooth devices:', devices);
  });
```
