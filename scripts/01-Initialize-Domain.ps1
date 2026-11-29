# Run as the local administrator on DC01 in an elevated Windows PowerShell 5.1.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -ne 'DC01') { throw 'À exécuter uniquement sur DC01.' }
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
if ((Get-CimInstance Win32_ComputerSystem).DomainRole -lt 4) {
  $dsrm = Read-Host 'Mot de passe de restauration Active Directory (DSRM)' -AsSecureString
  Install-ADDSForest -DomainName $c.adDomain -DomainNetbiosName $c.netbiosName -InstallDns -SafeModeAdministratorPassword $dsrm -Force
  # Promotion restarts the computer. Rerun this script after reconnecting.
  return
}
$dcInterface = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $c.dcIp -ErrorAction Stop | Select-Object -First 1 -ExpandProperty InterfaceIndex
Set-DnsClientServerAddress -InterfaceIndex $dcInterface -ServerAddresses $c.dcIp
$domain = Get-ADDomain
if ($domain.DNSRoot -ne $c.adDomain) { throw "Domaine présent : $($domain.DNSRoot), attendu : $($c.adDomain)." }
$forest = Get-ADForest
if ($forest.UPNSuffixes -notcontains $c.mailDomain) { Set-ADForest -UPNSuffixes @{ Add = $c.mailDomain } }
if (-not (Get-DnsServerForwarder -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq '168.63.129.16' })) {
  Add-DnsServerForwarder -IPAddress '168.63.129.16' | Out-Null
}
$ouDn = "OU=DemoUsers,$($domain.DistinguishedName)"
if (-not (Get-ADOrganizationalUnit -Identity $ouDn -ErrorAction SilentlyContinue)) {
  New-ADOrganizationalUnit -Name 'DemoUsers' -Path $domain.DistinguishedName -ProtectedFromAccidentalDeletion $true | Out-Null
}
Write-Host "Domaine prêt : $($c.adDomain). DNS : $(Resolve-DnsName login.microsoftonline.com -Type A | Select-Object -First 1 -ExpandProperty IPAddress)"
