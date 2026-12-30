function Save-NexusUserConfig {
    <#
    .SYNOPSIS
    Writes settings into config.psd1 in the user folder, keeping the settings that are already there.

    .DESCRIPTION
    How NexusFleet remembers something for later sessions, e.g. the panel address of Connect-NexusInfra -BaseUrl
    (K19). The file has the same structure as config/nexusinfra.psd1 and is read by Get-NexusConfig between the
    defaults and the local override. You may edit it by hand too.

    Each setting is named 'Section.Key', e.g. 'Api.BaseUrl', or deeper: 'Agent.Proxy.Tls.Enabled'. The existing file is read, the given settings are put in
    it (replacing the same key), and the whole file is written again. The caller decides whether to write
    (ShouldProcess); this function just does it. Never put a secret in it: the file is plain text.

    .PARAMETER Setting
    The settings to write, as a hashtable: 'Section.Key' = value.

    .EXAMPLE
    Save-NexusUserConfig -Setting @{ 'Api.BaseUrl' = 'https://panel.example.com'; 'Api.AllowUnencryptedHttp' = $false }
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Setting
    )

    $path = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'
    $data = @{}
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $data = Import-PowerShellDataFile -LiteralPath $path
    }

    foreach ($key in $Setting.Keys) {
        # Walk down to the section that holds the last name, making the ones that are not there yet.
        $names = $key.Split('.')
        $section = $data
        foreach ($name in $names | Select-Object -SkipLast 1) {
            if ($section[$name] -isnot [hashtable]) {
                $section[$name] = @{}
            }
            $section = $section[$name]
        }
        $section[$names[-1]] = $Setting[$key]
    }

    $null = New-Item -Path (Split-Path -Path $path -Parent) -ItemType Directory -Force
    $header = '# Your NexusFleet settings (written by NexusFleet, e.g. Connect-NexusInfra -BaseUrl; you may edit it).' +
    "`n# Same structure as config/nexusinfra.psd1 of the module, with only the keys you change. Never put a secret here.`n"
    Set-Content -LiteralPath $path -Value ($header + (ConvertTo-NexusPsd1 -Value $data)) -Encoding utf8
    $path
}
