# Run in elevated Exchange Management Shell on EXCH01 after installing latest SE updates.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not (Get-Command Get-WebServicesVirtualDirectory -ErrorAction SilentlyContinue)) { throw 'Ouvrir Exchange Management Shell (EMS), en administrateur, sur EXCH01.' }
if ($env:COMPUTERNAME -ne 'EXCH01') { throw 'À exécuter sur EXCH01.' }
$server = Get-ExchangeServer $env:COMPUTERNAME
if ($server.AdminDisplayVersion.Major -ne 15 -or $server.AdminDisplayVersion.Minor -ne 2 -or $server.AdminDisplayVersion.Build -lt 2562) { throw 'Ce serveur ne semble pas être Exchange SE. Vérifier le média et le build.' }
Write-Warning 'Vérifier les derniers SU/HU avec le script officiel Exchange HealthChecker : AdminDisplayVersion ne les affiche pas.'
$db = Get-MailboxDatabase -Identity $c.exchangeDatabase -ErrorAction Stop
if ($db.EdbFilePath.PathName -notlike 'E:\Exchange\DB\*') { throw 'La base Exchange doit être située sur E: Premium.' }
if (-not (Get-AcceptedDomain | Where-Object { $_.DomainName.ToString() -eq $c.mailDomain })) {
  New-AcceptedDomain -Name 'DemoMailDomain' -DomainName $c.mailDomain -DomainType Authoritative | Out-Null
}
$ou = "OU=DemoUsers,$((Get-ADDomain).DistinguishedName)"
$policy = Get-EmailAddressPolicy -Identity 'BlueDemoMailPolicy' -ErrorAction SilentlyContinue
if (-not $policy) {
  New-EmailAddressPolicy -Name 'BlueDemoMailPolicy' -RecipientContainer $ou -IncludedRecipients MailboxUsers -Priority 1 -EnabledEmailAddressTemplates "SMTP:%m@$($c.mailDomain)" | Out-Null
} elseif (@($policy.EnabledEmailAddressTemplates | ForEach-Object { $_.ToString() } | Where-Object { $_ -ieq "SMTP:%m@$($c.mailDomain)" }).Count -ne 1) {
  throw 'Stratégie BlueDemoMailPolicy existante avec un modèle inattendu : vérifier avant modification.'
}
$ews = Get-WebServicesVirtualDirectory -Server $env:COMPUTERNAME | Where-Object { $_.Identity -like '*Default Web Site*' }
if (@($ews).Count -ne 1) { throw 'Répertoire virtuel EWS ambigu.' }
if (-not $ews.MRSProxyEnabled) { Set-WebServicesVirtualDirectory -Identity $ews.Identity -MRSProxyEnabled $true }

# Modern Hybrid Agent: Microsoft requires Extended Protection OFF on Front-End EWS.
# Restrict this exception to the single Front-End EWS directory; leave all others intact.
Import-Module WebAdministration
$iisArgs = @{ PSPath = 'MACHINE/WEBROOT/APPHOST'; Location = 'Default Web Site/EWS'; Filter = 'system.webServer/security/authentication/windowsAuthentication/extendedProtection'; Name = 'tokenChecking' }
$ep = Get-WebConfigurationProperty @iisArgs
if ([string]$ep.Value -ne 'None') { Set-WebConfigurationProperty @iisArgs -Value 'None' }
$ep = Get-WebConfigurationProperty @iisArgs
if ([string]$ep.Value -ne 'None') { throw 'Extended Protection Front-End EWS non désactivée : consulter la documentation Microsoft.' }
Write-Host "Exchange prêt pour HCW : base=$($db.Name), MRSProxy=$((Get-WebServicesVirtualDirectory -Identity $ews.Identity).MRSProxyEnabled), EWS Front-End EP=$($ep.Value)"
