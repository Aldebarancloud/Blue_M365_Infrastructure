# Run as the local administrator on DC01 in an elevated Windows PowerShell 5.1.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
. (Join-Path $PSScriptRoot 'Lab-Password.ps1')
$demoUsers = @(Get-LabDemoUsers -Config $c -ConfigPath $ConfigPath)
if ($c.adDomain -notmatch '^(?=.{4,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$' -or
    $c.mailDomain -notmatch '^(?=.{4,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$') {
  throw 'Configurer des noms de domaines AD et SMTP DNS valides dans lab.json avant la promotion.'
}
if ($env:COMPUTERNAME -ne 'DC01') { throw 'À exécuter uniquement sur DC01.' }
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
if ((Get-CimInstance Win32_ComputerSystem).DomainRole -lt 4) {
  $dsrmPlain = New-LabPassword
  $dsrm = ConvertTo-SecureString -String $dsrmPlain -AsPlainText -Force
  Write-Host "Mot de passe DSRM généré (à conserver dans un coffre sécurisé avant le redémarrage) : $dsrmPlain"
  Install-ADDSForest -DomainName $c.adDomain -DomainNetbiosName $c.netbiosName -InstallDns -SafeModeAdministratorPassword $dsrm -Force
  # Promotion restarts the computer. Rerun this script after reconnecting.
  return
}
$dcInterface = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $c.dcIp -ErrorAction Stop | Select-Object -First 1 -ExpandProperty InterfaceIndex
Set-DnsClientServerAddress -InterfaceIndex $dcInterface -ServerAddresses $c.dcIp
$domain = Get-ADDomain
if ($domain.DNSRoot -ne $c.adDomain) { throw "Domaine présent : $($domain.DNSRoot), attendu : $($c.adDomain)." }
$forest = Get-ADForest
if ($forest.UPNSuffixes -notcontains $c.mailDomain) { Set-ADForest -UPNSuffixes @{ Add = $c.mailDomain } }
if (-not (Get-DnsServerForwarder -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq '168.63.129.16' })) {
  Add-DnsServerForwarder -IPAddress '168.63.129.16' | Out-Null
}
$ouDn = "OU=DemoUsers,$($domain.DistinguishedName)"
if (-not (Get-ADOrganizationalUnit -Identity $ouDn -ErrorAction SilentlyContinue)) {
  New-ADOrganizationalUnit -Name 'DemoUsers' -Path $domain.DistinguishedName -ProtectedFromAccidentalDeletion $true | Out-Null
}
foreach ($unit in @(Get-LabDemoOus -Config $c -ConfigPath $ConfigPath)) {
  $childDn = "OU=$($unit.name),$ouDn"
  if (-not (Get-ADOrganizationalUnit -Identity $childDn -ErrorAction SilentlyContinue)) {
    New-ADOrganizationalUnit -Name $unit.name -Path $ouDn -ProtectedFromAccidentalDeletion $true | Out-Null
  }
}
foreach ($item in $demoUsers) {
  $alias = $item.Alias
  $childDn = "OU=$($item.OuName),$ouDn"
  $upn = "$alias@$($c.mailDomain)"
  $user = Get-ADUser -Filter "SamAccountName -eq '$alias'" -Properties UserPrincipalName,Enabled -ErrorAction Stop
  if ($user) {
    if ($user.DistinguishedName -notlike "*,$childDn" -or $user.UserPrincipalName -ne $upn -or -not $user.Enabled) {
      throw "Le compte $alias existe avec un emplacement, un UPN ou un état inattendu : aucune modification automatique."
    }
  } else {
    $passwordPlain = New-LabPassword
    $password = ConvertTo-SecureString -String $passwordPlain -AsPlainText -Force
    New-ADUser -Name "Demo $alias" -GivenName $item.GivenName -Surname $item.Surname -DisplayName "$($item.GivenName) $($item.Surname)" -SamAccountName $alias -UserPrincipalName $upn -Path $childDn -AccountPassword $password -Enabled $true -ChangePasswordAtLogon $false -ErrorAction Stop | Out-Null
    $created = Get-ADUser -Identity $alias -Properties Enabled -ErrorAction Stop
    if (-not $created.Enabled) { throw "Compte $alias créé mais désactivé : vérifier la politique de mot de passe AD avant de continuer." }
    Write-Host "Mot de passe AD généré pour $upn (à conserver dans un coffre sécurisé) : $passwordPlain"
  }
  Write-Host "Compte AD prêt : $upn ($($item.OuName))"
}
Write-Host "Domaine prêt : $($c.adDomain). DNS : $(Resolve-DnsName login.microsoftonline.com -Type A | Select-Object -First 1 -ExpandProperty IPAddress)"
