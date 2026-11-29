# Run in elevated Exchange Management Shell on EXCH01 before Entra Connect sync.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not (Get-Command Enable-Mailbox -ErrorAction SilentlyContinue)) { throw 'Ouvrir Exchange Management Shell.' }
Import-Module ActiveDirectory
$domain = Get-ADDomain
if ($domain.DNSRoot -ne $c.adDomain) { throw 'Domaine AD inattendu.' }
$ou = "OU=DemoUsers,$($domain.DistinguishedName)"
$userPassword = Read-Host 'Mot de passe initial des utilisateurs de démonstration' -AsSecureString
foreach ($alias in $c.demoUsers) {
  if ($alias -notmatch '^[a-z][a-z0-9.-]{1,18}$') { throw "Alias non valide : $alias" }
  $upn = "$alias@$($c.mailDomain)"
  $user = Get-ADUser -Filter "SamAccountName -eq '$alias'" -ErrorAction Stop
  if (-not $user) {
    New-ADUser -Name "Demo $alias" -GivenName 'Demo' -Surname $alias -SamAccountName $alias -UserPrincipalName $upn -Path $ou -AccountPassword $userPassword -Enabled $true -ChangePasswordAtLogon $false | Out-Null
  } elseif ($user.DistinguishedName -notlike "*,$ou") {
    throw "L'alias $alias existe hors de l'OU du lab : arrêt pour éviter toute modification accidentelle."
  }
  if (-not (Get-Mailbox -Identity $alias -ErrorAction SilentlyContinue)) { Enable-Mailbox -Identity $alias -Database $c.exchangeDatabase | Out-Null }
  Write-Host "Boîte créée/vérifiée : $upn"
}
Update-EmailAddressPolicy -Identity 'BlueDemoMailPolicy'
foreach ($alias in $c.demoUsers) {
  $mail = Get-Mailbox -Identity $alias
  if ($mail.PrimarySmtpAddress.ToString() -ne "$alias@$($c.mailDomain)" -or -not $mail.EmailAddressPolicyEnabled) { throw "Stratégie de messagerie non appliquée à $alias." }
}
