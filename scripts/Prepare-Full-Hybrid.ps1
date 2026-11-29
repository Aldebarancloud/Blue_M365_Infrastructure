# Run in elevated Exchange Management Shell on EXCH01 after latest SU/HU and script 04.
# Import a public CA certificate whose SAN includes mailHost and autodiscoverHost.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$PfxPath,
  [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json')
)
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -ne 'EXCH01' -or -not (Get-Command Get-ExchangeCertificate -ErrorAction SilentlyContinue)) { throw 'Ouvrir EMS élevé sur EXCH01.' }
if ($c.publicDns.mailHost -like '*.example.com' -or -not $c.publicDns.m365MxTarget) { throw 'Compléter publicDns avec les valeurs réelles du domaine et du portail Microsoft 365.' }
if (-not (Test-Path -LiteralPath $PfxPath)) { throw 'Fichier PFX introuvable.' }
$secret = Read-Host 'Mot de passe du certificat PFX' -AsSecureString
$imported = Import-ExchangeCertificate -FileData ([System.IO.File]::ReadAllBytes($PfxPath)) -Password $secret
$cert = Get-ExchangeCertificate -Thumbprint $imported.Thumbprint
if ($cert.NotAfter -le (Get-Date).AddDays(30)) { throw 'Le certificat expire dans moins de 30 jours.' }
foreach ($hostName in @($c.publicDns.mailHost,$c.publicDns.autodiscoverHost)) {
  if ($cert.CertificateDomains -notcontains $hostName) { throw "SAN absent du certificat : $hostName" }
}
if ($cert.IsSelfSigned) { throw 'HCW Full requiert un certificat issu d une AC publique approuvée.' }
Enable-ExchangeCertificate -Thumbprint $cert.Thumbprint -Services IIS,SMTP -Force
$mail = $c.publicDns.mailHost
$ews = Get-WebServicesVirtualDirectory -Server $env:COMPUTERNAME | Where-Object { $_.Identity -like '*Default Web Site*' }
$owa = Get-OwaVirtualDirectory -Server $env:COMPUTERNAME | Where-Object { $_.Identity -like '*Default Web Site*' }
$ecp = Get-EcpVirtualDirectory -Server $env:COMPUTERNAME | Where-Object { $_.Identity -like '*Default Web Site*' }
if (@($ews).Count -ne 1 -or @($owa).Count -ne 1 -or @($ecp).Count -ne 1) { throw 'Répertoires virtuels Exchange inattendus.' }
Set-WebServicesVirtualDirectory -Identity $ews.Identity -InternalUrl "https://$mail/EWS/Exchange.asmx" -ExternalUrl "https://$mail/EWS/Exchange.asmx" -MRSProxyEnabled $true
Set-OwaVirtualDirectory -Identity $owa.Identity -InternalUrl "https://$mail/owa" -ExternalUrl "https://$mail/owa"
Set-EcpVirtualDirectory -Identity $ecp.Identity -InternalUrl "https://$mail/ecp" -ExternalUrl "https://$mail/ecp"
Set-ClientAccessService -Identity $env:COMPUTERNAME -AutoDiscoverServiceInternalUri "https://$($c.publicDns.autodiscoverHost)/autodiscover/autodiscover.xml"
if (-not (Test-NetConnection -ComputerName $c.publicDns.m365MxTarget -Port 25 -InformationLevel Quiet)) {
  throw 'SMTP sortant TCP 25 vers Exchange Online indisponible depuis EXCH01. Vérifier le type de souscription Azure et le routage avant HCW Full.'
}
Write-Host "Certificat $($cert.Thumbprint) affecté à IIS/SMTP. HTTPS/SMTP prêt en local ; publier ensuite 25/443 et configurer DNS public avant HCW Full."
