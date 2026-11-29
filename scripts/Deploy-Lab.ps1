# Windows PowerShell 7, Terraform and Azure CLI required. State contains VM passwords.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'),[switch]$Destroy)
$ErrorActionPreference = 'Stop'
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'Lab-Config.ps1')
if ($config.demoOusCsv -like '*.example.csv' -or $config.demoUsersCsv -like '*.example.csv') { throw 'Lancer New-LabConfig.ps1 pour créer les CSV de travail avant le déploiement.' }
$null = @(Get-LabDemoUsers -Config $config -ConfigPath $ConfigPath)
if ($config.azure.subscriptionId -eq '00000000-0000-0000-0000-000000000000') { throw 'Renseigner azure.subscriptionId dans config/lab.json.' }
if ($config.mailDomain -like '*.example.com' -or $config.adDomain -like '*.example.com') { throw 'Remplacer les domaines example.com par les domaines réels.' }
if ($config.adDomain -notmatch '^(?=.{4,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$' -or
    $config.mailDomain -notmatch '^(?=.{4,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$') { throw 'Configurer adDomain et mailDomain avec des noms DNS valides.' }
if ($config.netbiosName -notmatch '^[A-Za-z][A-Za-z0-9-]{0,14}$') { throw 'netbiosName invalide (1–15 caractères).' }
if ($config.publicDns.mailHost -ine "mail.$($config.mailDomain)" -or $config.publicDns.autodiscoverHost -ine "autodiscover.$($config.mailDomain)") { throw 'Adapter publicDns.mailHost et autodiscoverHost au mailDomain choisi.' }
if (-not $config.publicDns.authoritativeZone -or ($config.mailDomain -ne $config.publicDns.authoritativeZone -and $config.mailDomain -notlike "*.$($config.publicDns.authoritativeZone)")) { throw 'Renseigner publicDns.authoritativeZone avec la zone publique du mailDomain.' }
if ($config.azure.prefix -notmatch '^[a-z0-9]{2,12}$') { throw 'azure.prefix : 2 à 12 caractères minuscules/chiffres.' }
foreach ($ip in @($config.dcIp, $config.connectIp, $config.exchangeIp)) {
  if ($ip -notmatch '^10\.42\.0\.(?:[4-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-4])$') { throw "Adresse IP hors des hôtes Azure utilisables (10.42.0.4–254) : $ip" }
}
if (@(@($config.dcIp, $config.connectIp, $config.exchangeIp) | Select-Object -Unique).Count -ne 3) { throw 'Les adresses des trois VM doivent être différentes.' }
if (-not (Get-Command terraform -ErrorAction SilentlyContinue)) { throw 'Installer Terraform avant de continuer.' }
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Installer Azure CLI et lancer az login.' }
& az account set --subscription $config.azure.subscriptionId
if ($LASTEXITCODE) { throw 'Abonnement Azure indisponible.' }

$infra = (Resolve-Path (Join-Path $PSScriptRoot '..\infra')).Path
$stateDir = Join-Path $env:LOCALAPPDATA ("BlueM365Infrastructure\{0}\{1}" -f $config.azure.subscriptionId, $config.azure.prefix)
New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
# Restrict the directory before creating state and state backups.
$acl = Get-Acl -LiteralPath $stateDir
$acl.SetAccessRuleProtection($true, $false)
foreach ($identity in @([System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value, 'S-1-5-18', 'S-1-5-32-544')) {
  $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
  $acl.SetAccessRule($rule)
}
Set-Acl -LiteralPath $stateDir -AclObject $acl
$statePath = Join-Path $stateDir 'terraform.tfstate'
& terraform "-chdir=$infra" init -input=false "-backend-config=path=$statePath"
if ($LASTEXITCODE) { throw 'Initialisation Terraform échouée ; vérifier le backend/state local.' }
& terraform "-chdir=$infra" validate
if ($LASTEXITCODE) { throw 'Validation Terraform échouée.' }

$passwordStore = Join-Path $stateDir 'vm-admin-passwords.dpapi.json'
$passwords = @{}
if (Test-Path -LiteralPath $passwordStore) {
  $encrypted = Get-Content -LiteralPath $passwordStore -Raw | ConvertFrom-Json
  foreach ($role in @('dc','sync','exchange')) {
    if (-not $encrypted.$role) { throw "Mot de passe enregistré manquant pour $role." }
    $passwords[$role] = ConvertTo-SecureString -String $encrypted.$role
  }
  Write-Host 'Mots de passe administrateur repris du coffre DPAPI local de ce compte Windows.'
} else {
  $generated = @{}
  if (Test-Path -LiteralPath $statePath) {
    # Migration d'un state existant créé avant l'ajout du générateur.
    foreach ($role in @('dc','sync','exchange')) {
      $passwords[$role] = Read-Host "Mot de passe administrateur existant de $role" -AsSecureString
    }
  } else {
    . (Join-Path $PSScriptRoot 'Lab-Password.ps1')
    foreach ($role in @('dc','sync','exchange')) {
      $generated[$role] = New-LabPassword
      $passwords[$role] = ConvertTo-SecureString -String $generated[$role] -AsPlainText -Force
    }
  }
  $sealed = @{}
  foreach ($role in @('dc','sync','exchange')) { $sealed[$role] = ConvertFrom-SecureString -SecureString $passwords[$role] }
  [System.IO.File]::WriteAllText($passwordStore, ($sealed | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
  foreach ($role in @('dc','sync','exchange')) {
    if ($generated.ContainsKey($role)) { Write-Host "Mot de passe VM $role généré (à conserver dans un coffre sécurisé) : $($generated[$role])" }
  }
  $generated.Clear()
}
$plain = @{}
$variableFile = Join-Path $stateDir ("variables-{0}.tfvars.json" -f [guid]::NewGuid())
try {
  foreach ($role in @('dc','sync','exchange')) {
    $plain[$role] = [System.Net.NetworkCredential]::new('', $passwords[$role]).Password
    $value = $plain[$role]
    $types = [int]($value -cmatch '[a-z]') + [int]($value -cmatch '[A-Z]') + [int]($value -match '[0-9]') + [int]($value -match '[\W_]')
    if ($value.Length -lt 12 -or $value.Length -gt 123 -or $types -lt 3 -or $value.ToLowerInvariant() -in @('abc@123','p@$$w0rd','p@ssw0rd','p@ssword123','pa$$word','pass@word1','password!','password1','password22','iloveyou!')) { throw "Mot de passe $role rejeté : 12–123 caractères, au moins trois catégories, et aucune valeur courante." }
  }
  if ($plain.dc -ceq $plain.sync -or $plain.dc -ceq $plain.exchange -or $plain.sync -ceq $plain.exchange) { throw 'Utiliser trois mots de passe différents.' }
  $values = @{
    subscription_id = $config.azure.subscriptionId; resource_group = $config.azure.resourceGroup
    location = $config.azure.location; prefix = $config.azure.prefix; admin_username = $config.azure.adminUsername
    dc_admin_password = $plain.dc; sync_admin_password = $plain.sync; exchange_admin_password = $plain.exchange
    dc_ip = $config.dcIp; connect_ip = $config.connectIp; exchange_ip = $config.exchangeIp
    exchange_vm_size = $config.azure.exchangeVmSize
    domain_dns_ready = [bool]$config.azure.domainDnsReady
    exchange_ingress_enabled = [bool]$config.azure.exchangeIngressEnabled
  }
  [System.IO.File]::WriteAllText($variableFile, ($values | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))
  $plain.Clear()
  if ($Destroy) {
    & terraform "-chdir=$infra" destroy "-var-file=$variableFile"
  } else {
    & terraform "-chdir=$infra" apply "-var-file=$variableFile"
  }
  if ($LASTEXITCODE) { throw 'Terraform apply/destroy échoué ou annulé. Inspecter le state et réessayer avec les mêmes mots de passe.' }
} finally {
  $plain.Clear()
  foreach ($secret in $passwords.Values) { $secret.Dispose() }
  if (Test-Path -LiteralPath $variableFile) { Remove-Item -LiteralPath $variableFile -Force }
}
