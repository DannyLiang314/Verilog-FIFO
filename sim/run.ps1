<#
  run.ps1 - compile the FIFO + testbench once, then elaborate and simulate
            tb_fifo once per DEPTH, and print a PASS/FAIL summary.

  Usage (from any folder):
    .\run.ps1                          # default depths, random seed
    .\run.ps1 -Depths 3,16             # only these depths
    .\run.ps1 -Seed 12345              # reproduce a run (seed is printed)
    .\run.ps1 -Width 32                # different data width
#>
param(
    [string[]] $Depths = @('1', '2', '3', '5', '12', '16', '64', '256'),
    [int]      $Width  = 8,
    [int]      $Seed   = -1             # -1 = pick a random seed
)

# Accept "3,16" as well as 3,16: when started with `powershell -File`, the list
# arrives as one string, so split it on commas ourselves before converting.
$Depths = @($Depths -split ',' | Where-Object { $_.Trim() } | ForEach-Object { [int]$_.Trim() })

$bin   = 'D:\AMDtools\2026.1\Vivado\bin'
$fifo  = Split-Path -Parent $PSScriptRoot          # ...\fifo (this script is in fifo\sim)
$rtl   = Join-Path $fifo 'rtl\fifo.v'
$tb    = Join-Path $fifo 'tb\tb_fifo.sv'
$build = Join-Path $PSScriptRoot 'build'           # xsim writes its files here

if ($Seed -lt 0) { $Seed = Get-Random -Minimum 1 -Maximum 2147483647 }

# xsim creates xsim.dir and logs in the current folder, so work inside build\
New-Item -ItemType Directory -Force $build | Out-Null
Push-Location $build
try {
    # ---- 1. Compile once (the source is the same for every depth) ----------
    Write-Host "Compiling..." -ForegroundColor Cyan
    & "$bin\xvlog.bat" $rtl -log xvlog_rtl.log | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "xvlog failed on fifo.v - see $build\xvlog_rtl.log" }
    & "$bin\xvlog.bat" -sv $tb -log xvlog_tb.log | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "xvlog failed on tb_fifo.sv - see $build\xvlog_tb.log" }

    # ---- 2. Elaborate + run once per depth --------------------------------
    $results = @()
    foreach ($d in $Depths) {
        $snap = "tb_w${Width}_d$d"
        Write-Host "Running WIDTH=$Width DEPTH=$d ..." -ForegroundColor Cyan

        # The `" puts literal quotes around NAME=VALUE; without them,
        # xelab.bat (a cmd script) splits the argument at the '='.
        & "$bin\xelab.bat" tb_fifo -s $snap `
            -generic_top "`"WIDTH=$Width`"" `
            -generic_top "`"DEPTH=$d`"" `
            -log "$snap.elab.log" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "xelab failed for DEPTH=$d - see $build\$snap.elab.log" }

        # xsim exits with 0 even when the test prints FAIL, so read the log
        & "$bin\xsim.bat" $snap -R -sv_seed $Seed -log "$snap.log" | Out-Null
        $log  = Get-Content "$snap.log" -Raw
        $line = [regex]::Match($log, '(?m)^(PASS|FAIL): \d+ reads checked.*$').Value.Trim()
        if (-not $line) { $line = 'no summary line - simulation did not finish?' }

        $results += [pscustomobject]@{
            Depth   = $d
            Result  = $(if ($line -like 'PASS:*') { 'PASS' } else { 'FAIL' })
            Summary = $line
            Log     = Join-Path $build "$snap.log"
        }
    }

    # ---- 3. Summary --------------------------------------------------------
    Write-Host "`nSeed: $Seed   (rerun with: .\run.ps1 -Seed $Seed)" -ForegroundColor Cyan
    $results | Format-Table Depth, Result, Summary -AutoSize | Out-Host

    $failed = @($results | Where-Object Result -eq 'FAIL')
    if ($failed.Count -gt 0) {
        Write-Host "$($failed.Count) of $($results.Count) depths FAILED. Logs:" -ForegroundColor Red
        $failed | ForEach-Object { Write-Host "  $($_.Log)" }
        exit 1
    }
    Write-Host "All $($results.Count) depths PASSED" -ForegroundColor Green
}
finally {
    Pop-Location        # always return to the folder you started in
}
