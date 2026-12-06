# 1) Skip the profile check
Enable-PSRemoting -SkipNetworkProfileCheck -Force

# 2) Make sure the firewall rule exists on ALL profiles (temporary; home LAN)
New-NetFirewallRule -DisplayName "WinRM HTTP 5985" -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Allow -Profile Any -Enabled True
New-NetFirewallRule -DisplayName "WinRM HTTPS 5986" -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow -Profile Any -Enabled True

# 3) Ensure the service/listener are up
Set-Service WinRM -StartupType Automatic
Start-Service WinRM
winrm enumerate winrm/config/listener
Get-NetTCPConnection -LocalPort 5985 -State Listen
