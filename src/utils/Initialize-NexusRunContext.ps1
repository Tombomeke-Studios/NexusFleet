function Initialize-NexusRunContext {
    <#
    .SYNOPSIS
    Creates the context of one NexusFleet run: a RunId, the log folder and the secrets to redact.

    .DESCRIPTION
    Every public cmdlet calls this once at the start of a run and passes the result to Write-NexusLog.
    The context is a plain object, so it can go into ForEach-Object -Parallel runspaces with $using:
    (module variables do not exist there). The log folder is created even under -WhatIf, because a dry
    run is logged too.

    One user command is one run, also when a cmdlet calls another (Add-NexusNode, Update-NexusNode, Sync-NexusFleet
    and Start-NexusFleetSetup call Install-NexusNode and others, #245). The calling cmdlet puts its run in the module
    variable $script:NexusActiveRun while it calls the others; this function then returns that run, with the new
    secrets added, instead of starting a second log folder.

    .PARAMETER LogRoot
    The folder that holds one subfolder per run (config Log.Directory). Empty or not given: logs/ in the user folder
    (Get-NexusUserFolder, K19). It is created when it does not exist yet.

    .PARAMETER KeepRuns
    How many run folders to keep in the log root, this run included (config Log.KeepRuns). Older ones are removed.
    0 keeps every run. Under -WhatIf nothing is removed.

    .PARAMETER Secret
    Values that must never appear in a log, such as the API token. Empty values are ignored.

    .EXAMPLE
    $context = Initialize-NexusRunContext -Secret $apiToken
    Write-NexusLog -Context $context -Message 'Run started'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$LogRoot,

        [ValidateRange(0, 10000)]
        [int]$KeepRuns = 0,

        [AllowNull()]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Secret = @()
    )

    # Called by a cmdlet that another cmdlet called: log into the caller's run.
    $active = Get-Variable -Name 'NexusActiveRun' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($active) {
        foreach ($item in $Secret | Where-Object { -not [string]::IsNullOrEmpty($_) }) {
            Add-NexusLogSecret -Context $active -Secret $item
        }
        return $active
    }

    # Empty (the default of Log.Directory) means logs/ in the user folder, so the logs do not depend on the folder you
    # run NexusFleet from (K19).
    if ([string]::IsNullOrWhiteSpace($LogRoot)) {
        $LogRoot = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'logs'
    }

    # Sortable by time, and unique even when two runs start in the same second.
    $runId = '{0}-{1}' -f [datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ'), [guid]::NewGuid().ToString('N').Substring(0, 6)
    $logDirectory = Join-Path -Path $LogRoot -ChildPath $runId

    # -WhatIf:$false: a caller's -WhatIf must not stop the log folder from being created.
    New-Item -Path $logDirectory -ItemType Directory -Force -WhatIf:$false | Out-Null

    # Keep only the newest runs. Only folders named like a RunId are looked at, so nothing else in the folder is ever
    # removed. The names start with the time, so sorting by name sorts by age. A dry run removes nothing.
    if ($KeepRuns -gt 0 -and -not $WhatIfPreference) {
        $runFolders = Get-ChildItem -Path $LogRoot -Directory | Where-Object Name -Match '^\d{8}T\d{6}Z-[0-9a-f]{6}$' |
            Sort-Object -Property Name -Descending
        foreach ($folder in $runFolders | Select-Object -Skip $KeepRuns) {
            try {
                Remove-Item -LiteralPath $folder.FullName -Recurse -Force -ErrorAction Stop
            }
            catch {
                # An old log that cannot be removed (a file still open) is no reason to stop a run.
                Write-Warning -Message "NexusFleet could not remove the old log folder $($folder.FullName): $($_.Exception.Message)"
            }
        }
    }

    [pscustomobject]@{
        PSTypeName   = 'NexusFleet.RunContext'
        RunId        = $runId
        LogDirectory = $logDirectory
        # What every host is busy with (Write-NexusProgress), shared by all parallel runspaces.
        Progress     = [System.Collections.Concurrent.ConcurrentDictionary[string, object]]::new()
        # An empty string would "match" between every two characters, so it is dropped. Longest first: when one secret
        # is part of another (the broker password in the broker URL), the longer one is then replaced as a whole.
        # Which security warnings this run already gave (Install-NexusNode, K52): each one once, however often it is called.
        Warned       = [System.Collections.Generic.List[string]]::new()
        Secrets      = @($Secret | Where-Object { -not [string]::IsNullOrEmpty($_) } | Sort-Object -Property Length -Descending)
    }
}
