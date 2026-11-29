# Run on SYNC01 in Windows PowerShell 5.1 with ExchangeOnlineManagement module.
# HCW must already have created an ExchangeRemoteMove endpoint.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$AdminUpn,
  [Parameter(Mandatory)][string]$CoexistenceDomain,
  [string]$EndpointIdentity,
  [string]$UserAlias = 'alice',
  [string]$BatchName = 'BlueDemo-Alice',
  [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json')
)
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
if ($UserAlias -notin @((Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath) | ForEach-Object Alias)) { throw 'Utilisateur absent de demo-users.csv.' }
if ($CoexistenceDomain -notmatch '^[a-z0-9-]+\.mail\.onmicrosoft\.com$') { throw 'Utiliser le domaine de coexistence affiché par HCW, par exemple tenant.mail.onmicrosoft.com.' }
if (-not (Get-Module -ListAvailable ExchangeOnlineManagement)) { throw 'Installer le module ExchangeOnlineManagement depuis PSGallery, puis relancer.' }
Import-Module ExchangeOnlineManagement
Connect-ExchangeOnline -UserPrincipalName $AdminUpn -ShowBanner:$false
try {
  $endpoints = @(Get-MigrationEndpoint | Where-Object { $_.EndpointType -eq 'ExchangeRemoteMove' -and (-not $EndpointIdentity -or $_.Identity.ToString() -eq $EndpointIdentity) })
  if ($endpoints.Count -ne 1) { throw 'Sélectionner un seul endpoint ExchangeRemoteMove créé par HCW Classic Full (utiliser -EndpointIdentity si plusieurs). Vérifier HCW.' }
  $mail = "$UserAlias@$($c.mailDomain)"
  $recipient = Get-Recipient -Identity $mail -ErrorAction Stop
  if ($recipient.RecipientTypeDetails -ne 'MailUser') { throw "$mail doit être synchronisé comme MailUser dans Exchange Online avant la migration (type: $($recipient.RecipientTypeDetails))." }
  $proxy = "smtp:$UserAlias@$CoexistenceDomain"
  if (@($recipient.EmailAddresses | Where-Object { $_.ToString().ToLowerInvariant() -eq $proxy.ToLowerInvariant() }).Count -ne 1) { throw "Proxy $proxy absent côté Exchange Online. Appliquer la stratégie HCW sur EXCH01 puis synchroniser Entra avant la migration." }
  if (Get-MigrationBatch -Identity $BatchName -ErrorAction SilentlyContinue) { throw "Lot $BatchName existant : contrôler son statut avant toute relance." }
  $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes("EmailAddress`r`n$mail`r`n")
  $batch = New-MigrationBatch -Name $BatchName -SourceEndpoint $endpoints[0].Identity -TargetDeliveryDomain $CoexistenceDomain -CSVData $bytes
  Start-MigrationBatch -Identity $batch.Identity
  Get-MigrationBatch -Identity $batch.Identity | Format-List Identity,Status,TotalCount,SourceEndpoint
  Write-Host 'Surveiller Get-MigrationUser et Get-MigrationUserStatistics ; finaliser dans EAC ou avec Complete-MigrationBatch après Synced.'
} finally { Disconnect-ExchangeOnline -Confirm:$false }
