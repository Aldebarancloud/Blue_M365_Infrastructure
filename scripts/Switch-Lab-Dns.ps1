# Workstation, PowerShell 7. Prompts again for the same three VM passwords.
[CmdletBinding()]
param([string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
$config.azure.domainDnsReady = $true
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($config | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
& (Join-Path $PSScriptRoot 'Deploy-Lab.ps1') -ConfigPath $ConfigPath
if (-not $?) { throw 'Terraform a échoué : vérifier le plan et le state avant de poursuivre.' }
Write-Host "DNS VNet = $($config.dcIp). Redémarrer SYNC01 et EXCH01 avant les jointures AD."
