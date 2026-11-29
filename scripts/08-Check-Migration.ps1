# Run on SYNC01 in Windows PowerShell 5.1 after starting the batch.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AdminUpn,[string]$BatchName = 'BlueDemo-Alice',[string]$UserEmail)
$ErrorActionPreference = 'Stop'
Import-Module ExchangeOnlineManagement -ErrorAction Stop
Connect-ExchangeOnline -UserPrincipalName $AdminUpn -ShowBanner:$false
try {
  Get-MigrationBatch -Identity $BatchName | Format-List Identity,Status,TotalCount,SyncedCount,FinalizedCount,FailedCount
  Get-MigrationUser -BatchId $BatchName | Get-MigrationUserStatistics | Format-Table Identity,Status,PercentComplete -AutoSize
  if ($UserEmail) { Get-Recipient -Identity $UserEmail | Format-List Identity,RecipientTypeDetails,PrimarySmtpAddress }
  Write-Host 'Si le lot est Synced, finaliser dans Exchange Admin Center ou exécuter Complete-MigrationBatch -Identity <nom> ; relancer ce contrôle ensuite.'
} finally { Disconnect-ExchangeOnline -Confirm:$false }
