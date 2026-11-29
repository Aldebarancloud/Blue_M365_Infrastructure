# Reset a lab user's AD password on DC01. Generates a strong password by default.
[CmdletBinding(DefaultParameterSetName = 'One')]
param(
  [Parameter(Mandatory, ParameterSetName = 'One')][string]$Alias,
  [Parameter(Mandatory, ParameterSetName = 'All')][switch]$All,
  [switch]$Prompt,
  [switch]$ChangeAtNextLogon,
  [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json')
)
$ErrorActionPreference = 'Stop'
if ($env:COMPUTERNAME -ne 'DC01') { throw 'Lancer ce script sur DC01 avec un compte autorisé à réinitialiser les mots de passe AD.' }
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
. (Join-Path $PSScriptRoot 'Lab-Password.ps1')
$inventory = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
Import-Module ActiveDirectory -ErrorAction Stop
$domain = Get-ADDomain
if ($domain.DNSRoot -ne $c.adDomain) { throw 'Domaine AD inattendu.' }
$selected = @($inventory | Where-Object { $All -or $_.Alias -eq $Alias })
if (-not $selected.Count) { throw "Alias absent de demo-users.csv : $Alias" }
foreach ($item in $selected) {
  $user = Get-ADUser -Filter "SamAccountName -eq '$($item.Alias)'" -ErrorAction Stop
  $expectedDn = "OU=$($item.OuName),OU=DemoUsers,$($domain.DistinguishedName)"
  if (-not $user -or $user.DistinguishedName -notlike "*,$expectedDn") { throw "Compte $($item.Alias) absent de son OU métier : $expectedDn" }
  $passwordPlain = if ($Prompt) { $null } else { New-LabPassword }
  $password = if ($Prompt) { Read-Host "Nouveau mot de passe AD pour $($item.Alias)@$($c.mailDomain)" -AsSecureString } else { ConvertTo-SecureString -String $passwordPlain -AsPlainText -Force }
  Set-ADAccountPassword -Identity $user.DistinguishedName -Reset -NewPassword $password -ErrorAction Stop
  if ($ChangeAtNextLogon) { Set-ADUser -Identity $user.DistinguishedName -ChangePasswordAtLogon $true -ErrorAction Stop }
  Write-Host "Mot de passe AD réinitialisé : $($item.Alias)"
  if (-not $Prompt) { Write-Host "Nouveau mot de passe (à conserver dans un coffre sécurisé) : $passwordPlain" }
}
