# Shared by the tests of the menus: a person who presses keys. Read-NexusKey is mocked to take the next key of a queue;
# when the queue is empty the test fails, instead of waiting for a key forever.
function ConvertTo-FakeKey {
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -eq 'Ctrl+A') {
        return [System.ConsoleKeyInfo]::new([char]1, [System.ConsoleKey]::A, $false, $false, $true)
    }
    if ($Name -eq 'Space') {
        return [System.ConsoleKeyInfo]::new(' ', [System.ConsoleKey]::Spacebar, $false, $false, $false)
    }
    if ($Name.Length -eq 1) {
        # A letter, digit or - as typed; only KeyChar matters for these.
        $key = if ($Name -match '[a-z]') { [System.ConsoleKey]$Name.ToUpperInvariant() } else { [System.ConsoleKey]::OemMinus }
        return [System.ConsoleKeyInfo]::new($Name, $key, $false, $false, $false)
    }
    [System.ConsoleKeyInfo]::new([char]0, [System.ConsoleKey]$Name, $false, $false, $false)
}

function Get-FakeKeyQueue {
    param([string[]]$Name = @())
    $queue = [System.Collections.Generic.Queue[object]]::new()
    foreach ($item in $Name) { $queue.Enqueue((ConvertTo-FakeKey -Name $item)) }
    , $queue
}
