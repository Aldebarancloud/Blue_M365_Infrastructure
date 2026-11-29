# Workstation, PowerShell 7. Apply Terraform only after Exchange is patched and certified.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$CertificateAndUpdatesVerified,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not $CertificateAndUpdatesVerified) { throw 'Vérifier le certificat public IIS/SMTP et les SU/HU Exchange.' }
if ($c.publicDns.mailHost -like '*.example.com' -or -not $c.publicDns.m365MxTarget) { throw 'Compléter publicDns avant publication Internet.' }
$c.azure.exchangeIngressEnabled = $true
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($c | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
& (Join-Path $PSScriptRoot 'Deploy-Lab.ps1') -ConfigPath $ConfigPath
if (-not $?) { throw 'Terraform a échoué : vérifier le plan et le state avant de poursuivre.' }
$infra = (Resolve-Path (Join-Path $PSScriptRoot '..\infra')).Path
& terraform "-chdir=$infra" output exchange_public_ip
if ($LASTEXITCODE) { throw 'Impossible de lire IP publique Exchange dans le state Terraform.' }
Write-Host 'Créer ensuite les enregistrements publics du sous-domaine chez OVHcloud. IP NAT sortante distincte.'
