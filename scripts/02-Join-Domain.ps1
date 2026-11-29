# Run separately on SYNC01 and EXCH01 in an elevated Windows PowerShell 5.1.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -notin @('SYNC01', 'EXCH01')) { throw 'À exécuter sur SYNC01 ou EXCH01.' }
$expectedIp = if ($env:COMPUTERNAME -eq 'SYNC01') { $c.connectIp } else { $c.exchangeIp }
if (-not (Get-NetIPAddress -AddressFamily IPv4 | Where-Object IPAddress -EQ $expectedIp)) { throw 'Vérifier l’adresse privée et la configuration Azure DHCP de la VM.' }
if (-not (Resolve-DnsName -Name $c.adDomain -Type SOA -ErrorAction SilentlyContinue)) { throw 'DNS AD indisponible : vérifier DC01 et les paramètres DNS du VNet, puis redémarrer la VM.' }
if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
  if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $c.adDomain) { throw 'La VM appartient déjà à un autre domaine.' }
  Write-Host 'Déjà membre du domaine.'; return
}
$credential = Get-Credential -Message "Compte autorisé à joindre le domaine $($c.adDomain)"
Add-Computer -DomainName $c.adDomain -Credential $credential -Restart -Force
