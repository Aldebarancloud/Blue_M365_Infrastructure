# Workstation, after public DNS cutover and client/mail flow checks.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$DnsCutoverVerified,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
if (-not $DnsCutoverVerified) { throw 'Terminer les vérifications du cutover avant fermeture.' }
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
$c.azure.exchangeIngressEnabled = $false
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($c | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
& (Join-Path $PSScriptRoot 'Deploy-Lab.ps1') -ConfigPath $ConfigPath
if (-not $?) { throw 'Terraform a échoué : vérifier le plan et le state avant de poursuivre.' }
Write-Host 'Publication Internet Exchange supprimée par Terraform. AD et Entra Connect restent en service.'
