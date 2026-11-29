# Run from the Windows workstation in PowerShell 7, before/after editing public DNS.
# -Verify checks authoritative public DNS and that all demo mailboxes moved to Exchange Online.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AdminUpn,[switch]$Verify,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
$demoUsers = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
if (-not $c.publicDns.m365MxTarget -or $c.publicDns.m365MxTarget -notlike '*.mail.protection.outlook.com') { throw 'Copier le MX exact depuis Microsoft 365 Admin Center > Domaines dans publicDns.m365MxTarget.' }
if (-not $c.publicDns.authoritativeZone -or ($c.mailDomain -ne $c.publicDns.authoritativeZone -and $c.mailDomain -notlike "*.$($c.publicDns.authoritativeZone)")) { throw 'Renseigner publicDns.authoritativeZone avec la zone publique qui contient le domaine de messagerie.' }
Import-Module ExchangeOnlineManagement -ErrorAction Stop
Connect-ExchangeOnline -UserPrincipalName $AdminUpn -ShowBanner:$false
try {
  foreach ($item in $demoUsers) {
    $alias = $item.Alias
    $recipient = Get-Recipient -Identity "$alias@$($c.mailDomain)" -ErrorAction Stop
    if ($recipient.RecipientTypeDetails -ne 'UserMailbox') { throw "Boîte $alias encore locale ou incomplète ($($recipient.RecipientTypeDetails)). Terminer tous les lots avant la bascule MX." }
  }
} finally { Disconnect-ExchangeOnline -Confirm:$false }

$ns = @(Resolve-DnsName -Name $c.publicDns.authoritativeZone -Type NS -ErrorAction Stop | Where-Object Type -EQ NS | Select-Object -ExpandProperty NameHost -Unique)
if (-not $ns.Count) { throw 'Aucun serveur DNS public autoritatif trouvé.' }
Write-Host "À publier chez le fournisseur DNS : MX $($c.mailDomain) -> $($c.publicDns.m365MxTarget) ; CNAME $($c.publicDns.autodiscoverHost) -> autodiscover.outlook.com. Mettre à jour SPF/DKIM/DMARC selon Microsoft 365."
foreach ($server in $ns) {
  $mx = @(Resolve-DnsName -Name $c.mailDomain -Type MX -Server $server -ErrorAction Stop | Where-Object Type -EQ MX | Select-Object -ExpandProperty NameExchange)
  $auto = @(Resolve-DnsName -Name $c.publicDns.autodiscoverHost -Type CNAME -Server $server -ErrorAction SilentlyContinue | Where-Object Type -EQ CNAME | Select-Object -ExpandProperty NameHost)
  Write-Host "DNS autoritatif : $server ; MX actuel : $($mx -join ', ') ; Autodiscover actuel : $($auto -join ', ')"
  if ($Verify) {
    $expectedMx = $c.publicDns.m365MxTarget.TrimEnd('.').ToLowerInvariant()
    if (@($mx | Where-Object { $_.TrimEnd('.').ToLowerInvariant() -eq $expectedMx }).Count -ne 1 -or $mx.Count -ne 1) { throw "MX public incorrect ou ancien MX encore présent sur $server." }
    if (@($auto | Where-Object { $_.TrimEnd('.').ToLowerInvariant() -eq 'autodiscover.outlook.com' }).Count -ne 1) { throw "Autodiscover public incorrect sur $server." }
  }
}
if ($Verify) { Write-Host 'Toutes les boîtes de démo sont dans Exchange Online et les serveurs DNS autoritatifs pointent vers Microsoft 365.' }
