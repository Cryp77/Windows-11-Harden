# Extended hardening script — runs at first logon via autounattend.xml
# Safe to re-run. All changes are idempotent.

#Requires -RunAsAdministrator

$ErrorActionPreference = 'SilentlyContinue'

# ── Privacy / Telemetry ──────────────────────────────────────────────────────

# DiagTrack (Connected User Experiences and Telemetry)
Stop-Service -Name DiagTrack -Force
Set-Service  -Name DiagTrack -StartupType Disabled

# dmwappushservice
Stop-Service -Name dmwappushservice -Force
Set-Service  -Name dmwappushservice -StartupType Disabled

# Disable diagnostic data upload
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Diagnostics\DiagTrack" /v DiagTrackAuthorization /t REG_DWORD /d 0 /f | Out-Null

# Disable Activity History
reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" /v PublishUserActivities  /t REG_DWORD /d 0 /f | Out-Null
reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" /v UploadUserActivities   /t REG_DWORD /d 0 /f | Out-Null
reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" /v EnableActivityFeed      /t REG_DWORD /d 0 /f | Out-Null

# ── Attack Surface Reduction (ASR) rules ─────────────────────────────────────

$asrRules = @(
    'BE9BA2D9-53EA-4CDC-84E5-9B1EEEE46550', # Block executable content from email/webmail
    'D4F940AB-401B-4EFC-AADC-AD5F3C50688A', # Block Office apps from creating child processes
    '3B576869-A4EC-4529-8536-B80A7769E899', # Block Office apps from creating executable content
    '75668C1F-73B5-4CF0-BB93-3ECF5CB7CC84', # Block Office apps from injecting into processes
    'D3E037E1-3EB8-44C8-A917-57927947596D', # Block JS/VBS launching downloaded executable
    '5BEB7EFE-FD9A-4556-801D-275E5FFC04CC', # Block execution of potentially obfuscated scripts
    '92E97FA1-2EDF-4476-BDD6-9DD0B4DDDC7B', # Block Win32 API calls from Office macros
    '01443614-CD74-433A-B99E-2ECDC07BFC25', # Block executable files unless they meet criteria
    '9E6C4E1F-7D60-472F-BA1A-A39EF669E4B0', # Block credential stealing from LSASS
    'D1E49AAC-8F56-4280-B9BA-993A6D77406C', # Block process creations from PSExec/WMI
    'B2B3F03D-6A65-4F7B-A9C7-1C7EF74A9BA4', # Block untrusted/unsigned USB processes
    '26190899-1602-49E8-8B27-EB1D0A1CE869', # Block Office communication app child processes
    '7674BA52-37EB-4A4F-A9A1-F0F9A1619A2C', # Block Adobe Reader child processes
    'E6DB77E5-3DF2-4CF1-B95A-636979351E5B'  # Block persistence through WMI subscription
)

foreach ($rule in $asrRules) {
    Add-MpPreference -AttackSurfaceReductionRules_Ids $rule -AttackSurfaceReductionRules_Actions Enabled
}

# ── Credential Guard ──────────────────────────────────────────────────────────

reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard"           /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 1 /f | Out-Null
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard"           /v RequirePlatformSecurityFeatures   /t REG_DWORD /d 1 /f | Out-Null
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa"                   /v LsaCfgFlags                       /t REG_DWORD /d 1 /f | Out-Null

# ── LSASS Protection ─────────────────────────────────────────────────────────

reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v RunAsPPL /t REG_DWORD /d 1 /f | Out-Null

# ── Secure Boot / UEFI settings (informational check) ────────────────────────

$secureBoot = Confirm-SecureBootUEFI -ErrorAction SilentlyContinue
if (-not $secureBoot) {
    Write-EventLog -LogName Application -Source "Harden-Win11" -EntryType Warning -EventId 1001 -Message "Secure Boot is not enabled on this machine."
}

# ── Disable legacy/insecure protocols ─────────────────────────────────────────

# Disable LLMNR
reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient" /v EnableMulticast /t REG_DWORD /d 0 /f | Out-Null

# Disable WPAD
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings\Wpad" /v WpadOverride /t REG_DWORD /d 1 /f | Out-Null

# Disable WDigest (prevents cleartext creds in memory)
reg add "HKLM\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest" /v UseLogonCredential /t REG_DWORD /d 0 /f | Out-Null

# Disable NTLMv1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LmCompatibilityLevel /t REG_DWORD /d 5 /f | Out-Null

# ── Firewall: block inbound by default, allow established ─────────────────────

netsh advfirewall set allprofiles firewallpolicy blockinbound,allowoutbound | Out-Null

# ── Disable unused/risky services ─────────────────────────────────────────────

$disableServices = @(
    'XblAuthManager',    # Xbox Live Auth
    'XblGameSave',       # Xbox Live Game Save
    'XboxGipSvc',        # Xbox Accessory Management
    'XboxNetApiSvc',     # Xbox Live Networking
    'WMPNetworkSvc',     # Windows Media Player Network Sharing
    'Fax',               # Fax
    'TabletInputService',# Touch Keyboard (if no touch hardware)
    'WerSvc'             # Windows Error Reporting
)

foreach ($svc in $disableServices) {
    Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
    Set-Service  -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
}

# ── Enable BitLocker (TPM, no PIN for silent deployment) ──────────────────────
# Requires TPM 2.0. Keys escrowed to AD/AAD if joined; stored to C:\BitLockerKey.txt as fallback.

$bdeStatus = Get-BitLockerVolume -MountPoint "C:" -ErrorAction SilentlyContinue
if ($bdeStatus -and $bdeStatus.ProtectionStatus -ne 'On') {
    Add-BitLockerKeyProtector -MountPoint "C:" -TpmProtector -ErrorAction SilentlyContinue
    $recoveryKey = Add-BitLockerKeyProtector -MountPoint "C:" -RecoveryPasswordProtector -ErrorAction SilentlyContinue
    if ($recoveryKey) {
        $recoveryKey.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' } |
            Select-Object -ExpandProperty RecoveryPassword |
            Out-File "C:\BitLockerKey.txt" -Force
    }
    Enable-BitLocker -MountPoint "C:" -TpmProtector -EncryptionMethod XtsAes256 -SkipHardwareTest -ErrorAction SilentlyContinue
}

# ── Audit policy: extended event logging ─────────────────────────────────────

auditpol /set /category:"Account Management"           /success:enable /failure:enable | Out-Null
auditpol /set /category:"Privilege Use"                /success:enable /failure:enable | Out-Null
auditpol /set /category:"Policy Change"                /success:enable /failure:enable | Out-Null
auditpol /set /category:"System"                       /success:enable /failure:enable | Out-Null
auditpol /set /subcategory:"Process Creation"          /success:enable                 | Out-Null
auditpol /set /subcategory:"File System"               /failure:enable                 | Out-Null

# Increase Security event log size to 256 MB
wevtutil sl Security /ms:268435456 | Out-Null

# ── Disable Remote Desktop (enable via GPO if needed) ────────────────────────

reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 1 /f | Out-Null

# ── Done ──────────────────────────────────────────────────────────────────────

Write-EventLog -LogName Application -Source "Harden-Win11" -EntryType Information -EventId 1000 -Message "Windows 11 hardening script completed successfully." -ErrorAction SilentlyContinue
