# Throwaway: runs the powershell blocks of part A of docs/draaiboek.md, literally and in order.
$text = (Get-Content ./docs/draaiboek.md -Raw) -replace "`r", ''
$partA = $text.Substring($text.IndexOf("# Deel A."), $text.IndexOf("# Deel B.") - $text.IndexOf("# Deel A."))
$heading = ''
foreach ($m in [regex]::Matches($partA, '(?ms)^## (?<h>[^\n]+)$|^```powershell\n(?<b>.*?)\n```')) {
    if ($m.Groups['h'].Success) { $heading = $m.Groups['h'].Value; continue }
    $block = $m.Groups['b'].Value
    if ($block -match 'Show-NexusFleet|git switch') { Write-Host "## SKIP [$heading]"; continue }
    foreach ($line in [scriptblock]::Create($block).Ast.EndBlock.Statements) {
        Write-Host "`n>>> [$heading] $($line.Extent.Text)"
        $clock = [Diagnostics.Stopwatch]::StartNew()
        try { . ([scriptblock]::Create($line.Extent.Text)) 6>&1 | Format-List | Out-String -Width 220 | ForEach-Object { $_.Trim() } | Write-Host }
        catch { Write-Host "!!! THROWN $($_.FullyQualifiedErrorId): $($_.Exception.Message)" }
        Write-Host ("--- {0:n0}s" -f $clock.Elapsed.TotalSeconds)
    }
}
