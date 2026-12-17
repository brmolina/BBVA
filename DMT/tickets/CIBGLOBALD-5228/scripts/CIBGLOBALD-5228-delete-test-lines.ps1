# CIBGLOBALD-5228 - deletes from DMT_TCM_DEV the lines loaded from Diego's files (his Line IDs and the Q5228 copies, origin
# BulkImport, created from 2026-12-16) with their Line Product Items, team members and Passports; Risk Line Terms cascade.
# usage: powershell -File CIBGLOBALD-5228-delete-test-lines.ps1   (DMT_TCM_DEV only)
$d = Join-Path $PSScriptRoot 'delete'
foreach ($p in @(@('1-lpi','DMT_Line_Product_Item__c'),@('2-teammember','DMT_TeamMember__c'),@('3-passport','Passport__c'),@('4-line','DMT_Line__c'))) {
    $r = sf data query --target-org DMT_TCM_DEV --file "$d\$($p[0]).soql" --json 2>$null | ConvertFrom-Json
    $ids = @($r.result.records | % { $_.Id })
    if ($ids.Count -eq 0) { "$($p[1]): none"; continue }
    $csv = Join-Path $env:TEMP "del5228-$($p[0]).csv"
    [IO.File]::WriteAllText($csv, "Id`n" + ($ids -join "`n") + "`n", (New-Object Text.UTF8Encoding $false))
    $x = sf data delete bulk --target-org DMT_TCM_DEV --sobject $p[1] --file $csv --line-ending LF --wait 20 --json 2>$null | ConvertFrom-Json
    "$($p[1]): to delete $($ids.Count), processed $($x.result.jobInfo.numberRecordsProcessed), failed $($x.result.jobInfo.numberRecordsFailed) $($x.message)"
    if ($x.status -ne 0 -or $x.result.jobInfo.numberRecordsFailed -gt 0) { break }
}
$r = sf data query --target-org DMT_TCM_DEV --file "$d\4-line.soql" --json 2>$null | ConvertFrom-Json
"lines left: $($r.result.totalSize)"
