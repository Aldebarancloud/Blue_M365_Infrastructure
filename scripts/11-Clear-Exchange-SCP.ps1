# Run in elevated Exchange Management Shell on EXCH01 after public + internal DNS cutover.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$DnsCutoverVerified)
$ErrorActionPreference = 'Stop'
if ($env:COMPUTERNAME -ne 'EXCH01' -or -not $DnsCutoverVerified -or -not (Get-Command Get-ClientAccessService -ErrorAction SilentlyContinue)) { throw 'Lancer dans EMS sur EXCH01 après vérification de toutes les boîtes et des DNS.' }
Get-ClientAccessService -Identity $env:COMPUTERNAME | Set-ClientAccessService -AutoDiscoverServiceInternalUri $null
Write-Host 'SCP Autodiscover interne supprimé : les clients de domaine consulteront DNS Microsoft 365.'
