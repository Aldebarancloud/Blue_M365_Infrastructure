# Run on DC01 after 09-Check-Dns-Cutover.ps1 -Verify succeeds.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$PublicCutoverVerified,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -ne 'DC01' -or -not $PublicCutoverVerified) { throw 'Lancer sur DC01 après validation de la bascule DNS publique.' }
$hostName = $c.publicDns.autodiscoverHost
$zone = Get-DnsServerZone -Name $hostName -ErrorAction SilentlyContinue
if (-not $zone) { Write-Host 'Pas de zone Autodiscover interne à retirer.'; return }
$records = @(Get-DnsServerResourceRecord -ZoneName $hostName)
if (@($records | Where-Object { $_.RecordType -notin @('SOA','NS','A') }).Count) { throw 'La zone contient des enregistrements non créés par le lab : ne pas la supprimer.' }
$addresses = @($records | Where-Object RecordType -EQ 'A' | ForEach-Object { $_.RecordData.IPv4Address.ToString() })
if ($addresses.Count -ne 1 -or $addresses[0] -ne $c.exchangeIp) { throw 'Zone DNS interne modifiée : aucune suppression.' }
Remove-DnsServerZone -Name $hostName -Force
Write-Host "Zone interne $hostName retirée ; les clients AD consultent désormais le CNAME public Microsoft 365 via le redirecteur DNS."
