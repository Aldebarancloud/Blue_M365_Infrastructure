# Generates a password for use in this lab. Do not paste it into a CSV or commit it.
[CmdletBinding()]
param([ValidateRange(12,123)][int]$Length = 24)
. (Join-Path $PSScriptRoot 'Lab-Password.ps1')
New-LabPassword -Length $Length
