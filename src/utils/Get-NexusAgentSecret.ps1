function Get-NexusAgentSecret {
    <#
    .SYNOPSIS
    Finds the agent's two secrets: the broker URL and the INTERNAL_API_TOKEN.

    .DESCRIPTION
    One place decides where the secrets of a run come from, in this order (K23):

    1. the values given (Install-NexusNode's -RabbitMqUrl and -InternalApiToken);
    2. what Set-NexusAgentSecret stored: a value set by hand overrides the .env;
    3. NexusInfra's own .env (Get-NexusControlPlaneSecret), when ControlPlane.EnvFile is set.

    When nothing is given or stored and no .env is set, the error of step 2 stands: it says to run
    Set-NexusAgentSecret. Any other error of step 2 (a vault that cannot be read) is never hidden by the .env.

    .PARAMETER Config
    The config (Get-NexusConfig).

    .PARAMETER RabbitMqUrl
    The broker URL given by the caller, if any.

    .PARAMETER InternalApiToken
    The INTERNAL_API_TOKEN given by the caller, if any.

    .EXAMPLE
    $secrets = Get-NexusAgentSecret -Config $config -RabbitMqUrl $RabbitMqUrl -InternalApiToken $InternalApiToken
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [securestring]$RabbitMqUrl,

        [securestring]$InternalApiToken
    )

    $fromEnv = $null
    $names = $Config.Agent.SecretNames
    $wanted = @(
        @{ Key = 'RabbitMqUrl'; Given = $RabbitMqUrl; Name = $names.RabbitMqUrl; Label = 'RABBITMQ_URL' }
        @{ Key = 'InternalApiToken'; Given = $InternalApiToken; Name = $names.InternalApiToken; Label = 'INTERNAL_API_TOKEN' }
    )
    $secrets = @{}
    foreach ($item in $wanted) {
        if ($item.Given) {
            $secrets[$item.Key] = $item.Given
            continue
        }
        try {
            $secrets[$item.Key] = Get-NexusStoredToken -SecretName $item.Name -Label $item.Label `
                -StoreHint "Set-NexusAgentSecret, set ControlPlane.EnvFile so NexusFleet reads NexusInfra's .env, or pass -$($item.Key)"
        }
        catch {
            $caught = $_
            # Only "nothing stored here" falls through to the .env; a vault that fails is reported as it is.
            $nothingStored = $caught.FullyQualifiedErrorId -like 'NexusFleet.TokenNotStored*' -or
            $caught.FullyQualifiedErrorId -like 'NexusFleet.SecretManagementMissing*'
            if (-not $nothingStored) {
                throw $caught
            }
            if (-not $Config.ControlPlane.EnvFile) {
                # Nothing given, nothing stored, no .env set: one error with every way, the simplest first (#225).
                $message = "The node's agent needs $($item.Label) (and the other agent secret), and NexusFleet has none. " +
                "Fix, the simplest first: tell NexusFleet where NexusInfra's .env is, so it reads the values itself " +
                "(Start-NexusFleetSetup asks for it; or set ControlPlane.EnvFile, plus ControlPlane.Host and ControlPlane.User " +
                "for a .env on the panel's server, in config.psd1 in your NexusFleet folder, $(Get-NexusUserFolder)); or " +
                "store them once with Set-NexusAgentSecret (needs SecretManagement on this computer); or pass " +
                "-RabbitMqUrl and -InternalApiToken. ($($caught.Exception.Message))"
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new($message), 'NexusFleet.AgentSecretMissing', 'ObjectNotFound', $item.Label))
            }
            if (-not $fromEnv) {
                $fromEnv = Get-NexusControlPlaneSecret -Config $Config
            }
            $secrets[$item.Key] = $fromEnv[$item.Key]
        }
    }
    $secrets
}
