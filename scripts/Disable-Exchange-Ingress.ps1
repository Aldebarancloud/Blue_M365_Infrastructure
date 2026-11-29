# Run from workstation after 09 -Verify, 10 and 11 to remove public exposure.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$DnsCutoverVerified,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not $DnsCutoverVerified) { throw 'Terminer les vérifications du cutover avant fermeture.' }
& az account set --subscription $c.azure.subscriptionId
if ($LASTEXITCODE) { throw 'Abonnement Azure indisponible.' }
$rg = $c.azure.resourceGroup
$prefix = $c.azure.prefix
& az network nic ip-config update -g $rg --nic-name "$prefix-EXCH01-nic" -n internal --public-ip-address null --output none
if ($LASTEXITCODE) { throw 'Impossible de dissocier IP Exchange ; aucune suppression de règle NSG effectuée.' }
foreach ($name in @('Allow-Internet-SMTP','Allow-Internet-HTTPS')) {
  & az network nsg rule delete -g $rg --nsg-name "$prefix-private-nsg" -n $name --output none
  if ($LASTEXITCODE) { throw "Échec suppression règle NSG $name." }
}
& az network public-ip delete -g $rg -n "$prefix-exchange-pip" --output none
if ($LASTEXITCODE) { throw 'IP publique dissociée mais pas supprimée ; vérifier dans Azure.' }
$c.azure.exchangeIngressEnabled = $false
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($c | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
Write-Host 'Publication Internet Exchange supprimée. AD et Entra Connect restent en service.'
