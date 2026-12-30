function Get-NexusContainerUndoScript {
    <#
    .SYNOPSIS
    The bash lines with which a step's Rollback takes its own container away and brings the one from before back.

    .DESCRIPTION
    AgentContainer, AgentProxy and PortainerAgent all replace a container the same way (K26): the old one is stopped and
    renamed to <name>-previous, then the new one starts. The installation can fail at any of those moments, so the
    container called <name> is not always the new one. Every new container therefore carries the label nexusfleet.install
    with the id of the installation, and only a container with this id is removed (#322).

    Afterwards the shell variable $old says what happened, for the step's own files:
      kept      the old container was never renamed; it still has its name
      restored  the old container was renamed back
      none      there was no container before this installation

    The old container is not started here: its files must be put back first. Then: docker start.

    .PARAMETER ContainerName
    The container's name.

    .PARAMETER InstallId
    The id of this installation (State.InstallId of the step context).

    .EXAMPLE
    $undo = Get-NexusContainerUndoScript -ContainerName 'nexusinfra-node-agent' -InstallId $Context.State.InstallId
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ContainerName,

        [Parameter(Mandatory)]
        [ValidatePattern('^[0-9a-f]+$')]
        [string]$InstallId
    )

    $name = ConvertTo-NexusShellArgument -Value $ContainerName
    $previous = ConvertTo-NexusShellArgument -Value "$ContainerName-previous"
    @"
label=`$(sudo -n docker inspect --format '{{index .Config.Labels "nexusfleet.install"}}' $name 2>/dev/null || true)
if [ "`$label" = $InstallId ]; then sudo -n docker rm -f $name >/dev/null 2>&1 || true; fi
if sudo -n docker inspect $name >/dev/null 2>&1; then old=kept
elif sudo -n docker inspect $previous >/dev/null 2>&1; then sudo -n docker rename $previous $name; old=restored
else old=none; fi
"@
}
