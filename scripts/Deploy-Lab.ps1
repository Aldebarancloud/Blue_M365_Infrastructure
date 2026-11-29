# Requires PowerShell 7 on Windows, Azure CLI (with Bicep), and an interactive az login.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($config.azure.subscriptionId -eq '00000000-0000-0000-0000-000000000000') { throw 'Renseigner azure.subscriptionId dans config/lab.json.' }
if ($config.mailDomain -like '*.example.com' -or $config.adDomain -like '*.example.com') { throw 'Remplacer les domaines example.com par des domaines de démonstration réellement contrôlés.' }
if ($config.azure.prefix -notmatch '^[a-z0-9]{2,12}$') { throw 'azure.prefix : 2 à 12 caractères minuscules/chiffres.' }
foreach ($ip in @($config.dcIp, $config.connectIp, $config.exchangeIp)) {
  if ($ip -notmatch '^10\.42\.0\.(?:[4-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-4])$') { throw "Adresse IP hors des hôtes Azure utilisables (10.42.0.4–254) : $ip" }
}
if (@(@($config.dcIp, $config.connectIp, $config.exchangeIp) | Select-Object -Unique).Count -ne 3) { throw 'Les adresses des trois VM doivent être différentes.' }
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Installer Azure CLI et az bicep, puis lancer az login.' }
$bicepFile = Join-Path $PSScriptRoot '..\infra\main.bicep'
$null = & az bicep build --file $bicepFile --stdout
if ($LASTEXITCODE) { throw 'Échec de compilation Bicep. Corriger le template avant création de ressources.' }
& az account set --subscription $config.azure.subscriptionId
if ($LASTEXITCODE) { throw 'Abonnement Azure indisponible.' }

$passwords = @{
  dc = (Read-Host 'Mot de passe administrateur de DC01' -AsSecureString)
  sync = (Read-Host 'Mot de passe administrateur de SYNC01' -AsSecureString)
  exchange = (Read-Host 'Mot de passe administrateur de EXCH01' -AsSecureString)
}
$plain = @{}
foreach ($role in @('dc','sync','exchange')) {
  $plain[$role] = [System.Net.NetworkCredential]::new('', $passwords[$role]).Password
  $value = $plain[$role]
  $types = [int]($value -cmatch '[a-z]') + [int]($value -cmatch '[A-Z]') + [int]($value -match '[0-9]') + [int]($value -match '[\W_]')
  if ($value.Length -lt 12 -or $value.Length -gt 123 -or $types -lt 3 -or $value.ToLowerInvariant() -in @('abc@123','p@$$w0rd','p@ssw0rd','p@ssword123','pa$$word','pass@word1','password!','password1','password22','iloveyou!')) { throw "Mot de passe $role rejeté : 12–123 caractères, au moins trois catégories, et aucune valeur courante." }
}
if ($plain.dc -ceq $plain.sync -or $plain.dc -ceq $plain.exchange -or $plain.sync -ceq $plain.exchange) { throw 'Utiliser trois mots de passe différents.' }
$parameterFile = Join-Path ([System.IO.Path]::GetTempPath()) ("blue-demo-{0}.json" -f [guid]::NewGuid())
try {
  $values = @{ '$schema' = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'; contentVersion = '1.0.0.0'; parameters = @{} }
  foreach ($key in @('location', 'prefix', 'adminUsername', 'dcAdminPassword', 'syncAdminPassword', 'exchangeAdminPassword', 'dcIp', 'domainDnsReady', 'exchangeIngressEnabled', 'connectIp', 'exchangeIp', 'exchangeVmSize')) {
    $value = switch ($key) {
      'location' { $config.azure.location }
      'prefix' { $config.azure.prefix }
      'adminUsername' { $config.azure.adminUsername }
      'dcAdminPassword' { $plain.dc }
      'syncAdminPassword' { $plain.sync }
      'exchangeAdminPassword' { $plain.exchange }
      'dcIp' { $config.dcIp }
      'domainDnsReady' { [bool]$config.azure.domainDnsReady }
      'exchangeIngressEnabled' { [bool]$config.azure.exchangeIngressEnabled }
      'connectIp' { $config.connectIp }
      'exchangeIp' { $config.exchangeIp }
      'exchangeVmSize' { $config.azure.exchangeVmSize }
    }
    $values.parameters[$key] = @{ value = $value }
  }
  [System.IO.File]::WriteAllText($parameterFile, ($values | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
  $acl = Get-Acl -LiteralPath $parameterFile
  $acl.SetAccessRuleProtection($true, $false)
  $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
  $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($user, 'FullControl', 'Allow')
  $acl.SetAccessRule($rule)
  Set-Acl -LiteralPath $parameterFile -AclObject $acl
  $plain.Clear()
  & az group create --subscription $config.azure.subscriptionId --name $config.azure.resourceGroup --location $config.azure.location --output none
  if ($LASTEXITCODE) { throw 'Échec de la création du groupe de ressources.' }
  & az deployment group create --subscription $config.azure.subscriptionId --resource-group $config.azure.resourceGroup --name blue-demo-lab --template-file $bicepFile --parameters "@$parameterFile" --output json
  if ($LASTEXITCODE) { throw 'Déploiement Azure échoué : consulter les opérations du déploiement.' }
} finally {
  $plain.Clear()
  foreach ($secret in $passwords.Values) { $secret.Dispose() }
  if (Test-Path -LiteralPath $parameterFile) { Remove-Item -LiteralPath $parameterFile -Force }
}
