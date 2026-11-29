# Interactive workstation configuration; run once before deploying Azure resources.
[CmdletBinding()]
param(
  [string]$AdDomain,
  [string]$MailDomain,
  [string]$AuthoritativeZone,
  [string]$SubscriptionId,
  [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json')
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $ConfigPath) { throw "La configuration existe déjà : $ConfigPath. L'éditer directement pour éviter de l'écraser." }
$c = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\config\lab.example.json') -Raw | ConvertFrom-Json
function Read-LabValue([string]$Label, [string]$Current) {
  $answer = Read-Host "$Label [$Current]"
  if ([string]::IsNullOrWhiteSpace($answer)) { return $Current }
  return $answer.Trim().ToLowerInvariant()
}
if (-not $AdDomain) { $AdDomain = Read-LabValue 'Nom du domaine Active Directory' $c.adDomain }
if (-not $MailDomain) { $MailDomain = Read-LabValue 'Domaine SMTP public de démonstration' $c.mailDomain }
if (-not $AuthoritativeZone) { $AuthoritativeZone = Read-LabValue 'Zone DNS publique (OVHcloud ou autre)' $c.publicDns.authoritativeZone }
if (-not $SubscriptionId) { $SubscriptionId = Read-Host 'ID abonnement Azure (GUID)' }
foreach ($name in @($AdDomain, $MailDomain, $AuthoritativeZone)) {
  if ($name -notmatch '^(?=.{4,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$') { throw "Nom DNS invalide : $name" }
}
if ($MailDomain -ne $AuthoritativeZone -and $MailDomain -notlike "*.$AuthoritativeZone") { throw 'Le domaine SMTP doit être la zone publique choisie ou un de ses sous-domaines.' }
if ($SubscriptionId -notmatch '^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$') { throw 'ID abonnement Azure invalide.' }
$c.adDomain = $AdDomain.ToLowerInvariant()
$c.mailDomain = $MailDomain.ToLowerInvariant()
$c.publicDns.authoritativeZone = $AuthoritativeZone.ToLowerInvariant()
$c.publicDns.mailHost = "mail.$($c.mailDomain)"
$c.publicDns.autodiscoverHost = "autodiscover.$($c.mailDomain)"
$c.azure.subscriptionId = $SubscriptionId
$c.demoOusCsv = 'config/demo-ous.csv'
$c.demoUsersCsv = 'config/demo-users.csv'
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
[System.IO.File]::Copy((Join-Path $PSScriptRoot '..\config\demo-ous.example.csv'), (Join-Path $PSScriptRoot '..\config\demo-ous.csv'))
[System.IO.File]::Copy((Join-Path $PSScriptRoot '..\config\demo-users.example.csv'), (Join-Path $PSScriptRoot '..\config\demo-users.csv'))
[System.IO.File]::WriteAllText($ConfigPath, ($c | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
$null = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
Write-Host "Configuration créée : $ConfigPath. Adapter config/demo-ous.csv et config/demo-users.csv si besoin, puis renseigner le MX Microsoft 365."
