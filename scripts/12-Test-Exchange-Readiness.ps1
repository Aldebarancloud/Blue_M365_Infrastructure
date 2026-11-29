# Run in elevated Exchange Management Shell on EXCH01 before launching HCW.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
if ($env:COMPUTERNAME -ne 'EXCH01' -or -not (Get-Command Test-Mailflow -ErrorAction SilentlyContinue)) { throw 'Lancer dans Exchange Management Shell sur EXCH01.' }
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
$users = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
$server = Get-ExchangeServer -Identity EXCH01 -ErrorAction Stop
if ($server.AdminDisplayVersion.Major -ne 15 -or $server.AdminDisplayVersion.Minor -ne 2 -or $server.AdminDisplayVersion.Build -lt 2562) { throw 'Exchange SE attendu sur EXCH01 ; vérifier le média installé.' }
foreach ($serviceName in @('MSExchangeIS','MSExchangeTransport','MSExchangeFrontEndTransport','W3SVC')) {
  $service = Get-Service -Name $serviceName -ErrorAction Stop
  if ($service.Status -ne 'Running') { throw "Service Exchange/IIS arrêté : $serviceName" }
}
$db = Get-MailboxDatabase -Identity $c.exchangeDatabase -Status -ErrorAction Stop
if (-not $db.Mounted -or $db.EdbFilePath.PathName -notlike 'E:\Exchange\DB\*') { throw 'Base Exchange non montée ou non placée sur le disque Premium E:.' }
$ews = @(Get-WebServicesVirtualDirectory -Server EXCH01 | Where-Object { $_.Identity -like '*Default Web Site*' })
if ($ews.Count -ne 1 -or -not $ews[0].MRSProxyEnabled) { throw 'EWS Front-End ou MRSProxy indisponible.' }
if ($ews[0].ExternalUrl -ne "https://$($c.publicDns.mailHost)/EWS/Exchange.asmx") { throw 'URL EWS externe inattendue.' }
Import-Module WebAdministration
$iisArgs = @{ PSPath = 'MACHINE/WEBROOT/APPHOST'; Location = 'Default Web Site/EWS'; Filter = 'system.webServer/security/authentication/windowsAuthentication/extendedProtection'; Name = 'tokenChecking' }
$ep = Get-WebConfigurationProperty @iisArgs
if ([string]$ep.Value -notin @('Allow','Require')) { throw 'Extended Protection EWS Front-End désactivée : ne pas exposer EXCH01 en HTTPS.' }
$certs = @(Get-ExchangeCertificate -Server EXCH01 | Where-Object {
  -not $_.IsSelfSigned -and $_.NotAfter -gt (Get-Date) -and
  $_.Services.ToString() -match 'IIS' -and $_.Services.ToString() -match 'SMTP' -and
  @($_.CertificateDomains | ForEach-Object ToString) -contains $c.publicDns.mailHost -and
  @($_.CertificateDomains | ForEach-Object ToString) -contains $c.publicDns.autodiscoverHost
})
if (-not $certs.Count) { throw 'Certificat public valide avec SAN mail/autodiscover et services IIS/SMTP introuvable.' }
$clientAccess = Get-ClientAccessService -Identity EXCH01 -ErrorAction Stop
if ($clientAccess.AutoDiscoverServiceInternalUri -ne "https://$($c.publicDns.autodiscoverHost)/Autodiscover/Autodiscover.xml") { throw 'SCP Autodiscover interne inattendu.' }
foreach ($hostname in @($c.publicDns.mailHost,$c.publicDns.autodiscoverHost)) {
  $ips = @(Resolve-DnsName -Name $hostname -Type A -ErrorAction Stop | Where-Object IPAddress | Select-Object -ExpandProperty IPAddress)
  if ($c.exchangeIp -notin $ips) { throw "DNS interne $hostname ne pointe pas vers EXCH01 ($($c.exchangeIp))." }
}
foreach ($item in $users) {
  $mailbox = Get-Mailbox -Identity $item.Alias -ErrorAction Stop
  if ($mailbox.PrimarySmtpAddress.ToString() -ine "$($item.Alias)@$($c.mailDomain)") { throw "SMTP primaire inattendu pour $($item.Alias)." }
}
$flow = Test-Mailflow -Identity EXCH01 -ErrorAction Stop
if ($flow.TestMailflowResult -ne 'Success') { throw "Test-Mailflow a échoué : $($flow.TestMailflowResult)." }
if (-not $c.publicDns.m365MxTarget) { throw 'Renseigner le MX Microsoft 365 exact avant de tester le transport hybride.' }
if (-not (Test-NetConnection -ComputerName $c.publicDns.m365MxTarget -Port 25 -InformationLevel Quiet)) { throw 'SMTP sortant TCP 25 vers Microsoft 365 inaccessible depuis EXCH01.' }
Write-Host "Exchange SE opérationnel localement : base $($db.Name) montée, $($users.Count) boîtes, certificat $($certs[0].Thumbprint), EWS/MRSProxy/EP, SMTP sortant et Test-Mailflow OK."
Write-Host 'Tester en plus depuis Internet HTTPS 443/SMTP 25 entrants, le certificat public, Autodiscover et la livraison réelle avant HCW.'
