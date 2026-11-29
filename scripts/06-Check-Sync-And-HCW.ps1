# Run in elevated Windows PowerShell 5.1 on SYNC01 before starting HCW.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
$demoUsers = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
if ($env:COMPUTERNAME -ne 'SYNC01') { throw 'À exécuter sur SYNC01.' }
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $c.adDomain) { throw 'SYNC01 doit être joint au domaine.' }
Import-Module ActiveDirectory
$ou = "OU=DemoUsers,$((Get-ADDomain).DistinguishedName)"
$found = @(Get-ADUser -SearchBase $ou -SearchScope Subtree -Filter * -Properties UserPrincipalName,Enabled | Select-Object Name,SamAccountName,UserPrincipalName,Enabled,DistinguishedName)
foreach ($item in $demoUsers) {
  $expectedDn = "OU=$($item.OuName),$ou"
  if (-not ($found | Where-Object { $_.SamAccountName -eq $item.Alias -and $_.Enabled -and $_.DistinguishedName -like "*,$expectedDn" })) {
    throw "Compte $($item.Alias) absent ou non activé dans l'OU métier $($item.OuName)."
  }
}
$found | Select-Object Name,SamAccountName,UserPrincipalName,Enabled
foreach ($hostName in @('EXCH01.' + $c.adDomain, 'login.microsoftonline.com', 'graph.microsoft.com')) {
  if (-not (Test-NetConnection -ComputerName $hostName -Port 443 -InformationLevel Quiet)) { throw "HTTPS indisponible vers $hostName" }
}
$adSync = Get-Service ADSync -ErrorAction SilentlyContinue
if (-not $adSync -or $adSync.Status -ne 'Running') { throw 'Installer/configurer Entra Connect Sync (assistant Microsoft), puis relancer ce contrôle.' }
Import-Module ADSync
$scheduler = Get-ADSyncScheduler
if (-not $scheduler.SyncCycleEnabled) { throw 'Cycle de synchronisation désactivé.' }
Start-ADSyncSyncCycle -PolicyType Delta | Out-Null
Write-Host 'Contrôles locaux OK. Vérifier les objets synchronisés dans Entra, puis lancer HCW sur SYNC01 : https://aka.ms/hybridwizard'
