function Get-NexusConfig {
    <#
    .SYNOPSIS
    Reads and validates the NexusInfra-specific configuration.

    .DESCRIPTION
    Reads config/nexusinfra.psd1 and applies, each on top of the one before, when they exist (K19):

      1. config/nexusinfra.psd1          the defaults of the module
      2. <user folder>/config.psd1       your own settings, e.g. the panel address Connect-NexusInfra remembers
      3. the local override              the file $env:NEXUSFLEET_CONFIG names, or else config/nexusinfra.local.psd1

    The most specific wins, as with git config: a file for this session or this clone beats your user settings,
    which beat the defaults. Then every value is checked against a list of rules. An empty Broker.Host (the default)
    becomes the host of Api.BaseUrl: the broker runs on the control plane. All problems are reported in one
    error, so a broken config can be fixed in one go. Returns the config as a hashtable, e.g. $config.Agent.Port.

    .PARAMETER Path
    The config file. Default: config/nexusinfra.psd1 of the module.

    .PARAMETER UserPath
    Your own settings. Default: config.psd1 in the user folder (Get-NexusUserFolder).

    .PARAMETER LocalPath
    The optional local override. Default: the file $env:NEXUSFLEET_CONFIG names, and when it is not set,
    nexusinfra.local.psd1 next to the config file. So you switch between overrides (the node lab, a VM demo) by
    setting one environment variable, without copying files. A file the variable names must exist: a typo would
    otherwise quietly run against the wrong panel.

    .EXAMPLE
    $config = Get-NexusConfig
    $config.Agent.Image
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../../config/nexusinfra.psd1'),

        [string]$UserPath,

        [string]$LocalPath
    )

    if (-not (Test-Path -Path $Path -PathType Leaf)) {
        throw "NexusFleet config file not found: '$Path'."
    }
    # A clean full path for messages (no 'src/utils/../../').
    $Path = (Resolve-Path -Path $Path).ProviderPath
    if (-not $UserPath) {
        $UserPath = Join-Path -Path (Get-NexusUserFolder) -ChildPath 'config.psd1'
    }
    if (-not $LocalPath -and $env:NEXUSFLEET_CONFIG) {
        if (-not (Test-Path -Path $env:NEXUSFLEET_CONFIG -PathType Leaf)) {
            throw "NEXUSFLEET_CONFIG names the config file '$env:NEXUSFLEET_CONFIG', which does not exist."
        }
        $LocalPath = $env:NEXUSFLEET_CONFIG
    }
    if (-not $LocalPath) {
        $configFolder = Split-Path -Path $Path -Parent
        $LocalPath = Join-Path -Path $configFolder -ChildPath 'nexusinfra.local.psd1'
        # A local file with almost the right name (nexusinfra.local.psd, nexusinfra.local.psd1.txt) is not read,
        # and without a word the defaults (localhost) would be used. Say so, with the name that is needed.
        if (-not (Test-Path -Path $LocalPath -PathType Leaf)) {
            $nearMisses = @(Get-ChildItem -Path $configFolder -Filter 'nexusinfra*local*' -File -ErrorAction SilentlyContinue)
            foreach ($file in $nearMisses) {
                Write-Warning ("NexusFleet does not read '$($file.Name)' in $configFolder`: only a file named exactly " +
                    "'nexusinfra.local.psd1' is read. Rename it if it holds your settings.")
            }
        }
    }

    $config = $null
    $filesRead = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $Path, $UserPath, $LocalPath) {
        if (-not (Test-Path -Path $file -PathType Leaf)) {
            continue
        }
        $filesRead.Add($file)
        try {
            # Import-PowerShellDataFile only accepts data, never runs code from the file.
            $data = Import-PowerShellDataFile -Path $file -ErrorAction Stop
        }
        catch {
            throw "NexusFleet cannot read config file '$file': $($_.Exception.Message)"
        }
        $config = if ($null -eq $config) { $data } else { Merge-NexusHashtable -Base $config -Override $data }
    }

    # One rule per value: where it is, what it must be (for the message), and the check itself.
    $rules = @(
        @{ Key = 'Platform'; Expect = 'a connector name (letters and digits), e.g. NexusInfra'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z][A-Za-z0-9]*$' } }
        @{ Key = 'Api.BaseUrl'; Expect = 'an http(s) URL'; Test = { param($v) $v -is [string] -and $v -match '^https?://\S+$' } }
        @{ Key = 'Api.TimeoutSeconds'; Expect = 'a whole number 1-300'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 300 } }
        @{ Key = 'Api.RetryCount'; Expect = 'a whole number 0-10'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 10 } }
        @{ Key = 'Api.AllowUnencryptedHttp'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Api.SkipCertificateCheck'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Api.SecretName'; Expect = 'a secret name (letters, digits, . _ -)'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z0-9._-]+$' } }
        @{ Key = 'Agent.Image'; Expect = 'an image name'; Test = { param($v) $v -is [string] -and $v -match '^\S+$' } }
        @{ Key = 'Agent.ContainerName'; Expect = 'a Docker container name'; Test = { param($v) $v -is [string] -and $v -match '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' } }
        @{ Key = 'Agent.Port'; Expect = 'a port number 1-65535'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 65535 } }
        @{ Key = 'Agent.RestartPolicy'; Expect = "'unless-stopped' or 'always' (other policies leave the node offline after a reboot)"; Test = { param($v) $v -in 'unless-stopped', 'always' } }
        @{ Key = 'Agent.BackupVolume'; Expect = 'a Docker volume name'; Test = { param($v) $v -is [string] -and $v -match '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' } }
        @{ Key = 'Agent.BackupMountPath'; Expect = 'an absolute Linux path'; Test = { param($v) $v -is [string] -and $v -match '^/\S*$' } }
        @{ Key = 'Agent.DockerSocket'; Expect = 'an absolute Linux path'; Test = { param($v) $v -is [string] -and $v -match '^/\S*$' } }
        @{ Key = 'Agent.HostGateway'; Expect = "'<name>:host-gateway'"; Test = { param($v) $v -is [string] -and $v -match '^\S+:host-gateway$' } }
        @{ Key = 'Agent.EnvNames.NodeId'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.RabbitMqUrl'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.InternalApiToken'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.AgentUrl'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.AgentToken'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.ExtraCa'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.CaFile'; Expect = 'an absolute path on the host'; Test = { param($v) $v -is [string] -and $v -match '^/[^\s]+$' } }
        @{ Key = 'Agent.EnvNames.ReportKeys'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.PerNodeToken'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Agent.EnvNames.LinkUrl'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.LinkToken'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.EnvNames.LinkInsecure'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Agent.Link.Url'; Expect = "'' (derived from Api.BaseUrl) or a ws:// or wss:// URL"; Test = { param($v) $v -is [string] -and ($v -eq '' -or $v -match '^wss?://\S+$') } }
        @{ Key = 'Agent.Link.Path'; Expect = 'a URL path starting with /'; Test = { param($v) $v -is [string] -and $v -match '^/\S*$' } }
        @{ Key = 'Agent.EnvFile'; Expect = 'an absolute Linux path to a file'; Test = { param($v) $v -is [string] -and $v -match '^(/[A-Za-z0-9._-]+)+$' } }
        @{ Key = 'Agent.SecretNames.RabbitMqUrl'; Expect = 'a secret name (letters, digits, . _ -)'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z0-9._-]+$' } }
        @{ Key = 'Agent.SecretNames.InternalApiToken'; Expect = 'a secret name (letters, digits, . _ -)'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z0-9._-]+$' } }
        @{ Key = 'Agent.Proxy.Enabled'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Agent.Proxy.Image'; Expect = 'an image name'; Test = { param($v) $v -is [string] -and $v -match '^\S+$' } }
        @{ Key = 'Agent.Proxy.ContainerName'; Expect = 'a Docker container name'; Test = { param($v) $v -is [string] -and $v -match '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' } }
        @{ Key = 'Agent.Proxy.Port'; Expect = 'a port number 1-65535'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 65535 } }
        # Every entry goes into the Caddyfile on the hosts: one IP address or CIDR range each (Test-NexusAddressRange).
        @{ Key = 'Agent.Proxy.AllowFrom'; Expect = "a list of IP addresses or CIDR ranges, e.g. @('10.0.0.2')"; Test = { param($v) @($v | Where-Object { $_ -isnot [string] -or -not (Test-NexusAddressRange -Value $_) }).Count -eq 0 } }
        @{ Key = 'Agent.Proxy.ConfigFile'; Expect = 'an absolute Linux path to a file'; Test = { param($v) $v -is [string] -and $v -match '^(/[A-Za-z0-9._-]+)+$' } }
        @{ Key = 'Agent.Proxy.Tls.Enabled'; Expect = "`$true, `$false or 'Auto'"; Test = { param($v) $v -is [bool] -or $v -eq 'Auto' } }
        @{ Key = 'Agent.Proxy.Tls.ValidDays'; Expect = 'a number of days 1-3650'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 3650 } }
        @{ Key = 'Agent.Proxy.Tls.RenewDays'; Expect = 'a number of days 0-3650'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 3650 } }
        @{ Key = 'Agent.Proxy.Tls.CertificateFile'; Expect = 'an absolute Linux path to a file'; Test = { param($v) $v -is [string] -and $v -match '^(/[A-Za-z0-9._-]+)+$' } }
        @{ Key = 'Agent.Proxy.Tls.KeyFile'; Expect = 'an absolute Linux path to a file'; Test = { param($v) $v -is [string] -and $v -match '^(/[A-Za-z0-9._-]+)+$' } }
        @{ Key = 'Docker.Package'; Expect = 'a Debian package name'; Test = { param($v) $v -is [string] -and $v -match '^[a-z0-9][a-z0-9.+-]+$' } }
        @{ Key = 'Docker.AptLockTimeoutSeconds'; Expect = 'a whole number 0-3600'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 3600 } }
        @{ Key = 'Broker.Host'; Expect = "a host name or IP address, or '' (the panel's host)"; Test = { param($v) $v -is [string] -and ($v -eq '' -or $v -match '^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$') } }
        @{ Key = 'Broker.Port'; Expect = 'a port number 1-65535'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 65535 } }
        @{ Key = 'Broker.Tls'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Broker.PerNodeUser'; Expect = '$true or $false'; Test = { param($v) $v -is [bool] } }
        @{ Key = 'Broker.ContainerName'; Expect = 'a Docker container name'; Test = { param($v) $v -is [string] -and $v -match '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' } }
        @{ Key = 'ControlPlane.EnvFile'; Expect = "'' (not used) or the path of NexusInfra's .env"; Test = { param($v) $v -is [string] -and $v -notmatch '[\x00-\x1f]' } }
        @{ Key = 'ControlPlane.Host'; Expect = "'' (this computer) or a host name or IP address"; Test = { param($v) $v -is [string] -and ($v -eq '' -or $v -match '^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*)$') } }
        @{ Key = 'ControlPlane.User'; Expect = "'' or a Linux user name"; Test = { param($v) $v -is [string] -and ($v -eq '' -or $v -match '^[a-z_][a-z0-9_-]{0,31}$') } }
        @{ Key = 'ControlPlane.Port'; Expect = 'a port number 1-65535'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 65535 } }
        @{ Key = 'ControlPlane.KeyFile'; Expect = "'' (ssh's default key) or a key file path"; Test = { param($v) $v -is [string] } }
        @{ Key = 'Ssh.ConnectTimeoutSeconds'; Expect = 'a whole number 1-300'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 300 } }
        @{ Key = 'Ssh.KnownHostsFile'; Expect = "a file path or ''"; Test = { param($v) $v -is [string] } }
        @{ Key = 'Ssh.ServerAliveIntervalSeconds'; Expect = 'a whole number 0-300 (0 = off)'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 300 } }
        @{ Key = 'Ssh.ServerAliveCountMax'; Expect = 'a whole number 1-100'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 100 } }
        @{ Key = 'Preflight.MinDiskFreeMB'; Expect = 'a whole number 0-1000000'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 1000000 } }
        @{ Key = 'Preflight.SupportedOs'; Expect = "a list of OS ids, e.g. @('ubuntu')"; Test = { param($v) @($v).Count -ge 1 -and @($v | Where-Object { $_ -isnot [string] -or $_ -notmatch '^[a-z0-9._-]+$' }).Count -eq 0 } }
        @{ Key = 'Preflight.ThrottleLimit'; Expect = 'a whole number 1-256'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 256 } }
        @{ Key = 'Install.ThrottleLimit'; Expect = 'a whole number 1-256'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 256 } }
        @{ Key = 'Health.DegradedAfterSeconds'; Expect = 'a whole number 1-300'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 300 } }
        @{ Key = 'Health.OfflineAfterSeconds'; Expect = 'a whole number 1-300'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 300 } }
        @{ Key = 'Health.VerifyTimeoutSeconds'; Expect = 'a whole number 1-3600'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 3600 } }
        @{ Key = 'Health.PollIntervalSeconds'; Expect = 'a whole number 1-60'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 60 } }
        @{ Key = 'Maintenance.Servers'; Expect = "'Keep', 'Stop' or 'Move'"; Test = { param($v) $v -is [string] -and $v -in 'Keep', 'Stop', 'Move' } }
        @{ Key = 'Maintenance.StopTimeoutSeconds'; Expect = 'a whole number 1-3600'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 3600 } }
        @{ Key = 'Maintenance.MoveTimeoutSeconds'; Expect = 'a whole number 1-86400'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 86400 } }
        @{ Key = 'Log.Directory'; Expect = "a folder path or ''"; Test = { param($v) $v -is [string] } }
        @{ Key = 'Log.KeepRuns'; Expect = 'a whole number 0-10000 (0 keeps every run)'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 10000 } }
        @{ Key = 'Servers.PageSize'; Expect = 'a whole number 1-200 (NexusInfra gives at most 200 per page)'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 200 } }
        @{ Key = 'Secrets.Store'; Expect = "'Auto', 'File' or 'SecretManagement'"; Test = { param($v) $v -is [string] -and $v -in 'Auto', 'File', 'SecretManagement' } }
        @{ Key = 'Portainer.ApiKeyHeader'; Expect = 'an HTTP header name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z][A-Za-z0-9-]*$' } }
        @{ Key = 'Portainer.GroupId'; Expect = 'a whole number 1 or more (a Portainer environment group)'; Test = { param($v) $v -is [int] -and $v -ge 1 } }
        @{ Key = 'Portainer.AgentSecretName'; Expect = 'a secret name (letters, digits, . _ -)'; Test = { param($v) $v -is [string] -and $v -match '^[A-Za-z0-9._-]+$' } }
        @{ Key = 'Portainer.VerifyTimeoutSeconds'; Expect = 'a whole number 1-3600'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 3600 } }
        @{ Key = 'Portainer.PollIntervalSeconds'; Expect = 'a whole number 1-60'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 60 } }
        @{ Key = 'PortainerAgent.Image'; Expect = 'an image name'; Test = { param($v) $v -is [string] -and $v -match '^\S+$' } }
        @{ Key = 'PortainerAgent.ContainerName'; Expect = 'a Docker container name'; Test = { param($v) $v -is [string] -and $v -match '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' } }
        @{ Key = 'PortainerAgent.Port'; Expect = 'a port number 1-65535'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 65535 } }
        @{ Key = 'PortainerAgent.RestartPolicy'; Expect = "'always' or 'unless-stopped' (other policies leave the environment down after a reboot)"; Test = { param($v) $v -in 'always', 'unless-stopped' } }
        @{ Key = 'PortainerAgent.DockerSocket'; Expect = 'an absolute Linux path'; Test = { param($v) $v -is [string] -and $v -match '^/\S*$' } }
        @{ Key = 'PortainerAgent.VolumesPath'; Expect = 'an absolute Linux path'; Test = { param($v) $v -is [string] -and $v -match '^/\S*$' } }
        @{ Key = 'PortainerAgent.EnvFile'; Expect = 'an absolute Linux path to a file'; Test = { param($v) $v -is [string] -and $v -match '^(/[A-Za-z0-9._-]+)+$' } }
        @{ Key = 'PortainerAgent.SecretEnvName'; Expect = 'an environment variable name'; Test = { param($v) $v -is [string] -and $v -match '^[A-Z_][A-Z0-9_]*$' } }
        @{ Key = 'Servers.BulkMaxIds'; Expect = 'a whole number 1-100 (NexusInfra refuses more than 100)'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 100 } }
        @{ Key = 'Backup.KeepLast'; Expect = 'a whole number 0-1000 (0 = no limit; NexusInfra takes at most 1000)'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 1000 } }
        @{ Key = 'Backup.KeepDays'; Expect = 'a whole number 0-3650 (0 = no limit; NexusInfra takes at most 3650)'; Test = { param($v) $v -is [int] -and $v -ge 0 -and $v -le 3650 } }
        @{ Key = 'Backup.TimeoutSeconds'; Expect = 'a whole number 1-300'; Test = { param($v) $v -is [int] -and $v -ge 1 -and $v -le 300 } }
    )

    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($rule in $rules) {
        # Walk the dotted key: 'Agent.EnvNames.NodeId' -> $config['Agent']['EnvNames']['NodeId']. A plain assignment,
        # not the output of an if: that would turn an empty list (@()) into $null, and so into "missing".
        $value = $config
        $found = $true
        foreach ($part in $rule.Key.Split('.')) {
            if ($value -is [hashtable] -and $value.ContainsKey($part)) {
                $value = $value[$part]
            }
            else {
                $found = $false
            }
        }

        if (-not $found) {
            $problems.Add("$($rule.Key) is missing")
        }
        elseif (-not (& $rule.Test $value)) {
            $problems.Add("$($rule.Key) must be $($rule.Expect), but is '$value'")
        }
    }

    # Rules that compare two values. Only checked when both values passed their own rule.
    $health = $config.Health
    if ($health.DegradedAfterSeconds -is [int] -and $health.OfflineAfterSeconds -is [int] -and
        $health.OfflineAfterSeconds -le $health.DegradedAfterSeconds) {
        $problems.Add('Health.OfflineAfterSeconds must be greater than Health.DegradedAfterSeconds')
    }

    # The agent proxy needs to know whom to let through, and cannot listen on the port the agent is published on.
    $proxy = $config.Agent.Proxy
    # TLS is something the proxy does (K34): without the proxy there is nothing to serve the certificate.
    if ($proxy.Tls.Enabled -is [bool] -and $proxy.Tls.Enabled -and $proxy.Enabled -ne $true) {
        $problems.Add('Agent.Proxy.Tls.Enabled needs Agent.Proxy.Enabled: the agent proxy serves the TLS certificate (K34)')
    }
    if ($proxy.Tls.ValidDays -is [int] -and $proxy.Tls.RenewDays -is [int] -and $proxy.Tls.RenewDays -ge $proxy.Tls.ValidDays) {
        $problems.Add('Agent.Proxy.Tls.RenewDays must be less than Agent.Proxy.Tls.ValidDays, or every installation would renew the certificate')
    }
    if ($proxy.Port -is [int] -and $proxy.Port -eq $config.Agent.Port) {
        $problems.Add('Agent.Proxy.Port must differ from Agent.Port: the agent is published on 127.0.0.1 at Agent.Port, the proxy listens on Agent.Proxy.Port')
    }

    # A broker user per node is made over ssh on the control plane (K45): NexusFleet must know where that is.
    if ($config.Broker.PerNodeUser -eq $true -and (-not $config.ControlPlane.Host -or -not $config.ControlPlane.User)) {
        $problems.Add('Broker.PerNodeUser needs ControlPlane.Host and ControlPlane.User: NexusFleet makes the broker users over ssh on the control plane (K45)')
    }

    if ($problems.Count -gt 0) {
        throw "NexusFleet config is not valid (read from: $($filesRead -join ', ')):`n- " + ($problems -join "`n- ")
    }

    # 'Auto' (the default): TLS to the agents when the connected NexusInfra takes the CA of a node through its API (K54).
    $session = Get-Variable -Name 'NexusSession' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($proxy.Tls.Enabled -is [string]) {
        $proxy.Tls.Enabled = $proxy.Enabled -and $null -ne $session -and 'agent-ca' -in $session.Features
    }

    # An empty Broker.Host means: the broker runs on the control plane, so the nodes reach it on the panel's host (F2).
    # Connected, that is the session's PublicUrl: the panel's public address when NexusFleet talks to it on localhost
    # (Connect-NexusFleet, K25). [uri] puts an IPv6 host in brackets; the broker check and the URL want it without.
    if ($config.Broker.Host -eq '') {
        $source = $config.Api.BaseUrl
        if ($session -and $session.PSObject.Properties['PublicUrl'] -and $session.PublicUrl) {
            $source = $session.PublicUrl
        }
        $config.Broker.Host = ([uri]$source).Host.Trim('[', ']')
    }

    $config
}
