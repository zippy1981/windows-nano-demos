<#
.SYNOPSIS
Resolves the imports listed by scripts/pe_imports.py on the Windows this runs on, and reports the ones that fail.

.DESCRIPTION
Run it inside a Nano Server container (a -pwshlts base image). It loads each DLL and looks up each function with
GetProcAddress, so API sets and forwarded functions resolve exactly as they would for a real program. A DLL that
doesn't load, or a function that isn't found, would stop a program that imports it at load time.

.PARAMETER Path
The JSON file scripts/pe_imports.py wrote.

.PARAMETER OutputPath
Where to write the result as JSON: one row per DLL, with whether it loads, the Windows error code, the functions
that are missing, and the files that import it (delay-loaded imports are listed separately).

.EXAMPLE
pwsh -File C:\probe\Test-NanoImport.ps1 -Path C:\probe\imports.json -OutputPath C:\probe\result.json
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'

Add-Type -Namespace NanoImport -Name Native -MemberDefinition @'
[DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern IntPtr LoadLibraryExW(string name, IntPtr file, uint flags);
[DllImport("kernel32", CharSet = CharSet.Ansi, ExactSpelling = true)]
public static extern IntPtr GetProcAddress(IntPtr module, string name);
[DllImport("kernel32", EntryPoint = "GetProcAddress", ExactSpelling = true)]
public static extern IntPtr GetProcAddressByOrdinal(IntPtr module, IntPtr ordinal);
'@

$rows = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
$result = foreach ($group in $rows | Group-Object -Property dll) {
    $module = [NanoImport.Native]::LoadLibraryExW($group.Name, [IntPtr]::Zero, 0)
    $errorCode = if ($module -eq [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::GetLastWin32Error() } else { 0 }
    $missing = @()
    if ($module -ne [IntPtr]::Zero) {
        $missing = @($group.Group.functions | Sort-Object -Unique | Where-Object {
                $address = if ($_.StartsWith('#')) {
                    [NanoImport.Native]::GetProcAddressByOrdinal($module, [IntPtr][int]$_.Substring(1))
                }
                else { [NanoImport.Native]::GetProcAddress($module, $_) }
                $address -eq [IntPtr]::Zero
            })
    }
    [pscustomobject]@{
        dll       = $group.Name
        loads     = $module -ne [IntPtr]::Zero
        error     = $errorCode
        missing   = $missing
        files     = @($group.Group | Where-Object { -not $_.delay } | ForEach-Object file | Sort-Object -Unique)
        delayOnly = @($group.Group | Where-Object delay | ForEach-Object file | Sort-Object -Unique)
    }
}
ConvertTo-Json -InputObject @($result) -Depth 4 | Set-Content -LiteralPath $OutputPath
$bad = @($result | Where-Object { -not $_.loads -or $_.missing })
"$(@($result).Count) DLLs checked, $($bad.Count) with problems"
