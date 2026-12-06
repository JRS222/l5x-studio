#Requires -Version 5.1
<#
.SYNOPSIS
  Read-only hardware/OS/firmware collector for planning a Windows + Linux dual boot.

.DESCRIPTION
  Gathers laptop model, CPU, RAM, GPU, Wi-Fi/Ethernet/Bluetooth/audio chips,
  displays, disks/partitions/free space/shrinkability, BitLocker state,
  UEFI/BIOS mode, Secure Boot, TPM, storage controller mode, boot entries,
  Fast Startup and hibernation state, and more.

  It changes NOTHING. Output is written to the current user's Desktop as
  stremio-laptop-info-<timestamp>.json and .txt.

.NOTES
  Run as Administrator for complete results (the .bat launcher does this).
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$scriptVersion = '1.0'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

$desktop = [Environment]::GetFolderPath('Desktop')
if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) {
    $desktop = Join-Path $env:USERPROFILE 'Desktop'
}
if (-not (Test-Path -LiteralPath $desktop)) {
    New-Item -ItemType Directory -Path $desktop -Force | Out-Null
}

$jsonPath = Join-Path $desktop ("stremio-laptop-info-{0}.json" -f $stamp)
$txtPath  = Join-Path $desktop ("stremio-laptop-info-{0}.txt" -f $stamp)

$info = [ordered]@{}

function Add-Info([string]$key, $value) {
    $info[$key] = $value
}

function Invoke-Safe([scriptblock]$script, $fallback = $null) {
    try {
        & $script
    } catch {
        if ($null -ne $fallback) {
            $fallback
        } else {
            [pscustomobject]@{ error = $_.Exception.Message }
        }
    }
}

function Convert-UInt16Array([object]$arr) {
    if ($null -eq $arr) { return '' }
    $chars = foreach ($n in $arr) {
        if ($n -is [byte] -or $n -is [uint16] -or $n -is [int]) {
            if ($n -gt 0) { [char]$n }
        }
    }
    return (-join $chars).Trim()
}

$chassisNames = @{
    1 = 'Other'; 2 = 'Unknown'; 3 = 'Desktop'; 4 = 'Low Profile Desktop'; 5 = 'Pizza Box'
    6 = 'Mini Tower'; 7 = 'Tower'; 8 = 'Portable'; 9 = 'Laptop'; 10 = 'Notebook'
    11 = 'Hand Held'; 12 = 'Docking Station'; 13 = 'All in One'; 14 = 'Sub Notebook'
    15 = 'Space-saving'; 16 = 'Lunch Box'; 17 = 'Main System Chassis'; 18 = 'Expansion Chassis'
    19 = 'Sub Chassis'; 20 = 'Bus Expansion Chassis'; 21 = 'Peripheral Chassis'
    22 = 'Storage Chassis'; 23 = 'Rack Mount Chassis'; 24 = 'Sealed-Case PC'
    30 = 'Tablet'; 31 = 'Convertible'; 32 = 'Detachable'; 35 = 'Mini PC'; 36 = 'Stick PC'
}

$videoOutputNames = @{
    -2 = 'Uninitialized'; -1 = 'Other'; 0 = 'VGA'; 1 = 'S-Video'; 2 = 'Composite'
    3 = 'Component'; 4 = 'DVI'; 5 = 'HDMI'; 6 = 'LVDS'; 8 = 'D_JPN'; 9 = 'SDI'
    10 = 'DisplayPort External'; 11 = 'DisplayPort Embedded'; 12 = 'UDI External'
    13 = 'UDI Embedded'; 14 = 'SDTV Dongle'; 15 = 'Miracast'; 2147483648 = 'Internal'
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host ''
Write-Host '  Stremio dual-boot laptop information collector' -ForegroundColor Cyan
Write-Host '  ==============================================' -ForegroundColor Cyan
Write-Host "  Runs as administrator : $isAdmin" -ForegroundColor Gray
Write-Host '  Collecting... (read-only, takes ~10-30 seconds)' -ForegroundColor Gray
Write-Host ''

Add-Info 'meta' ([ordered]@{
    scriptVersion    = $scriptVersion
    collectedAt      = (Get-Date).ToString('o')
    computerName     = $env:COMPUTERNAME
    userName         = $env:USERNAME
    isElevated       = $isAdmin
    powerShellVersion = $PSVersionTable.PSVersion.ToString()
    osPlatform       = $env:OS
})

# ---------------------------------------------------------------- system
try {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $se = Get-CimInstance -ClassName Win32_SystemEnclosure
    $chassis = @()
    if ($se.ChassisTypes) {
        foreach ($c in $se.ChassisTypes) {
            $name = $chassisNames[[int]$c]
            if (-not $name) { $name = "Unknown($c)" }
            $chassis += $name
        }
    }
    Add-Info 'system' ([ordered]@{
        manufacturer          = $cs.Manufacturer
        model                 = $cs.Model
        systemFamily          = $cs.SystemFamily
        systemSKU             = $cs.SystemSKUNumber
        systemType            = $cs.SystemType
        chassisTypesRaw       = $se.ChassisTypes
        chassisNames          = $chassis
        totalPhysicalMemoryGB = $(if ($cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 2) } else { $null })
        domainRole            = $cs.DomainRole
    })
} catch {
    Add-Info 'system' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- OS
try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    Add-Info 'os' ([ordered]@{
        caption         = $os.Caption
        version         = $os.Version
        buildNumber     = $os.BuildNumber
        osArchitecture  = $os.OSArchitecture
        installDate     = $os.InstallDate
        lastBootUpTime  = $os.LastBootUpTime
        systemDrive     = $os.SystemDrive
        windowsDir      = $os.WindowsDirectory
        productType     = $os.ProductType
        osLanguage      = $os.OSLanguage
        locale          = $os.Locale
    })
} catch {
    Add-Info 'os' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- firmware / BIOS / Secure Boot / TPM
try {
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $firmwareType = 'Unknown'
    $computerInfo = $null
    try {
        $computerInfo = Get-ComputerInfo -Property BiosFirmwareType, WindowsProductName, WindowsVersion, OsBuildNumber, OsArchitecture, CsManufacturer, CsModel -ErrorAction Stop
        if ($computerInfo.BiosFirmwareType) { $firmwareType = $computerInfo.BiosFirmwareType.ToString() }
    } catch { }

    $bcdCurrent = ''
    try { $bcdCurrent = (& bcdedit /enum '{current}' 2>&1 | Out-String) } catch { }
    if ($firmwareType -eq 'Unknown' -and $bcdCurrent) {
        if ($bcdCurrent -match 'winload\.efi') { $firmwareType = 'Uefi' }
        elseif ($bcdCurrent -match 'winload\.exe') { $firmwareType = 'Bios' }
    }

    $secureBoot = $null
    $secureBootError = $null
    try {
        $secureBoot = Confirm-SecureBootUEFI -ErrorAction Stop
    } catch {
        $secureBootError = $_.Exception.Message
    }
    if ($null -eq $secureBoot) {
        try {
            $sbState = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop
            if ($null -ne $sbState.UEFISecureBootEnabled) {
                $secureBoot = [bool]$sbState.UEFISecureBootEnabled
                $secureBootError = $null
            }
        } catch { }
    }

    $tpm = $null
    try {
        $tpm = Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction Stop |
            Select-Object SpecVersion, IsEnabled_InitialValue, IsActivated_InitialValue, ManufacturerIdTxt, ManufacturerVersion
    } catch {
        try { $tpm = Get-Tpm -ErrorAction Stop | Select-Object TpmPresent, TpmReady, TpmEnabled, TpmActivated, ManufacturerId, ManufacturerVersion } catch { }
    }

    Add-Info 'firmware' ([ordered]@{
        biosManufacturer      = $bios.Manufacturer
        biosVersion           = $bios.SMBIOSBIOSVersion
        biosReleaseDate       = $bios.ReleaseDate
        smbiosMajorVersion    = $bios.SMBIOSMajorVersion
        smbiosMinorVersion    = $bios.SMBIOSMinorVersion
        firmwareType          = $firmwareType
        secureBootEnabled     = $secureBoot
        secureBootError       = $secureBootError
        tpm                   = $tpm
        windowsProductName    = $(if ($computerInfo) { $computerInfo.WindowsProductName } else { $null })
        windowsVersion        = $(if ($computerInfo) { $computerInfo.WindowsVersion } else { $null })
        windowsBuild          = $(if ($computerInfo) { $computerInfo.OsBuildNumber } else { $null })
        bcdCurrent            = $bcdCurrent
    })
} catch {
    Add-Info 'firmware' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- CPU
try {
    $cpus = Get-CimInstance -ClassName Win32_Processor | Select-Object `
        Name, Manufacturer, Description, NumberOfCores, NumberOfLogicalProcessors,
        MaxClockSpeed, CurrentClockSpeed, AddressWidth, DataWidth,
        L2CacheSize, L3CacheSize, VirtualizationFirmwareEnabled,
        SecondLevelAddressTranslationExtensions, VMMonitorModeExtensions
    Add-Info 'cpu' $cpus
} catch {
    Add-Info 'cpu' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- memory
try {
    $modules = Get-CimInstance -ClassName Win32_PhysicalMemory | Select-Object `
        BankLabel, DeviceLocator, Capacity, Speed, ConfiguredClockSpeed,
        Manufacturer, PartNumber, MemoryType, FormFactor
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    Add-Info 'memory' ([ordered]@{
        totalGB = $(if ($cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 2) } else { $null })
        modules = $modules
    })
} catch {
    Add-Info 'memory' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- display / GPU / monitors
try {
    $gpus = Get-CimInstance -ClassName Win32_VideoController | Select-Object `
        Name, VideoProcessor, AdapterRAM, AdapterCompatibility, DriverVersion, DriverDate,
        PNPDeviceID, Status, CurrentHorizontalResolution, CurrentVerticalResolution,
        CurrentRefreshRate, VideoModeDescription, VideoArchitecture, VideoMemoryType

    $monitors = @()
    try {
        $rawMonitors = Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorID
        foreach ($m in $rawMonitors) {
            $monitors += [pscustomobject]@{
                instanceName     = $m.InstanceName
                manufacturer     = Convert-UInt16Array $m.ManufacturerName
                productCode      = Convert-UInt16Array $m.ProductCodeID
                serial           = Convert-UInt16Array $m.SerialNumberID
                friendlyName     = Convert-UInt16Array $m.UserFriendlyName
                yearOfManufacture = $m.YearOfManufacture
                weekOfManufacture = $m.WeekOfManufacture
                active           = $m.Active
            }
        }
    } catch { }

    $connections = @()
    try {
        $rawConns = Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorConnectionParams
        foreach ($c in $rawConns) {
            $tech = [int]$c.VideoOutputTechnology
            $connections += [pscustomobject]@{
                instanceName           = $c.InstanceName
                videoOutputTechnology  = $tech
                videoOutputName        = $(if ($videoOutputNames.ContainsKey($tech)) { $videoOutputNames[$tech] } else { "Unknown($tech)" })
            }
        }
    } catch { }

    Add-Info 'display' ([ordered]@{
        gpus        = $gpus
        monitors    = $monitors
        connections = $connections
    })
} catch {
    Add-Info 'display' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- storage
try {
    $disks = @()
    try {
        $disks = Get-Disk | Select-Object Number, FriendlyName, PartitionStyle, OperationalStatus,
            Size, BusType, HealthStatus, IsBoot, IsSystem, IsReadOnly, Guid
    } catch { }

    $partitions = @()
    try {
        $partitions = Get-Partition | Select-Object DiskNumber, PartitionNumber, DriveLetter,
            Type, Size, Offset, IsBoot, IsSystem, IsActive, IsHidden, GptType
    } catch { }

    $volumes = @()
    try {
        $volumes = Get-Volume | Select-Object DriveLetter, FileSystemLabel, FileSystem,
            DriveType, HealthStatus, Size, SizeRemaining
    } catch { }

    $physicalDisks = @()
    try {
        $physicalDisks = Get-PhysicalDisk | Select-Object FriendlyName, MediaType, BusType,
            Size, HealthStatus, OperationalStatus, SpindleSpeed, FirmwareVersion
    } catch { }

    $diskDrives = @()
    try {
        $diskDrives = Get-CimInstance -ClassName Win32_DiskDrive | Select-Object `
            Model, InterfaceType, MediaType, Size, Partitions, FirmwareRevision,
            PNPDeviceID, Status, Caption
    } catch { }

    $scsiControllers = @()
    try {
        $scsiControllers = Get-CimInstance -ClassName Win32_SCSIController | Select-Object `
            Name, DriverName, Manufacturer, DeviceID, Caption
    } catch { }

    $storagePnp = @()
    try {
        $storagePnp = Get-PnpDevice -Class SCSIAdapter | Select-Object FriendlyName, InstanceId, Status, Problem
    } catch { }

    $bitLocker = @()
    try {
        $bitLocker = Get-BitLockerVolume | Select-Object MountPoint, VolumeStatus, ProtectionStatus,
            EncryptionPercentage, EncryptionMethod, AutoUnlockEnabled
    } catch {
        $bitLocker = @([pscustomobject]@{ error = $_.Exception.Message })
    }

    $bitLockerText = ''
    try { $bitLockerText = (& manage-bde -status 2>&1 | Out-String) } catch { }

    $shrink = $null
    try {
        $shrink = Get-PartitionSupportedSize -DriveLetter C | Select-Object SizeMin, SizeMax
    } catch {
        $shrink = [pscustomobject]@{ error = $_.Exception.Message }
    }

    $cVolume = $null
    try {
        $cVolume = Get-Volume -DriveLetter C | Select-Object DriveLetter, FileSystem,
            Size, SizeRemaining, HealthStatus
    } catch { }

    $esp = @()
    try {
        $esp = Get-Partition | Where-Object { $_.Type -eq 'System' -or $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } |
            Select-Object DiskNumber, PartitionNumber, DriveLetter, Type, Size, GptType
    } catch { }

    Add-Info 'storage' ([ordered]@{
        disks                = $disks
        partitions           = $partitions
        volumes              = $volumes
        physicalDisks        = $physicalDisks
        win32DiskDrives      = $diskDrives
        scsiControllers      = $scsiControllers
        storageAdaptersPnp   = $storagePnp
        efiSystemPartitions  = $esp
        systemVolumeC        = $cVolume
        cVolumeShrinkLimit   = $shrink
        bitLockerVolumes     = $bitLocker
        bitLockerStatusText  = $bitLockerText
    })
} catch {
    Add-Info 'storage' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- network
try {
    $adapters = @()
    try {
        $adapters = Get-NetAdapter -Physical | Select-Object Name, InterfaceDescription, Status,
            LinkSpeed, MacAddress, DriverProvider, DriverVersion, DriverDate, ifIndex, PnPDeviceID
    } catch { }

    $adapterHw = @()
    try {
        $adapterHw = Get-NetAdapterHardwareInfo | Select-Object Name, Bus, Device, Function,
            VendorID, DeviceID, SubsystemID, SubsystemVendorID
    } catch { }

    $netPnp = @()
    try {
        $netPnp = Get-PnpDevice -Class Net | Select-Object FriendlyName, InstanceId, Status, Problem
    } catch { }

    $btPnp = @()
    try {
        $btPnp = Get-PnpDevice -Class Bluetooth | Select-Object FriendlyName, InstanceId, Status, Problem
    } catch { }

    $ipConfig = @()
    try {
        $ipConfig = Get-NetIPConfiguration | Select-Object InterfaceAlias, InterfaceDescription,
            @{Name='IPv4';Expression={$_.IPv4Address.IPAddress}},
            @{Name='Gateway';Expression={$_.IPv4DefaultGateway.NextHop}}
    } catch { }

    Add-Info 'network' ([ordered]@{
        adapters             = $adapters
        adapterHardwareInfo  = $adapterHw
        pnpDevicesClassNet   = $netPnp
        bluetoothDevices     = $btPnp
        ipConfiguration      = $ipConfig
    })
} catch {
    Add-Info 'network' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- audio
try {
    $sounds = @()
    try {
        $sounds = Get-CimInstance -ClassName Win32_SoundDevice | Select-Object `
            Name, Manufacturer, PNPDeviceID, Status, Caption
    } catch { }

    $audioPnp = @()
    try {
        $audioPnp = Get-PnpDevice -Class AudioEndpoint | Select-Object FriendlyName, InstanceId, Status, Problem
    } catch { }

    Add-Info 'audio' ([ordered]@{
        soundDevices       = $sounds
        audioEndpointsPnp  = $audioPnp
    })
} catch {
    Add-Info 'audio' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- input devices
try {
    $inputDevices = @()
    foreach ($cls in @('Keyboard', 'Mouse', 'HIDClass')) {
        try {
            $inputDevices += Get-PnpDevice -Class $cls | Select-Object `
                @{Name='Class';Expression={$cls}}, FriendlyName, InstanceId, Status, Problem
        } catch { }
    }
    Add-Info 'input' $inputDevices
} catch {
    Add-Info 'input' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- battery / power
try {
    $battery = @()
    try {
        $battery = Get-CimInstance -ClassName Win32_Battery | Select-Object `
            Name, EstimatedChargeRemaining, BatteryStatus, DeviceID, Caption
    } catch { }

    $powerCfg = ''
    try { $powerCfg = (& powercfg /a 2>&1 | Out-String) } catch { }

    $hiberboot = $null
    try {
        $hiberboot = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction Stop).HiberbootEnabled
    } catch { }

    Add-Info 'power' ([ordered]@{
        batteries           = $battery
        sleepStatesText     = $powerCfg
        fastStartupHiberbootEnabled = $hiberboot
    })
} catch {
    Add-Info 'power' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- boot configuration
try {
    $bcdAll = ''
    try { $bcdAll = (& bcdedit /enum 2>&1 | Out-String) } catch { }

    $bcdFirmware = ''
    try { $bcdFirmware = (& bcdedit /enum firmware 2>&1 | Out-String) } catch { }

    $bootConfig = @()
    try {
        $bootConfig = Get-CimInstance -ClassName Win32_BootConfiguration | Select-Object `
            Name, Caption, Description, BootDirectory, ScratchDirectory, TempDirectory
    } catch { }

    Add-Info 'boot' ([ordered]@{
        bootConfiguration = $bootConfig
        bcdAll            = $bcdAll
        bcdFirmware       = $bcdFirmware
    })
} catch {
    Add-Info 'boot' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- USB / removable
try {
    $usbDisks = @()
    try {
        $usbDisks = Get-Disk | Where-Object { $_.BusType -eq 'USB' } | Select-Object `
            Number, FriendlyName, Size, PartitionStyle, OperationalStatus, BusType
    } catch { }

    $usbControllers = @()
    try {
        $usbControllers = Get-PnpDevice -Class USB | Select-Object FriendlyName, InstanceId, Status, Problem
    } catch { }

    Add-Info 'usb' ([ordered]@{
        usbDisks       = $usbDisks
        usbControllers = $usbControllers
    })
} catch {
    Add-Info 'usb' ([pscustomobject]@{ error = $_.Exception.Message })
}

# ---------------------------------------------------------------- save output
$json = $info | ConvertTo-Json -Depth 12

try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($jsonPath, $json, $utf8)

    $system = $info['system']
    $osInfo = $info['os']
    $fw = $info['firmware']
    $cpu = @($info['cpu']) | Select-Object -First 1
    $mem = $info['memory']
    $gpus = @(($info['display'].gpus))
    $monitors = @(($info['display'].monitors))
    $adapters = @(($info['network'].adapters))
    $sounds = @(($info['audio'].soundDevices))
    $disks = @(($info['storage'].disks))
    $physicalDisks = @(($info['storage'].physicalDisks))
    $partitions = @(($info['storage'].partitions))
    $volumes = @(($info['storage'].volumes))
    $volC = $info['storage'].systemVolumeC
    $shrinkInfo = $info['storage'].cVolumeShrinkLimit
    $bl = @(($info['storage'].bitLockerVolumes))
    $battery = @(($info['power'].batteries))

    $sbText = 'unknown'
    if ($null -ne $fw.secureBootEnabled) {
        $sbText = [string]$fw.secureBootEnabled
    } elseif ($fw.secureBootError) {
        $sbText = "unknown ($($fw.secureBootError))"
    }

    $tpmText = 'unknown'
    if ($fw.tpm) {
        if ($fw.tpm.SpecVersion) {
            $tpmText = "SpecVersion=$($fw.tpm.SpecVersion) enabled=$($fw.tpm.IsEnabled_InitialValue) activated=$($fw.tpm.IsActivated_InitialValue)"
        } elseif ($null -ne $fw.tpm.TpmPresent) {
            $tpmText = "present=$($fw.tpm.TpmPresent) ready=$($fw.tpm.TpmReady)"
        }
    }

    $cSizeGB = '?'
    $cFreeGB = '?'
    if ($volC -and $volC.Size) {
        $cSizeGB = [math]::Round($volC.Size / 1GB, 1)
        $cFreeGB = [math]::Round($volC.SizeRemaining / 1GB, 1)
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('STREMIO DUAL-BOOT LAPTOP INFORMATION')
    $lines.Add('====================================')
    $lines.Add("Collected: $($info['meta'].collectedAt)")
    $lines.Add("Elevated : $($info['meta'].isElevated)")
    if (-not $info['meta'].isElevated) {
        $lines.Add('WARNING  : not elevated - Secure Boot/TPM/BitLocker/shrink details may be missing.')
    }
    $lines.Add('')
    $lines.Add("Laptop   : $($system.manufacturer) $($system.model)")
    $lines.Add("Chassis  : $($system.chassisNames -join ', ')")
    $lines.Add("BIOS     : $($fw.biosManufacturer) $($fw.biosVersion) ($($fw.biosReleaseDate))")
    $lines.Add("CPU      : $($cpu.Name) ($($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads)")
    $lines.Add("RAM      : $($mem.totalGB) GB")
    foreach ($g in $gpus) {
        $lines.Add("GPU      : $($g.Name) [$($g.PNPDeviceID)] driver=$($g.DriverVersion) mode=$($g.VideoModeDescription)")
    }
    foreach ($mon in ($monitors | Where-Object { $_.active -or $monitors.Count -le 2 })) {
        $lines.Add("Monitor  : $($mon.manufacturer) $($mon.friendlyName) ($($mon.productCode))")
    }
    $lines.Add("OS       : $($osInfo.caption) build $($osInfo.buildNumber), $($osInfo.osArchitecture)")
    $lines.Add("Firmware : $($fw.firmwareType), Secure Boot = $sbText")
    $lines.Add("TPM      : $tpmText")
    $lines.Add('')
    $lines.Add('STORAGE')
    foreach ($d in $disks) {
        $media = ($physicalDisks | Where-Object { $_.FriendlyName -eq $d.FriendlyName } | Select-Object -First 1).MediaType
        $sizeGB = if ($d.Size) { [math]::Round($d.Size / 1GB, 1) } else { '?' }
        $lines.Add("  Disk $($d.Number): $($d.FriendlyName) | ${sizeGB}GB | $($d.PartitionStyle) | $($d.BusType) | media=$media")
    }
    foreach ($p in ($partitions | Sort-Object DiskNumber, PartitionNumber)) {
        $pGB = if ($p.Size) { [math]::Round($p.Size / 1GB, 2) } else { '?' }
        $letter = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { '-' }
        $lines.Add("  part $($p.DiskNumber)-$($p.PartitionNumber): $letter type=$($p.Type) size=${pGB}GB")
    }
    $lines.Add("  C: size=$cSizeGB GB free=$cFreeGB GB")
    if ($shrinkInfo -and $shrinkInfo.SizeMin) {
        $lines.Add("  C: shrinkable down to $([math]::Round($shrinkInfo.SizeMin/1GB,1)) GB (max shrink $([math]::Round(($volC.Size-$shrinkInfo.SizeMin)/1GB,1)) GB)")
    } elseif ($shrinkInfo -and $shrinkInfo.error) {
        $lines.Add("  C: shrink query failed: $($shrinkInfo.error)")
    }
    $blText = @()
    foreach ($b in $bl) {
        if ($b.MountPoint) {
            $blText += "$($b.MountPoint) status=$($b.VolumeStatus) protection=$($b.ProtectionStatus) encrypted=$($b.EncryptionPercentage)%"
        } elseif ($b.error) {
            $blText += "query error: $($b.error)"
        }
    }
    $lines.Add("  BitLocker: $($blText -join ' | ')")
    $lines.Add("  Fast Startup (HiberbootEnabled): $($info['power'].fastStartupHiberbootEnabled)")
    $lines.Add('')
    $lines.Add('NETWORK')
    foreach ($a in $adapters) {
        $lines.Add("  - $($a.InterfaceDescription) [$($a.Status)] driver=$($a.DriverProvider) $($a.DriverVersion) PNP=$($a.PNPDeviceID)")
    }
    $lines.Add('')
    $lines.Add('AUDIO')
    foreach ($s in $sounds) {
        $lines.Add("  - $($s.Name) [$($s.Status)] PNP=$($s.PNPDeviceID)")
    }
    foreach ($bat in $battery) {
        $lines.Add('')
        $lines.Add("Battery  : $($bat.Name) charge=$($bat.EstimatedChargeRemaining)% status=$($bat.BatteryStatus)")
    }
    $lines.Add('')
    $lines.Add("Full details: $jsonPath")
    $lines.Add('')

    [System.IO.File]::WriteAllText($txtPath, ($lines -join "`r`n"), $utf8)
} catch {
    Write-Host "Could not write output files: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host ''
Write-Host '  DONE' -ForegroundColor Green
Write-Host ''
Write-Host "  Details file : $jsonPath" -ForegroundColor White
Write-Host "  Summary file : $txtPath" -ForegroundColor White
Write-Host ''
Write-Host '  Please send back the .json file (or paste the .txt contents).' -ForegroundColor Yellow
Write-Host ''

try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"{0}"' -f $jsonPath) | Out-Null } catch { }
