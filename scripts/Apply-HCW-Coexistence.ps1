# Run in Exchange Management Shell on EXCH01 after HCW Full and before migration.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CoexistenceDomain,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
$demoUsers = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
if ($env:COMPUTERNAME -ne 'EXCH01' -or -not (Get-Command Update-EmailAddressPolicy -ErrorAction SilentlyContinue)) { throw 'Lancer dans EMS sur EXCH01.' }
if ($CoexistenceDomain -notmatch '^[a-z0-9-]+\.mail\.onmicrosoft\.com$') { throw 'Saisir le domaine de coexistence réel affiché par HCW.' }
Update-EmailAddressPolicy -Identity 'BlueDemoMailPolicy'
foreach ($item in $demoUsers) {
  $alias = $item.Alias
  $m = Get-Mailbox -Identity $alias
  $proxy = "smtp:$alias@$CoexistenceDomain"
  if (@($m.EmailAddresses | Where-Object { $_.ToString().ToLowerInvariant() -eq $proxy.ToLowerInvariant() }).Count -ne 1) {
    throw "Proxy de coexistence absent pour $alias : vérifier HCW, la stratégie puis la synchronisation Entra."
  }
  Write-Host "Proxy de coexistence OK : $proxy"
}
