# Reveals saved VM passwords to the same Windows account that generated them.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$Reveal,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
if (-not $Reveal) { throw 'Utiliser -Reveal depuis une console privée.' }
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
$store = Join-Path $env:LOCALAPPDATA ("BlueM365Infrastructure\{0}\{1}\vm-admin-passwords.dpapi.json" -f $c.azure.subscriptionId, $c.azure.prefix)
if (-not (Test-Path -LiteralPath $store)) { throw 'Coffre DPAPI local introuvable pour cet abonnement/préfixe.' }
$encrypted = Get-Content -LiteralPath $store -Raw | ConvertFrom-Json
foreach ($role in @('dc','sync','exchange')) {
  $secret = ConvertTo-SecureString -String $encrypted.$role
  try {
    $plain = [System.Net.NetworkCredential]::new('', $secret).Password
    Write-Host "VM $role : $plain"
  } finally { $secret.Dispose(); $plain = $null }
}
