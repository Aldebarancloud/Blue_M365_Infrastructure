# Cryptographic password generator compatible with Azure VM and AD complexity rules.
function New-LabPassword {
  param([ValidateRange(12,123)][int]$Length = 24)
  $groups = @('abcdefghijkmnopqrstuvwxyz', 'ABCDEFGHJKLMNPQRSTUVWXYZ', '23456789', '!@#%_-+')
  $alphabet = $groups -join ''
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try {
    function Get-RandomIndex([int]$Count, $Generator) {
      $bytes = [byte[]]::new(4)
      $range = [uint64]4294967296
      $limit = $range - ($range % [uint64]$Count)
      do {
        $Generator.GetBytes($bytes)
        $number = [System.BitConverter]::ToUInt32($bytes, 0)
      } while ([uint64]$number -ge $limit)
      return [int]([uint64]$number % [uint64]$Count)
    }
    $characters = [System.Collections.Generic.List[char]]::new()
    foreach ($group in $groups) { $characters.Add($group[(Get-RandomIndex $group.Length $rng)]) }
    while ($characters.Count -lt $Length) { $characters.Add($alphabet[(Get-RandomIndex $alphabet.Length $rng)]) }
    for ($i = $characters.Count - 1; $i -gt 0; $i--) {
      $j = Get-RandomIndex ($i + 1) $rng
      $temporary = $characters[$i]
      $characters[$i] = $characters[$j]
      $characters[$j] = $temporary
    }
    return -join $characters.ToArray()
  } finally { $rng.Dispose() }
}
