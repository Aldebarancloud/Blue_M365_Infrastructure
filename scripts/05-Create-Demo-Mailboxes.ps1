# Run in elevated Exchange Management Shell on EXCH01 before Entra Connect sync.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
$demoUsers = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
if (-not (Get-Command Enable-Mailbox -ErrorAction SilentlyContinue)) { throw 'Ouvrir Exchange Management Shell.' }
Import-Module ActiveDirectory
$domain = Get-ADDomain
if ($domain.DNSRoot -ne $c.adDomain) { throw 'Domaine AD inattendu.' }
$ou = "OU=DemoUsers,$($domain.DistinguishedName)"
foreach ($item in $demoUsers) {
  $alias = $item.Alias
  $upn = "$alias@$($c.mailDomain)"
  $childDn = "OU=$($item.OuName),$ou"
  $user = Get-ADUser -Filter "SamAccountName -eq '$alias'" -Properties UserPrincipalName,Enabled -ErrorAction Stop
  if (-not $user -or $user.DistinguishedName -notlike "*,$childDn" -or $user.UserPrincipalName -ne $upn -or -not $user.Enabled) {
    throw "Compte AD $alias absent ou inattendu dans l'OU métier $($item.OuName). Relancer 01-Initialize-Domain.ps1 sur DC01 avant Exchange."
  }
  if (-not (Get-Mailbox -Identity $alias -ErrorAction SilentlyContinue)) { Enable-Mailbox -Identity $alias -Database $c.exchangeDatabase | Out-Null }
  Write-Host "Boîte créée/vérifiée : $upn"
}
Update-EmailAddressPolicy -Identity 'BlueDemoMailPolicy'
foreach ($item in $demoUsers) {
  $alias = $item.Alias
  $mail = Get-Mailbox -Identity $alias
  if ($mail.PrimarySmtpAddress.ToString() -ne "$alias@$($c.mailDomain)" -or -not $mail.EmailAddressPolicyEnabled) { throw "Stratégie de messagerie non appliquée à $alias." }
}
