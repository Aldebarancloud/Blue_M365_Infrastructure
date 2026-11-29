# Run on the Windows workstation in PowerShell 7 after DC01 promotion and second 01 run.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Installer Azure CLI et se connecter via az login.' }
& az account set --subscription $config.azure.subscriptionId
if ($LASTEXITCODE) { throw 'Abonnement Azure indisponible.' }
& az network vnet update --subscription $config.azure.subscriptionId --resource-group $config.azure.resourceGroup --name "$($config.azure.prefix)-vnet" --dns-servers $config.dcIp --output none
if ($LASTEXITCODE) { throw 'Mise à jour DNS du VNet échouée. Ne pas continuer les jointures.' }
$config.azure.domainDnsReady = $true
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($config | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
Write-Host "DNS VNet = $($config.dcIp). Redémarrer SYNC01 et EXCH01 pour appliquer la nouvelle configuration DHCP avant les jointures."
