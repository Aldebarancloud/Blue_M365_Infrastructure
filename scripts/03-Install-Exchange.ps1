# Run as AD Schema Admin + Enterprise Admin on EXCH01 in elevated Windows PowerShell 5.1.
# Obtain current Exchange SE media and its supported updates from Microsoft; do not put media in git.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$MediaPath,
  [int]$DataDiskNumber = -1,
  [switch]$InitializeDataDisk,
  [string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json')
)
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if ($env:COMPUTERNAME -ne 'EXCH01' -or -not (Get-CimInstance Win32_ComputerSystem).PartOfDomain) { throw 'EXCH01 doit être joint au domaine.' }
$setup = Join-Path $MediaPath 'Setup.exe'
if (-not (Test-Path -LiteralPath $setup)) { throw "Setup.exe introuvable : $setup" }
if ($MediaPath -match '^[Dd]:') { throw 'D: est souvent le disque temporaire Azure. Monter ISO ailleurs.' }
if ($InitializeDataDisk) {
  if ($DataDiskNumber -lt 0) { throw 'Identifier le disque LUN 0 avec Get-Disk, puis fournir -DataDiskNumber.' }
  $disk = Get-Disk -Number $DataDiskNumber
  if ($disk.PartitionStyle -ne 'RAW' -or $disk.Size -lt 200GB -or $disk.Size -gt 300GB) { throw 'Le disque sélectionné doit être le disque de données neuf de 256 Go (RAW). Aucun formatage effectué.' }
  if (Get-Volume -DriveLetter E -ErrorAction SilentlyContinue) { throw 'E: déjà occupé. Aucun formatage effectué.' }
  if ($disk.IsOffline) { Set-Disk -Number $DataDiskNumber -IsOffline $false }
  if ((Get-Disk -Number $DataDiskNumber).IsReadOnly) { Set-Disk -Number $DataDiskNumber -IsReadOnly $false }
  $disk = Get-Disk -Number $DataDiskNumber
  $disk | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -UseMaximumSize -DriveLetter E | Format-Volume -FileSystem NTFS -NewFileSystemLabel 'ExchangeData' -Confirm:$false | Out-Null
}
$data = Get-Volume -DriveLetter E -ErrorAction SilentlyContinue
if (-not $data -or $data.FileSystem -ne 'NTFS' -or $data.Size -lt 200GB) { throw 'Préparer le disque Premium LUN 0 en E: (-InitializeDataDisk -DataDiskNumber N).' }
$features = Install-WindowsFeature Server-Media-Foundation,RSAT-ADDS,Web-Server
if ($features.RestartNeeded -eq 'Yes') { throw 'Redémarrer EXCH01 puis relancer ce script.' }
# Exchange Setup installs the remaining Windows features with /InstallWindowsComponents.
$vc = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Visual C\+\+ 201[23].*Redistributable.*\(x64\)' }
foreach ($year in '2012','2013') { if (-not ($vc | Where-Object DisplayName -Match $year)) { throw "Installer Microsoft Visual C++ $year Redistributable (x64) depuis la page Microsoft officielle." } }
$rewrite = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object DisplayName -Match 'IIS URL Rewrite Module 2'
if (-not $rewrite) { throw 'Installer IIS URL Rewrite Module 2.1 x64 depuis Microsoft avant Exchange Setup, puis relancer.' }
$ucma = Join-Path $MediaPath 'UCMARedist\UCMARunTimeSetup.exe'
if (-not (Test-Path -LiteralPath $ucma)) { throw 'UCMA absent du média Exchange.' }
if (-not (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object DisplayName -Match 'Unified Communications Managed API 4.0')) {
  $p = Start-Process -FilePath $ucma -ArgumentList '-q' -Wait -PassThru
  if ($p.ExitCode -notin @(0, 3010)) { throw "Échec UCMA ($($p.ExitCode))." }
  if ($p.ExitCode -eq 3010) { throw 'Redémarrer EXCH01, puis relancer ce script.' }
}
# Azure Windows v5 images may put the pagefile on the non-persistent D: drive.
$ramMiB = [int][math]::Ceiling((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB)
$pageMiB = [int][math]::Ceiling($ramMiB * 0.25)
$page = Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue
if (-not ($page | Where-Object { $_.Name -eq 'C:\pagefile.sys' -and $_.InitialSize -eq $pageMiB -and $_.MaximumSize -eq $pageMiB })) {
  Set-CimInstance -InputObject (Get-CimInstance Win32_ComputerSystem) -Property @{ AutomaticManagedPagefile = $false } | Out-Null
  $page | Remove-CimInstance
  New-CimInstance -ClassName Win32_PageFileSetting -Property @{ Name = 'C:\pagefile.sys'; InitialSize = $pageMiB; MaximumSize = $pageMiB } | Out-Null
  throw "Pagefile configuré sur le disque Premium C: ($pageMiB MiB). Redémarrer et relancer."
}
foreach ($path in @('E:\Exchange\DB','E:\Exchange\Logs')) { New-Item -ItemType Directory -Path $path -Force | Out-Null }
$license = '/IAcceptExchangeServerLicenseTerms_DiagnosticDataOFF'
if (-not (Get-ADObject -SearchBase (Get-ADRootDSE).configurationNamingContext -LDAPFilter '(objectClass=msExchOrganizationContainer)' -ErrorAction SilentlyContinue)) {
  & $setup $license '/PrepareAD' "/OrganizationName:$($c.exchangeOrganization)"
  if ($LASTEXITCODE -notin @(0,3010)) { throw "Préparation Exchange AD échouée : $LASTEXITCODE. Vérifier C:\ExchangeSetupLogs." }
  if ($LASTEXITCODE -eq 3010) { throw 'Redémarrer et relancer avant installation.' }
}
if (Test-Path 'C:\Program Files\Microsoft\Exchange Server\V15\Bin\RemoteExchange.ps1') { Write-Host 'Exchange semble déjà installé : vérifier le build et les HU.'; return }
& $setup $license '/Mode:Install' '/Role:Mailbox' '/InstallWindowsComponents' "/MdbName:$($c.exchangeDatabase)" "/DbFilePath:E:\Exchange\DB\$($c.exchangeDatabase).edb" '/LogFolderPath:E:\Exchange\Logs'
if ($LASTEXITCODE -notin @(0,3010)) { throw "Installation Exchange échouée : $LASTEXITCODE. Vérifier C:\ExchangeSetupLogs." }
Write-Host 'Installer les derniers SU/HU officiels, redémarrer, puis exécuter 04-Configure-Exchange.ps1 dans Exchange Management Shell.'
