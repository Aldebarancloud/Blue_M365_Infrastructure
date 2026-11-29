# Run on DC01 in elevated Windows PowerShell 5.1 after DNS role is ready.
# Split DNS limited to two host names, without overriding the public mail domain zone.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -ne 'DC01') { throw 'À exécuter sur DC01.' }
foreach ($hostName in @($c.publicDns.mailHost,$c.publicDns.autodiscoverHost)) {
  if ($hostName -like '*.example.com' -or $hostName -notlike "*.$($c.mailDomain)") { throw "Nom DNS public non valide : $hostName" }
  if (-not (Get-DnsServerZone -Name $hostName -ErrorAction SilentlyContinue)) {
    Add-DnsServerPrimaryZone -Name $hostName -ReplicationScope Domain | Out-Null
  }
  $record = Get-DnsServerResourceRecord -ZoneName $hostName -Name '@' -RRType A -ErrorAction SilentlyContinue
  if (-not $record) { Add-DnsServerResourceRecordA -ZoneName $hostName -Name '@' -IPv4Address $c.exchangeIp | Out-Null }
  elseif (@($record | Where-Object { $_.RecordData.IPv4Address.ToString() -ne $c.exchangeIp }).Count) { throw "Adresse DNS interne existante différente pour $hostName : aucune modification." }
  Write-Host "$hostName -> $($c.exchangeIp) (DNS AD seulement)"
}
