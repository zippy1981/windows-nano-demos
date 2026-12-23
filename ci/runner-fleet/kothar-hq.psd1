# kothar-hq's organization runners on this host: the configuration the RunnerFleet module reads (the schema is in
# kothar-hq/windows-runner-fleet's README). Two runners, <COMPUTERNAME>-kothar1 and -kothar2, registered to the
# organization in its Default runner group (GitHub Free has no other groups), so every kothar-hq repository can use
# them, kothar-hq/windows-runner-fleet-images first. Its SEC-0001 records the security model: approval for every
# outside contributor's workflow runs, and the kothar-windows label, which only workflows meant for this host name.
# Start it with the wrappers and -ConfigPath, for example:
#   ./ci/runner-fleet/Start-RunnerFleet.ps1 -ConfigPath ./ci/runner-fleet/kothar-hq.psd1 -WhatIf
# Never put a token here: the module gets one with the gh CLI (an organization administrator) each time it starts.
@{
    SchemaVersion = 1
    GitHub        = @{
        Scope = 'Org'
        Owner = 'kothar-hq'
    }
    # The same prefix as fleet.psd1, so Stop-ActionRunners.ps1 -IncludeFleet drains these runners with the rest.
    Prefix        = 'windows-nano-'
    Project       = 'windows-nano-kothar'
    Runner        = @{
        Image      = 'docker.io/zippy1981/windows-nano-gh-runner:2022'
        Count      = 2
        NameFormat = '{ComputerName}-kothar{N}'
        Labels     = @('nanoserver', 'docker', 'kothar-windows')
    }
    # Its own network: two compose projects can't both create windows-nano-ci. 172.31.250.0/24 is the fleet's and
    # 172.31.251.0/24 the Compose test's.
    Network       = @{
        Name    = 'windows-nano-kothar'
        Subnet  = '172.31.252.0/24'
        Gateway = '172.31.252.1'
    }
    # No artifact cache: it lives on the fleet's network. Builds download directly. RunnerFleet 0.4.0 checks Cache.Ip
    # against the subnet even when the cache is off, so it names an address here that nothing uses.
    Cache         = @{
        Enabled = $false
        Ip      = '172.31.252.10'
    }
    Disk          = @{
        MinFreeGB = 20
    }
    Compose       = @{
        Directory = '{LocalAppData}\windows-nano-demos\docker-compose'
    }
}
