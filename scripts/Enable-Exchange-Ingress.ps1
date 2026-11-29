# Run from workstation in PowerShell 7 AFTER Exchange SU/HU + public CA certificate.
# Opens inbound 25/443 on EXCH01; this changes the Internet exposure of the lab.
[CmdletBinding()]
param([Parameter(Mandatory)][switch]$CertificateAndUpdatesVerified,[string]$ConfigPath = (Join-Path $PSScriptRoot '..\config\lab.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not $CertificateAndUpdatesVerified) { throw 'Vérifier au préalable le certificat public IIS/SMTP et les SU/HU Exchange.' }
if ($c.publicDns.mailHost -like '*.example.com' -or -not $c.publicDns.m365MxTarget) { throw 'Compléter publicDns avant publication Internet.' }
& az account set --subscription $c.azure.subscriptionId
if ($LASTEXITCODE) { throw 'Abonnement Azure indisponible.' }
$rg = $c.azure.resourceGroup
$prefix = $c.azure.prefix
$pipName = "$prefix-exchange-pip"
& az network public-ip show -g $rg -n $pipName --query id --output tsv 2>$null | Out-Null
if ($LASTEXITCODE) {
  & az network public-ip create -g $rg -n $pipName --sku Standard --allocation-method Static --location $c.azure.location --output none
  if ($LASTEXITCODE) { throw 'Création IP publique Exchange échouée.' }
}
# Add NSG rules before attaching the address; Bastion and the default deny remain in place.
foreach ($rule in @(@{name='Allow-Internet-SMTP';priority=110;port=25},@{name='Allow-Internet-HTTPS';priority=120;port=443})) {
  & az network nsg rule create -g $rg --nsg-name "$prefix-private-nsg" -n $rule.name --priority $rule.priority --direction Inbound --access Allow --protocol Tcp --source-address-prefixes Internet --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges $rule.port --output none
  if ($LASTEXITCODE) { throw "Règle NSG échouée : $($rule.name)." }
}
& az network nic ip-config update -g $rg --nic-name "$prefix-EXCH01-nic" --name internal --public-ip-address $pipName --output none
if ($LASTEXITCODE) { throw 'Association IP publique à EXCH01 échouée.' }
$ip = & az network public-ip show -g $rg -n $pipName --query ipAddress --output tsv
if ($LASTEXITCODE -or -not $ip) { throw 'Impossible de lire IP publique Exchange.' }
$c.azure.exchangeIngressEnabled = $true
[System.IO.File]::WriteAllText((Resolve-Path -LiteralPath $ConfigPath).Path, ($c | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
Write-Host "IP entrante Exchange = $ip ; créer A mail/autodiscover et MX initial chez hébergeur DNS. IP sortante SMTP = IP du NAT, différente."
