function Invoke-NexusPortainerApi {
    <#
    .SYNOPSIS
    Calls Portainer's REST API through Invoke-NexusApi, with the API key in Portainer's own header.

    .DESCRIPTION
    The one place the Portainer connector (src/connectors/Portainer/) talks to Portainer. It takes the usual
    Invoke-NexusApi splat (BaseUrl, Token, time-out, retries, AllowUnencryptedHttp: from Get-NexusApiParameter, or the
    step context's Api) and adds what is Portainer's: the token goes in the header Portainer.ApiKeyHeader (X-API-Key)
    instead of as a bearer token, and errors name Portainer (K27). The API key never leaves Invoke-NexusApi in any
    other way.

    Api.BaseUrl is the Portainer address with /api, so the paths here are Portainer's API paths without it, e.g.
    /endpoints.

    .PARAMETER Api
    The Invoke-NexusApi splat: BaseUrl, Token, TimeoutSeconds, RetryCount, AllowUnencryptedHttp.

    .PARAMETER Config
    The NexusFleet config (Get-NexusConfig); Portainer.ApiKeyHeader is used.

    .PARAMETER Method
    GET, POST, PUT or DELETE.

    .PARAMETER Path
    The API path, starting with /, e.g. /endpoints.

    .PARAMETER Body
    Optional data to send as JSON.

    .PARAMETER Form
    Optional data to send as a multipart form (POST /endpoints wants one).

    .EXAMPLE
    Invoke-NexusPortainerApi -Api (Get-NexusApiParameter -Session $session) -Config $config -Method GET -Path '/endpoints'

    Lists the environments of the connected Portainer.

    .EXAMPLE
    Invoke-NexusPortainerApi -Api $Context.Api -Config $Context.Config -Method DELETE -Path '/endpoints/7'

    Removes environment 7 (as the rollback of the step RegisterEnvironment does).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Api,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [ValidateSet('GET', 'POST', 'PUT', 'DELETE')]
        [string]$Method,

        [Parameter(Mandatory)]
        [ValidatePattern('^/')]
        [string]$Path,

        [object]$Body,

        [hashtable]$Form
    )

    $request = @{
        Method      = $Method
        Path        = $Path
        TokenHeader = $Config.Portainer.ApiKeyHeader
        Platform    = 'Portainer'
    }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $request.Body = $Body
    }
    if ($PSBoundParameters.ContainsKey('Form')) {
        $request.Form = $Form
    }
    Invoke-NexusApi @Api @request
}
