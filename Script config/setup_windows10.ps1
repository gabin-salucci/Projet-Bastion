Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name "fDenyTSConnections" -Value 0
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name "UserAuthentication" -Value 1

netsh advfirewall firewall set rule group="bureau à distance" new enable=Yes

$Username = "guacuser"
$Password = ConvertTo-SecureString "Guac@Win10!" -AsPlainText -Force

if (-not (Get-LocalUser -Name $Username -ErrorAction SilentlyContinue)) {
    New-LocalUser -Name $Username -Password $Password -FullName "Guacamole User" -PasswordNeverExpires
    Add-LocalGroupMember -Group "Utilisateurs du Bureau à distance" -Member $Username
}

Write-Host "Configuration terminée ! IP : 192.168.139.160 | Port RDP : 3389 | User : guacuser / Guac@Win10!"
