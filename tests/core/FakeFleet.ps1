# Shared by the install tests (not a test file itself): a fake fleet that answers like real hosts and a real panel.
# The mocks of Invoke-NexusHostCommand and Invoke-NexusApi call these functions, which read and change a plain
# hashtable ($Fake), so a test can run the real steps through the real step runner, run them twice, make one step
# fail, and then look at what "happened" on the host and in NexusInfra. Nothing here reaches a network.
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Test data: fake secrets, never real ones.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', '',
    Justification = 'Test data: the fake login password of a fake host.')]
param()

function Get-FakeFleet {
    # Hosts by address: Docker installed? agent container running? FailAt makes one kind of change fail there.
    # Nodes by id, as NexusInfra stores them. Changes lists every changing call, in order.
    @{
        Hosts        = @{}
        Nodes        = @{}
        Heartbeating = @{}
        NeverHealthy = $false
        Unreachable  = [System.Collections.Generic.List[string]]::new()
        # Nodes that host a running server: NexusInfra refuses to delete them (409).
        Busy         = [System.Collections.Generic.List[string]]::new()
        FailAt       = $null
        Changes      = [System.Collections.Generic.List[string]]::new()
        # The broker's users by name (K45): Password, and Permission (configure/write/read on '/') or $null.
        BrokerUsers  = @{}
        # A NexusInfra with a token per node (K50): GET /nodes names agentToken, and calls to an agent need the right token.
        AgentTokens  = $false
    }
}

function Add-FakeHost {
    # -Readiness: a fresh host (K24). NeedsKey refuses every login without the password; NeedsSudo lets the key in, but
    # sudo -n fails. The bootstrap (a command with visudo) with the right -Password makes it ready.
    param([hashtable]$Fake, [string]$Address, [switch]$Docker, [switch]$Agent, [string]$NodeId,
        [ValidateSet('', 'NeedsKey', 'NeedsSudo')][string]$Readiness = '', [string]$Password = 'fake-login')
    $Fake.Hosts[$Address] = @{ Docker = [bool]$Docker; Agent = [bool]$Agent; NodeId = $NodeId; Readiness = $Readiness; Password = $Password }
    if ($Agent) { $Fake.Heartbeating[$NodeId] = $true }
}

function Get-FakeHostInfo {
    # -Outbound: reach outbound, the agent connects to the control plane over the agent link (docs/agent-link.md).
    param([string]$Name, [string]$Address, [switch]$Outbound)
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.Host'; Name = $Name; Address = $Address; Port = 22; User = 'fleet'
        Location = 'home'; Role = $null; KeyFile = $null
        Reach    = if ($Outbound) { 'outbound' } else { 'direct' }
        AgentUrl = if ($Outbound) { $null } else { "http://${Address}:9100" }
    }
}

function Get-FakeSession {
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.Session'; BaseUrl = 'http://localhost:9400'
        Token = (ConvertTo-SecureString -String 'nxi_fake' -AsPlainText -Force)
        User = 'admin@example.com'; PlatformRole = 'owner'; TimeoutSeconds = 5; RetryCount = 0; AllowUnencryptedHttp = $false
        Features = @('agent-link'); ConnectedAt = [datetime]::UtcNow
    }
}

function Get-FakeSecretSet {
    @{
        RabbitMqUrl      = ConvertTo-SecureString -String 'amqp://fleet:Br0ker-pass@broker:5672' -AsPlainText -Force
        InternalApiToken = ConvertTo-SecureString -String 'internal-T0ken' -AsPlainText -Force
    }
}

function Get-FakeCommandResult {
    param([string]$HostName, [int]$ExitCode = 0, [string[]]$StdOut = @(), [string]$StdErr = '')
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.CommandResult'; HostName = $HostName; ExitCode = $ExitCode; StdOut = $StdOut -join "`n"
        StdErr = $StdErr; Succeeded = $ExitCode -eq 0; TransportFailed = $ExitCode -eq 255
    }
}

function Invoke-FakeHostCommand {
    # -Secret: the stdin lines of the command. The agent's first line is its broker URL (kept as BrokerUrl, K45); the
    # agent proxy with TLS (K34) needs them too.
    param([hashtable]$Fake, [string]$HostName, [string]$Command, [securestring]$Password, [securestring[]]$Secret)
    $state = $Fake.Hosts[$HostName]
    if (-not $state) {
        return Get-FakeCommandResult -HostName $HostName -ExitCode 255 -StdErr 'Connection timed out'
    }
    $passwordOk = $Password -and [System.Net.NetworkCredential]::new('', $Password).Password -eq $state.Password
    if ($Password -and -not $passwordOk) {
        return Get-FakeCommandResult -HostName $HostName -ExitCode 255 -StdErr "fleet@${HostName}: Permission denied (publickey,password)."
    }
    if ($state.Readiness -eq 'NeedsKey' -and -not $passwordOk) {
        return Get-FakeCommandResult -HostName $HostName -ExitCode 255 -StdErr "fleet@${HostName}: Permission denied (publickey,password)."
    }
    $fail = { param($Kind) $Fake.FailAt -eq $Kind -or $Fake.FailAt -eq "$Kind@$HostName" }

    switch -Regex ($Command) {
        # The step AgentProxy (K33): its commands name the proxy container and never the agent's. Proxy holds the hash
        # of the Caddyfile it runs with; ProxyPrevious the one kept until the installation succeeded. With TLS (K34) it
        # also holds the certificate written on the host (the first stdin line, base64) and the fingerprint label.
        '(?s)^(?!.*nexusinfra-node-agent).*nexusfleet-agent-proxy' {
            # AgentReachable asks who the proxy refused (K54): Refused is that address.
            if ($Command -match 'docker logs') {
                $line = if ($state.Refused) { '{"request":{"remote_ip":"' + $state.Refused + '","uri":"/disk"}}' }
                return Get-FakeCommandResult -HostName $HostName -StdOut @($line | Where-Object { $_ })
            }
            if ($Command -match 'restored=yes') {
                if ($state.Proxy) { $Fake.Changes.Add("$HostName remove proxy") }
                $state.Proxy = $null
                if ($state.ProxyPrevious) {
                    $Fake.Changes.Add("$HostName restore previous proxy")
                    $state.Proxy = $state.ProxyPrevious
                    $state.ProxyPrevious = $null
                    return Get-FakeCommandResult -HostName $HostName -StdOut 'restored=yes'
                }
                return Get-FakeCommandResult -HostName $HostName
            }
            if ($Command -match 'docker rename|docker run') {
                if ($state.Proxy) {
                    $Fake.Changes.Add("$HostName keep previous proxy")
                    $state.ProxyPrevious = $state.Proxy
                    $state.Proxy = $null
                }
                if ($Command -match 'docker run') {
                    $Fake.Changes.Add("$HostName start proxy")
                    if (& $fail 'AgentProxy') { return Get-FakeCommandResult -HostName $HostName -ExitCode 125 -StdErr 'docker: address already in use.' }
                    $state.Proxy = @{
                        Hash             = [regex]::Match($Command, "nexusfleet\.caddyfile=([0-9a-f]+)").Groups[1].Value
                        Image            = [regex]::Match($Command, "docker run .* '([^']+)' >/dev/null").Groups[1].Value
                        CertificateLabel = [regex]::Match($Command, "nexusfleet\.certificate=([0-9a-f]+)").Groups[1].Value
                        Certificate      = if ($Secret) { [System.Net.NetworkCredential]::new('', $Secret[0]).Password } else { '' }
                    }
                }
                return Get-FakeCommandResult -HostName $HostName
            }
            if ($Command -match 'sha256sum') {
                if (-not $state.Proxy) { return Get-FakeCommandResult -HostName $HostName -StdOut 'exists=no' }
                return Get-FakeCommandResult -HostName $HostName -StdOut 'exists=yes', "image=$($state.Proxy.Image)", 'running=true',
                'restart=unless-stopped', 'network=host', "label=$($state.Proxy.Hash)", "file=$($state.Proxy.Hash)",
                "certfile=$($state.Proxy.Certificate)", "keyfile=$(if ($state.Proxy.Certificate) { 'yes' } else { 'no' })",
                "certificate=$($state.Proxy.CertificateLabel)"
            }
            # Complete: the kept proxy goes.
            if ($state.ProxyPrevious) { $Fake.Changes.Add("$HostName remove previous proxy") }
            $state.ProxyPrevious = $null
            return Get-FakeCommandResult -HostName $HostName
        }
        # The step BrokerUser (K45) reads the broker URL from the agent's env file.
        "sed -n 's/\^RABBITMQ_URL=" {
            $url = if ($state.Agent) { $state.BrokerUrl } else { $null }
            return Get-FakeCommandResult -HostName $HostName -StdOut @($url | Where-Object { $_ })
        }
        # The step AgentToken (K50) reads the agent's own token from its env file.
        "sed -n 's/\^AGENT_TOKEN=" {
            $token = if ($state.Agent) { $state.OwnToken } else { $null }
            return Get-FakeCommandResult -HostName $HostName -StdOut @($token | Where-Object { $_ })
        }
        'visudo' {
            $Fake.Changes.Add("$HostName prepare")
            $state.Readiness = ''
            return Get-FakeCommandResult -HostName $HostName -StdOut 'key=added', 'sudo=configured'
        }
        '^sudo -n true$' {
            return Get-FakeCommandResult -HostName $HostName -ExitCode $(if ($state.Readiness -eq 'NeedsSudo') { 1 } else { 0 })
        }
        'apt-get .*install' {
            $Fake.Changes.Add("$HostName install docker")
            if (& $fail 'Docker') { return Get-FakeCommandResult -HostName $HostName -ExitCode 100 -StdErr 'E: Unable to locate package docker.io' }
            $state.Docker = $true
            return Get-FakeCommandResult -HostName $HostName
        }
        'apt-get remove' {
            $Fake.Changes.Add("$HostName remove docker")
            $state.Docker = $false
            return Get-FakeCommandResult -HostName $HostName
        }
        # After the install script above, which also contains this test: the step's checks.
        'command -v docker' {
            return Get-FakeCommandResult -HostName $HostName -ExitCode $(if ($state.Docker) { 0 } else { 1 })
        }
        # AgentContainer pulls the agent image on its own, before it changes anything (#279).
        '^sudo -n docker pull' {
            if (& $fail 'AgentPull') { return Get-FakeCommandResult -HostName $HostName -ExitCode 1 -StdErr 'Error response from daemon: manifest unknown' }
            return Get-FakeCommandResult -HostName $HostName
        }
        'docker run' {
            # An agent that runs now is stopped and kept as <name>-previous before the new one starts (#243).
            if ($state.Agent) {
                $Fake.Changes.Add("$HostName keep previous agent")
                $state.Previous = @{ NodeId = $state.NodeId; LinkUrl = $state.LinkUrl; InternalToken = $state.InternalToken; OwnToken = $state.OwnToken }
                $state.Agent = $false
                if ($state.NodeId) { $Fake.Heartbeating.Remove($state.NodeId) }
            }
            $Fake.Changes.Add("$HostName start agent")
            if (& $fail 'AgentContainer') { return Get-FakeCommandResult -HostName $HostName -ExitCode 125 -StdErr 'docker: port is already allocated.' }
            $state.Agent = $true
            if ($Secret) { $state.BrokerUrl = [System.Net.NetworkCredential]::new('', $Secret[0]).Password }
            # The token this agent accepts (the second stdin line), and whether it is the node's own.
            $state.InternalToken = if ($Secret) { [System.Net.NetworkCredential]::new('', $Secret[1]).Password } else { $null }
            $state.OwnToken = if ($Command -match "'AGENT_TOKEN' ") { $state.InternalToken } else { $null }
            $state.NodeId = [regex]::Match($Command, "'NODE_ID' '([^']+)'").Groups[1].Value
            $state.LinkUrl = [regex]::Match($Command, "'AGENT_LINK_URL' '([^']+)'").Groups[1].Value
            $state.ReportKeys = $Command -match "'REPORT_KEYS' 'node'"
            # With Broker.Tls (K53): the CA the script writes, as the hash of its file.
            $state.CaHash = $null
            if ($Command -match "'NODE_EXTRA_CA_CERTS' " -and $Command -match "printf '%s' '(?<ca>[A-Za-z0-9+/=]+)' \| base64 -d") {
                $state.CaHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([Convert]::FromBase64String($Matches.ca))).ToLowerInvariant()
            }
            $state.AgentUrl = [regex]::Match($Command, "'AGENT_URL' '([^']+)'").Groups[1].Value
            # -p 9100:9100 (every address) or -p 127.0.0.1:9100:9100 (only this host, behind the agent proxy).
            $state.Publish = [regex]::Match($Command, '-p ([0-9]\S*)').Groups[1].Value
            # An outbound agent opens its link once it has a token minted for its node.
            $node = $Fake.Nodes[$state.NodeId]
            if ($state.LinkUrl -and $node -and $node.linkToken) { $node.linked = $true }
            # Like a real agent, the first heartbeat arrives a moment later: the next GET /nodes still says offline.
            if (-not $Fake.NeverHealthy) { $Fake.Heartbeating[$state.NodeId] = 'soon' }
            return Get-FakeCommandResult -HostName $HostName
        }
        'docker start' {
            # The rollback of AgentContainer: the new container goes, the one kept as <name>-previous comes back.
            $Fake.Changes.Add("$HostName remove agent")
            if ($state.Agent -and $state.NodeId) { $Fake.Heartbeating.Remove($state.NodeId) }
            $state.Agent = $false
            if (-not $state.Previous) {
                if ($state.NodeId -and $Fake.Nodes[$state.NodeId]) { $Fake.Nodes[$state.NodeId].linked = $false }
                return Get-FakeCommandResult -HostName $HostName
            }
            $Fake.Changes.Add("$HostName restore previous agent")
            $state.Agent = $true
            $state.NodeId = $state.Previous.NodeId
            $state.LinkUrl = $state.Previous.LinkUrl
            $state.InternalToken = $state.Previous.InternalToken
            $state.OwnToken = $state.Previous.OwnToken
            $state.Previous = $null
            if (-not $Fake.NeverHealthy) { $Fake.Heartbeating[$state.NodeId] = 'soon' }
            return Get-FakeCommandResult -HostName $HostName -StdOut 'restored=yes'
        }
        '^sudo -n docker rm -f \S*-previous' {
            # Complete of AgentContainer: the new agent is healthy, the kept one goes.
            if ($state.Previous) { $Fake.Changes.Add("$HostName remove previous agent") }
            $state.Previous = $null
            return Get-FakeCommandResult -HostName $HostName
        }
        'docker inspect' {
            $proxyThere = "proxy=$(if ($state.Proxy -or $state.ProxyPrevious) { 'yes' } else { 'no' })"
            if (-not $state.Agent) { return Get-FakeCommandResult -HostName $HostName -StdOut 'exists=no', $proxyThere }
            # A direct agent publishes its port and knows its AGENT_URL; an outbound agent has only its link URL.
            $reach = if ($state.LinkUrl) { @("env=AGENT_LINK_URL=$($state.LinkUrl)") }
            elseif ($state.Publish -like '127.0.0.1:*') { @('port=9100->9100/tcp', 'published=9100/tcp -> 127.0.0.1:9100', "env=AGENT_URL=$($state.AgentUrl)") }
            else { @('port=9100->9100/tcp', 'published=9100/tcp -> 0.0.0.0:9100', 'published=9100/tcp -> [::]:9100', "env=AGENT_URL=http://${HostName}:9100") }
            return Get-FakeCommandResult -HostName $HostName -StdOut (@(
                    'exists=yes', 'image=ghcr.io/tombomeke-studios/nexusinfra/node-agent:community', 'running=true', 'restart=unless-stopped',
                    'mount=/var/run/docker.sock:/var/run/docker.sock', 'mount=nexusinfra-backups:/var/lib/nexusinfra/backups',
                    'host=host.docker.internal:host-gateway', "env=NODE_ID=$($state.NodeId)", $proxyThere) + $reach + @(if ($state.ReportKeys) { 'env=REPORT_KEYS=node' }) +
                @(if ($state.CaHash) { 'env=NODE_EXTRA_CA_CERTS=/etc/nexusinfra/nexusfleet-ca.pem', "ca=$($state.CaHash)" }))
        }
        'docker rm -f' {
            $Fake.Changes.Add("$HostName remove agent")
            if (& $fail 'RemoveAgent') { return Get-FakeCommandResult -HostName $HostName -ExitCode 1 -StdErr 'Error response from daemon: removal in progress' }
            $state.Agent = $false
            if ($state.NodeId) { $Fake.Heartbeating.Remove($state.NodeId) }
            if ($state.NodeId -and $Fake.Nodes[$state.NodeId]) { $Fake.Nodes[$state.NodeId].linked = $false }
            # Remove-NexusNode takes the agent proxy (K33) with the agent.
            if ($Command -match 'nexusfleet-agent-proxy' -and ($state.Proxy -or $state.ProxyPrevious)) {
                $Fake.Changes.Add("$HostName remove proxy")
                $state.Proxy = $null
                $state.ProxyPrevious = $null
            }
            return Get-FakeCommandResult -HostName $HostName
        }
    }
    throw "the fake host does not know this command: $Command"
}

function Invoke-FakeBrokerCommand {
    # The mock of Invoke-NexusBrokerCommand (K45): rabbitmqctl on the control plane, against $Fake.BrokerUsers.
    # FailAt 'BrokerUser' makes creating a user fail; BrokerUnreachable makes every call fail as an unreachable
    # control plane does.
    param([hashtable]$Fake, [string]$Script)
    $ok = { param([string[]]$StdOut = @()) Get-FakeCommandResult -HostName 'control-plane' -StdOut $StdOut }
    if ($Fake.BrokerUnreachable) {
        throw [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new(
                'Could not reach the broker: cannot reach the control plane cp.example.com over ssh (Connection timed out). Fix: check that this computer reaches cp.example.com over ssh as admin (ControlPlane.Host, User, Port, KeyFile).'),
            'NexusFleet.ControlPlaneUnreachable', 'ConnectionError', 'cp.example.com')
    }
    $name = [regex]::Match($Script, "(delete_user |set_permissions -p / |list_user_permissions --formatter json |delete_queue )'([^']+)'").Groups[2].Value
    switch -Regex ($Script) {
        # A user with its password hash (K45): made, or given the new hash when it exists. PasswordHash as RabbitMQ keeps it.
        '^rmq_import ' {
            $definitions = [regex]::Match($Script, "^rmq_import '(.*)'$").Groups[1].Value | ConvertFrom-Json
            foreach ($user in $definitions.users) {
                if ($Fake.BrokerUsers.ContainsKey($user.name)) {
                    $Fake.Changes.Add("broker new password $($user.name)")
                    $Fake.BrokerUsers[$user.name].PasswordHash = $user.password_hash
                }
                else {
                    $Fake.Changes.Add("broker add user $($user.name)")
                    if ($Fake.FailAt -eq 'BrokerUser') { throw 'Could not create the broker user: Error: validation failed' }
                    $Fake.BrokerUsers[$user.name] = @{ PasswordHash = $user.password_hash; Algorithm = $user.hashing_algorithm; Permission = $null }
                }
            }
            return & $ok
        }
        'set_permissions' {
            # 'name' 'configure' 'write' 'read' && then either the topic rights ('name' 'write' 'read') or their removal.
            $rights = [regex]::Matches($Script, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value }
            $permission = [pscustomobject]@{ vhost = '/'; configure = $rights[1]; write = $rights[2]; read = $rights[3]; topicWrite = $null; topicRead = $null }
            if ($Script -match 'set_topic_permissions') {
                $permission.topicWrite = $rights[5]
                $permission.topicRead = $rights[6]
            }
            if (($Fake.BrokerUsers[$name].Permission | ConvertTo-Json -Compress) -ne ($permission | ConvertTo-Json -Compress)) {
                $Fake.Changes.Add("broker set rights $name")
            }
            $Fake.BrokerUsers[$name].Permission = $permission
            return & $ok
        }
        'delete_queue' {
            $Fake.Changes.Add("broker delete queue $name")
            return & $ok
        }
        'delete_user' {
            $Fake.Changes.Add("broker delete user $name")
            $Fake.BrokerUsers.Remove($name)
            return & $ok
        }
        'list_users --formatter json' {
            $users = @($Fake.BrokerUsers.Keys | ForEach-Object { @{ user = $_; tags = @() } }) + @(@{ user = 'fleet'; tags = @('administrator') })
            $permissions = @($Fake.BrokerUsers[$name].Permission | Where-Object { $_ })
            $topic = @($permissions | Where-Object topicWrite | ForEach-Object { @{ vhost = '/'; exchange = 'finvault.events'; write = $_.topicWrite; read = $_.topicRead } })
            return & $ok @((ConvertTo-Json -InputObject $users -Depth 3), '--nexusfleet--', (ConvertTo-Json -InputObject $permissions -Depth 3),
                '--nexusfleet--', (ConvertTo-Json -InputObject $topic -Depth 3))
        }
        'list_users' {
            return & $ok
        }
    }
    throw "the fake broker does not know this script: $Script"
}

function Get-FakeFingerprint {
    param([string]$Pem)
    $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($Pem)
    $certificate.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
}

function Invoke-FakeApi {
    param([hashtable]$Fake, [string]$Method, [string]$Path, [object]$Body)
    switch ($Method) {
        'GET' {
            # GET /nodes/<id>/disk: NexusInfra asks the agent itself. Unreachable lists agents it cannot call.
            if ($Path -match '^/nodes/([^/]+)/disk$') {
                $id = $Matches[1]
                $outboundWithoutLink = $Fake.Nodes[$id].connection -eq 'outbound' -and -not $Fake.Nodes[$id].linked
                if (-not $Fake.Heartbeating[$id] -or $Fake.Unreachable -contains $id -or $outboundWithoutLink) {
                    throw [System.InvalidOperationException]::new('NexusInfra API GET /nodes/x/disk failed 502. NexusInfra says: fetch failed')
                }
                # With AgentTokens: the agent refuses every token but its own.
                $running = $Fake.Hosts.Values | Where-Object { $_.Agent -and $_.NodeId -eq $id } | Select-Object -First 1
                $sent = if ($Fake.Nodes[$id].agentTokenValue) { $Fake.Nodes[$id].agentTokenValue } else { 'internal-T0ken' }
                if ($Fake.AgentTokens -and $running.InternalToken -cne $sent) {
                    throw [System.InvalidOperationException]::new('NexusInfra API GET /nodes/x/disk failed 502. NexusInfra says: the agent answered 401')
                }
                return [pscustomobject]@{ measuredAt = '2026-11-04T10:00:00Z'; deployments = @() }
            }
            return @($Fake.Nodes.Values | ForEach-Object {
                    $node = $_.Clone()
                    # The API never shows a link token, only whether the link is up.
                    $node.Remove('linkToken')
                    if ($Fake.AgentTokens) { $node.agentToken = [bool]$node.agentTokenValue }
                    $node.Remove('agentTokenValue')
                    $node.agentCa = if ($node.agentCaPem) { Get-FakeFingerprint -Pem $node.agentCaPem }
                    $node.Remove('agentCaPem')
                    $beat = $Fake.Heartbeating[$node.id]
                    $node.health = if ($beat -eq $true) { 'healthy' } else { 'offline' }
                    if ($beat -eq 'soon') { $Fake.Heartbeating[$node.id] = $true }
                    [pscustomobject]$node
                })
        }
        'POST' {
            # POST /nodes/<id>/link-token: a new link token for that node; the old one (and its link) stop working.
            if ($Path -match '^/nodes/([^/]+)/link-token$') {
                $id = $Matches[1]
                $Fake.Changes.Add("POST /nodes/$id/link-token")
                $Fake.Nodes[$id].linkToken = "link-$id-$($Fake.Changes.Count)"
                $Fake.Nodes[$id].linked = $false
                return [pscustomobject]@{ token = $Fake.Nodes[$id].linkToken }
            }
            # POST /nodes/<id>/agent-token (K50): the node's own token; NexusInfra uses only that one from now on.
            if ($Path -match '^/nodes/([^/]+)/agent-token$') {
                $id = $Matches[1]
                $Fake.Changes.Add("POST /nodes/$id/agent-token")
                if ($Fake.FailAt -eq 'AgentToken') { throw [System.InvalidOperationException]::new('NexusInfra says: SECRETS_KEY is not set.') }
                $Fake.Nodes[$id].agentTokenValue = "nxa_$id-$($Fake.Changes.Count)"
                return [pscustomobject]@{ token = $Fake.Nodes[$id].agentTokenValue }
            }
            $Fake.Changes.Add("POST /nodes $($Body.id)")
            if ($Fake.FailAt -eq 'RegisterNode' -or $Fake.FailAt -eq "RegisterNode@$($Body.id)") {
                throw [System.InvalidOperationException]::new('NexusInfra answered 403 Forbidden.')
            }
            $connection = if ($Body.connection) { $Body.connection } else { 'direct' }
            $kept = $Fake.Nodes[$Body.id].agentTokenValue
            $keptCa = $Fake.Nodes[$Body.id].agentCaPem
            $Fake.Nodes[$Body.id] = @{ id = $Body.id; name = $Body.name; location = $Body.location; agentUrl = $Body.agentUrl; connection = $connection; linked = $false; agentTokenValue = $kept; agentCaPem = $keptCa }
            return [pscustomobject]$Fake.Nodes[$Body.id]
        }
        'PUT' {
            # PUT /nodes/<id>/agent-ca (K54): the CA of this node's agent; the answer names the one it replaces.
            $id = $Path -replace '^/nodes/([^/]+)/agent-ca$', '$1'
            $Fake.Changes.Add("PUT /nodes/$id/agent-ca")
            $previous = $Fake.Nodes[$id].agentCaPem
            $Fake.Nodes[$id].agentCaPem = $Body.certificate
            return [pscustomobject]@{ agentCa = Get-FakeFingerprint -Pem $Body.certificate; previous = $previous }
        }
        'DELETE' {
            if ($Path -match '^/nodes/([^/]+)/agent-ca$') {
                $Fake.Changes.Add("DELETE /nodes/$($Matches[1])/agent-ca")
                $Fake.Nodes[$Matches[1]].agentCaPem = $null
                return
            }
            if ($Path -match '^/nodes/([^/]+)/agent-token$') {
                $Fake.Changes.Add("DELETE /nodes/$($Matches[1])/agent-token")
                $Fake.Nodes[$Matches[1]].agentTokenValue = $null
                return
            }
            $id = $Path -replace '^/nodes/', ''
            $Fake.Changes.Add("DELETE /nodes/$id")
            if ($Fake.Busy -contains $id) {
                $refused = [System.InvalidOperationException]::new('NexusInfra says: node still hosts a running deployment')
                throw [System.Management.Automation.ErrorRecord]::new($refused, 'NexusApi.Conflict', 'ResourceExists', $null)
            }
            $Fake.Nodes.Remove($id)
            # Like the real panel: the next heartbeat of an agent that still runs creates the node again, bare.
            if ($Fake.Heartbeating[$id]) {
                $Fake.Nodes[$id] = @{ id = $id; name = $id; location = $null; agentUrl = $null; connection = 'direct'; linked = $false }
            }
            return
        }
    }
    throw "the fake panel does not know: $Method $Path"
}

# A preflight that passes, without ssh (the preflight itself is tested in Invoke-NexusHostPreflight.Tests.ps1).
function Get-FakePreflight {
    param([pscustomobject]$HostInfo, [string]$FailStep)
    [pscustomobject]@{
        PSTypeName = 'NexusFleet.PreflightResult'; Host = $HostInfo.Name; Address = $HostInfo.Address
        Success = -not $FailStep; Step = $(if ($FailStep) { $FailStep }); Error = $(if ($FailStep) { "$FailStep failed" })
        Checks = @([pscustomobject]@{ Name = 'Reachable'; Status = 'Pass'; Detail = 'answers' })
    }
}
