<?php
/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2014 The moOde audio player project / Tim Curtis
 * 
 * Bluetooth Speaker Automation API
 * Provides RESTful endpoints for Bluetooth speaker management
 */

require_once __DIR__ . '/inc/common.php';
require_once __DIR__ . '/inc/session.php';
require_once __DIR__ . '/inc/audio.php';
require_once __DIR__ . '/inc/sql.php';

// Set content type to JSON
header('Content-Type: application/json');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type');

// Handle preflight OPTIONS request
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    exit(0);
}

class BluetoothAPI {
    private $dbh;
    
    public function __construct() {
        $this->dbh = sqlConnect();
        phpSession('open');
    }
    
    public function __destruct() {
        phpSession('close');
    }
    
    /**
     * Get all Bluetooth devices (paired, connected, discovered)
     */
    public function getDevices($type = 'all') {
        $devices = [];
        
        switch ($type) {
            case 'paired':
                $result = sysCmd('/var/www/util/blu-control.sh -p');
                break;
            case 'connected':
                $result = sysCmd('/var/www/util/blu-control.sh -c');
                break;
            case 'discovered':
                $result = sysCmd('/var/www/util/blu-control.sh -l');
                break;
            default:
                // Get all paired devices as default
                $result = sysCmd('/var/www/util/blu-control.sh -p');
        }
        
        foreach ($result as $line) {
            if (strpos($line, '**') === 0 && !empty(trim(substr($line, 2)))) {
                $parts = explode(' ', trim(substr($line, 2)), 3);
                if (count($parts) >= 2) {
                    $mac = $parts[0];
                    $name = isset($parts[2]) ? $parts[2] : $parts[1];
                    
                    $device = [
                        'mac' => $mac,
                        'name' => $name,
                        'connected' => $this->isDeviceConnected($mac),
                        'battery' => $this->getBatteryLevel($mac)
                    ];
                    
                    $devices[] = $device;
                }
            }
        }
        
        return $devices;
    }
    
    /**
     * Scan for discoverable devices
     */
    public function scanDevices() {
        sysCmd('/var/www/util/blu-control.sh -s >/dev/null 2>&1');
        sleep(1);
        $result = sysCmd('/var/www/util/blu-control.sh -l');
        
        $devices = [];
        foreach ($result as $line) {
            if (strpos($line, '**') === 0 && !empty(trim(substr($line, 2)))) {
                $parts = explode(' ', trim(substr($line, 2)), 3);
                if (count($parts) >= 2) {
                    $mac = $parts[0];
                    $name = isset($parts[2]) ? $parts[2] : $parts[1];
                    
                    $devices[] = [
                        'mac' => $mac,
                        'name' => $name,
                        'paired' => false,
                        'connected' => false
                    ];
                }
            }
        }
        
        return $devices;
    }
    
    /**
     * Pair with a Bluetooth device
     */
    public function pairDevice($mac) {
        // Initialize controller
        sysCmd('/var/www/util/blu-control.sh -i >/dev/null 2>&1');
        
        // Pair using blu-control.sh
        $result = sysCmd("/var/www/util/blu-control.sh -P \"$mac\"");
        
        // Wait for pairing to complete
        sleep(2);
        
        // Check if device is now paired
        $devices = $this->getDevices('paired');
        foreach ($devices as $device) {
            if ($device['mac'] === $mac) {
                return [
                    'success' => true,
                    'message' => "Successfully paired with {$device['name']}",
                    'device' => $device
                ];
            }
        }
        
        throw new Exception("Failed to pair with device");
    }
    
    /**
     * Connect to a Bluetooth device (with auto-pairing)
     */
    public function connectDevice($mac) {
        // Check if device is paired
        $devices = $this->getDevices('paired');
        $device = null;
        
        foreach ($devices as $d) {
            if ($d['mac'] === $mac) {
                $device = $d;
                break;
            }
        }
        
        // If not paired, try to pair first
        if (!$device) {
            // Try to find in discovered devices
            $discovered = $this->scanDevices();
            foreach ($discovered as $d) {
                if ($d['mac'] === $mac) {
                    $device = $d;
                    break;
                }
            }
            
            if (!$device) {
                throw new Exception("Device not found. Make sure it's discoverable.");
            }
            
            // Try to pair
            $pairResult = $this->pairDevice($mac);
            if (!$pairResult['success']) {
                throw new Exception("Failed to pair with device");
            }
            $device = $pairResult['device'];
        }
        
        // Connect using blu-control.sh
        $result = sysCmd("/var/www/util/blu-control.sh -C \"$mac\"");
        
        // Wait for connection
        sleep(2);
        
        // Check if connected
        if ($this->isDeviceConnected($mac)) {
            // Update btstream.conf with device MAC
            sysCmd("sed -i '/device/c\\device \"$mac\"' " . ALSA_PLUGIN_PATH . '/btstream.conf');
            
            // Switch audio output to Bluetooth
            phpSession('write', 'audioout', 'Bluetooth');
            setAudioOut('Bluetooth');
            
            // Update device info with current status
            $device['connected'] = true;
            $device['battery'] = $this->getBatteryLevel($mac);
            
            return [
                'success' => true,
                'message' => "Connected to {$device['name']}",
                'device' => $device
            ];
        } else {
            throw new Exception("Failed to connect to device");
        }
    }
    
    /**
     * Disconnect from a Bluetooth device
     */
    public function disconnectDevice($mac) {
        $devices = $this->getDevices('connected');
        $device = null;
        
        foreach ($devices as $d) {
            if ($d['mac'] === $mac) {
                $device = $d;
                break;
            }
        }
        
        if (!$device) {
            throw new Exception("Device not connected");
        }
        
        // Disconnect using blu-control.sh
        $result = sysCmd("/var/www/util/blu-control.sh -d \"$mac\"");
        
        // Switch audio output to Local
        phpSession('write', 'audioout', 'Local');
        setAudioOut('Local');
        
        return [
            'success' => true,
            'message' => "Disconnected from {$device['name']}",
            'device' => $device
        ];
    }
    
    /**
     * Get device status
     */
    public function getDeviceStatus($mac) {
        $devices = $this->getDevices('all');
        $device = null;
        
        foreach ($devices as $d) {
            if ($d['mac'] === $mac) {
                $device = $d;
                break;
            }
        }
        
        if (!$device) {
            throw new Exception("Device not found");
        }
        
        return $device;
    }
    
    /**
     * Get audio output status
     */
    public function getAudioOutput() {
        return [
            'output' => $_SESSION['audioout'],
            'device' => $_SESSION['adevname'],
            'cardnum' => $_SESSION['cardnum']
        ];
    }
    
    /**
     * Set audio output
     */
    public function setAudioOutput($output) {
        if (!in_array($output, ['Local', 'Bluetooth'])) {
            throw new Exception("Invalid audio output. Use 'Local' or 'Bluetooth'");
        }
        
        phpSession('write', 'audioout', $output);
        setAudioOut($output);
        
        return [
            'success' => true,
            'message' => "Audio output set to $output",
            'output' => $output
        ];
    }
    
    /**
     * Check if device is connected
     */
    private function isDeviceConnected($mac) {
        $status = sysCmd("echo -e \"info $mac\\nquit\" | bluetoothctl | grep \"Connected:\" | awk '{print \$2}'");
        return isset($status[0]) && trim($status[0]) === 'yes';
    }
    
    /**
     * Get battery level for device using D-Bus
     */
    private function getBatteryLevel($mac) {
        // Convert MAC to D-Bus path format
        $dbus_path = "/org/bluez/hci0/dev_" . str_replace(":", "_", $mac);
        
        // Try D-Bus method first (more reliable)
        $battery = sysCmd("gdbus call --system --dest org.bluez --object-path \"$dbus_path\" --method org.freedesktop.DBus.Properties.Get org.bluez.Battery1 Percentage 2>/dev/null");
        
        if (!empty($battery[0]) && preg_match('/0x[0-9a-fA-F]+/', $battery[0], $matches)) {
            $hex_value = $matches[0];
            $decimal_value = hexdec($hex_value);
            if ($decimal_value >= 0 && $decimal_value <= 100) {
                return $decimal_value;
            }
        }
        
        // Fallback to bluetoothctl method
        $battery = sysCmd("echo -e \"info $mac\\nquit\" | bluetoothctl 2>/dev/null | grep \"Battery:\" | awk '{print \$2}'");
        
        if (!empty($battery[0]) && is_numeric($battery[0])) {
            return (int)$battery[0];
        }
        
        // Try upower if available
        if (file_exists('/usr/bin/upower')) {
            $device_path = sysCmd("upower -e | grep \"$mac\" | head -1");
            if (!empty($device_path[0])) {
                $battery_info = sysCmd("upower -i \"{$device_path[0]}\" | grep \"percentage\" | awk '{print \$2}' | sed 's/%//'");
                if (!empty($battery_info[0]) && is_numeric($battery_info[0])) {
                    return (int)$battery_info[0];
                }
            }
        }
        
        return null;
    }
}

// API Router
try {
    $api = new BluetoothAPI();
    $method = $_SERVER['REQUEST_METHOD'];
    $path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
    $path_parts = explode('/', trim($path, '/'));
    
    // Remove 'bt-api' from path parts
    array_shift($path_parts);
    
    $response = [];
    
    switch ($method) {
        case 'GET':
            if (empty($path_parts[0])) {
                // List devices
                $type = $_GET['type'] ?? 'all';
                $response = $api->getDevices($type);
            } elseif ($path_parts[0] === 'scan') {
                // Scan for devices
                $response = $api->scanDevices();
            } elseif ($path_parts[0] === 'status' && !empty($path_parts[1])) {
                // Get device status
                $response = $api->getDeviceStatus($path_parts[1]);
            } elseif ($path_parts[0] === 'audio') {
                // Get audio output status
                $response = $api->getAudioOutput();
            } else {
                // Get specific device
                $response = $api->getDeviceStatus($path_parts[0]);
            }
            break;
            
        case 'POST':
            $input = json_decode(file_get_contents('php://input'), true);
            
            if ($path_parts[0] === 'pair' && !empty($path_parts[1])) {
                // Pair with device
                $response = $api->pairDevice($path_parts[1]);
            } elseif ($path_parts[0] === 'connect' && !empty($path_parts[1])) {
                // Connect to device
                $response = $api->connectDevice($path_parts[1]);
            } elseif ($path_parts[0] === 'disconnect' && !empty($path_parts[1])) {
                // Disconnect from device
                $response = $api->disconnectDevice($path_parts[1]);
            } elseif ($path_parts[0] === 'audio') {
                // Set audio output
                $output = $input['output'] ?? $_POST['output'] ?? null;
                if ($output) {
                    $response = $api->setAudioOutput($output);
                } else {
                    throw new Exception("Missing 'output' parameter");
                }
            } else {
                throw new Exception("Invalid endpoint");
            }
            break;
            
        default:
            throw new Exception("Method not allowed");
    }
    
    echo json_encode($response, JSON_PRETTY_PRINT);
    
} catch (Exception $e) {
    http_response_code(400);
    echo json_encode([
        'success' => false,
        'error' => $e->getMessage()
    ], JSON_PRETTY_PRINT);
}
?>
