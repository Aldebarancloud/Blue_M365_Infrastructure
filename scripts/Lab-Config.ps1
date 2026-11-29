# Shared CSV validation for Windows PowerShell 5.1 and PowerShell 7.
function Resolve-LabCsvPath {
  param([Parameter(Mandatory)][string]$ConfigPath,[Parameter(Mandatory)][string]$RelativePath)
  $root = (Resolve-Path (Join-Path (Split-Path -Parent (Resolve-Path -LiteralPath $ConfigPath).Path) '..')).Path
  $file = Join-Path $root $RelativePath
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "CSV introuvable : $file. Copier les deux fichiers CSV du poste sur la VM." }
  return (Resolve-Path -LiteralPath $file).Path
}
function Get-LabDemoOus {
  param([Parameter(Mandatory)]$Config,[Parameter(Mandatory)][string]$ConfigPath)
  $file = Resolve-LabCsvPath -ConfigPath $ConfigPath -RelativePath $Config.demoOusCsv
  $units = @(Import-Csv -LiteralPath $file -Encoding UTF8)
  if ($units.Count -lt 2) { throw 'Configurer au moins deux OU métier dans demo-ous.csv.' }
  $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
  foreach ($unit in $units) {
    $name = [string]$unit.Name
    if ($name -notmatch '^[A-Za-z][A-Za-z0-9_-]{1,31}$' -or -not $names.Add($name)) { throw "Nom d'OU métier invalide ou dupliqué dans $file : $name" }
    [pscustomobject]@{ Name = $name; Description = [string]$unit.Description }
  }
}
function Get-LabDemoUsers {
  param([Parameter(Mandatory)]$Config,[Parameter(Mandatory)][string]$ConfigPath)
  $units = @(Get-LabDemoOus -Config $Config -ConfigPath $ConfigPath)
  $file = Resolve-LabCsvPath -ConfigPath $ConfigPath -RelativePath $Config.demoUsersCsv
  $users = @(Import-Csv -LiteralPath $file -Encoding UTF8)
  if (-not $users.Count) { throw "Ajouter au moins un utilisateur dans $file." }
  $aliases = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
  $usage = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
  foreach ($user in $users) {
    $alias = [string]$user.Alias
    $ouName = [string]$user.OuName
    $given = [string]$user.GivenName
    $surname = [string]$user.Surname
    if ($alias -notmatch '^[a-z][a-z0-9.-]{1,18}$' -or -not $aliases.Add($alias)) { throw "Alias invalide ou dupliqué dans $file : $alias" }
    if ($ouName -notin @($units | ForEach-Object Name)) { throw "OU métier absente de demo-ous.csv pour $alias : $ouName" }
    if ([string]::IsNullOrWhiteSpace($given) -or [string]::IsNullOrWhiteSpace($surname)) { throw "Prénom et nom requis pour $alias dans $file." }
    $null = $usage.Add($ouName)
    [pscustomobject]@{ Alias = $alias; OuName = $ouName; GivenName = $given; Surname = $surname }
  }
  foreach ($unit in $units) {
    if (-not $usage.Contains($unit.Name)) { throw "Ajouter au moins un utilisateur à l'OU métier $($unit.Name)." }
  }
}
