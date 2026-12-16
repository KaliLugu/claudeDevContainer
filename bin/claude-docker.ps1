# Runs Claude Code in the container, with the current folder as the project.
# PowerShell equivalent (Windows + Docker Desktop) of bin/claude-docker.
# Usage: claude-docker.ps1 [--rebuild] [--no-sudo] [--docker] [--gpu[=all|0,1]] [arguments passed to claude...]
$ErrorActionPreference = 'Stop'

$RepoDir      = Split-Path -Parent $PSScriptRoot
$Image        = if ($env:CLAUDE_DOCKER_IMAGE) { $env:CLAUDE_DOCKER_IMAGE } else { 'claude-code' }
$ConfigVolume = if ($env:CLAUDE_DOCKER_CONFIG_VOLUME) { $env:CLAUDE_DOCKER_CONFIG_VOLUME } else { 'claude-config' }
$ToolsVolume  = if ($env:CLAUDE_DOCKER_TOOLS_VOLUME) { $env:CLAUDE_DOCKER_TOOLS_VOLUME } else { 'claude-tools' }
$ProjectDir   = (Get-Location).ProviderPath

# Update of this repo: at most once a day, in an interactive terminal, offers
# a `git pull --ff-only` if the upstream branch moved ahead on the remote,
# then restarts with the new version. See bin/claude-docker.
$updateState = Join-Path $RepoDir '.update-check'
function Invoke-UpdateCheck {
    $setting = $env:CLAUDE_DOCKER_UPDATE_CHECK
    $envPath = Join-Path $RepoDir '.env'
    if (-not $setting -and (Test-Path $envPath)) {
        $line = Select-String -Path $envPath -Pattern '^CLAUDE_DOCKER_UPDATE_CHECK=(.*)$' | Select-Object -Last 1
        if ($line) { $setting = $line.Matches[0].Groups[1].Value.Trim() }
    }
    if ($setting -eq '0') { return $false }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    if (-not (Test-Path (Join-Path $RepoDir '.git')) -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $false }
    $state = if (Test-Path $updateState) { (Get-Content $updateState -Raw).Trim() } else { '' }
    if ($state -eq 'never') { return $false }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($state -match '^\d+$' -and $now - [long]$state -lt 86400) { return $false }
    Set-Content -Path $updateState -Value $now -ErrorAction SilentlyContinue

    $ErrorActionPreference = 'SilentlyContinue'
    $upstream = git -C $RepoDir rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $upstream) { return $false }
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GIT_SSH_COMMAND = 'ssh -o BatchMode=yes -o ConnectTimeout=5'
    git -C $RepoDir -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=10 fetch --quiet ($upstream -split '/')[0] 2>$null | Out-Null
    $fetched = $LASTEXITCODE -eq 0
    Remove-Item Env:GIT_TERMINAL_PROMPT, Env:GIT_SSH_COMMAND
    if (-not $fetched) { return $false }
    $behind = [int](git -C $RepoDir rev-list --count 'HEAD..@{u}' 2>$null)
    if ($behind -le 0) { return $false }

    Write-Host "claude-docker: an update is available ($behind new commit(s) on $upstream)."
    $answer = Read-Host "Update now? [y]es / [n]o / [d]on't ask again"
    switch -Regex ($answer) {
        '^(y|yes)$' {
            git -C $RepoDir pull --ff-only --quiet | Out-Host
            if ($LASTEXITCODE -eq 0) {
                Write-Host 'claude-docker: updated. See CHANGELOG.md for what changed.'
                return $true
            }
            Write-Warning "claude-docker: update failed (local changes or diverged branch?), continuing with the current version. Run 'git pull' in $RepoDir."
        }
        '^d$' {
            Set-Content -Path $updateState -Value 'never'
            Write-Host "claude-docker: update check disabled. Delete $updateState to enable it again."
        }
    }
    return $false
}
if (Invoke-UpdateCheck) {
    # The script runs in the user's PowerShell session: the variable is
    # restored after the restart.
    $previous = $env:CLAUDE_DOCKER_UPDATE_CHECK
    $env:CLAUDE_DOCKER_UPDATE_CHECK = '0'
    try { & (Join-Path $RepoDir 'bin\claude-docker.ps1') @args }
    finally { $env:CLAUDE_DOCKER_UPDATE_CHECK = $previous }
    exit $LASTEXITCODE
}

$claudeArgs = @($args)
$rebuild = $false
$noSudo = $false
$hostDocker = [bool]$env:CLAUDE_DOCKER_HOST_DOCKER -and $env:CLAUDE_DOCKER_HOST_DOCKER -ne '0'
$gpu = $env:CLAUDE_DOCKER_GPU
while ($claudeArgs.Count -gt 0 -and ($claudeArgs[0] -in '--rebuild', '--no-sudo', '--docker', '--gpu' -or $claudeArgs[0] -like '--gpu=*')) {
    switch -Wildcard ($claudeArgs[0]) {
        '--rebuild' { $rebuild = $true }
        '--no-sudo' { $noSudo = $true }
        '--docker'  { $hostDocker = $true }
        '--gpu'     { $gpu = 'all' }
        '--gpu=*'   { $gpu = $claudeArgs[0].Substring(6) }
    }
    $claudeArgs = @($claudeArgs | Select-Object -Skip 1)
}

# Builds the image if missing, if the dockerfile changed or with --rebuild.
# On Windows, Docker Desktop handles mount permissions: default UID/GID
# (1000) of the dockerfile.
$dockerfileSum = (Get-FileHash (Join-Path $RepoDir 'dockerfile') -Algorithm SHA256).Hash
$builtSum = & {
    $ErrorActionPreference = 'SilentlyContinue'
    $labels = docker image inspect -f '{{json .Config.Labels}}' $Image 2>$null
    if ($LASTEXITCODE -eq 0 -and $labels) { ($labels | ConvertFrom-Json).'claude-docker.dockerfile' }
}
if ($rebuild -or $builtSum -ne $dockerfileSum) {
    $buildArgs = @('build', '--label', "claude-docker.dockerfile=$dockerfileSum")
    if ($rebuild) { $buildArgs += @('--no-cache', '--pull') }
    docker @buildArgs -t $Image -f (Join-Path $RepoDir 'dockerfile') $RepoDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# C:\Users\me\project -> /c/Users/me/project: stable path per project in the
# container, so that Claude history stays separate per project.
if ($ProjectDir -notmatch '^([A-Za-z]):\\') {
    Write-Error "Unsupported folder (local drive expected): $ProjectDir"
}
$ContainerDir = '/' + $Matches[1].ToLower() + ($ProjectDir.Substring(2) -replace '\\', '/')
$ContainerDir = $ContainerDir.TrimEnd('/')
if ($ContainerDir -eq '') { $ContainerDir = '/' }

$name = 'claude-' + ((Split-Path -Leaf $ProjectDir) -replace '[^a-zA-Z0-9_.-]', '-') + "-$PID"

$dockerArgs = @(
    'run', '--rm',
    '--name', $name,
    '-v', "${ConfigVolume}:/home/dev/.claude",
    '-v', "${ToolsVolume}:/home/dev/.local/share/mise",
    # Global rules versioned in this repo (read-only)
    '-v', "$(Join-Path $RepoDir 'config\CLAUDE.md'):/home/dev/.claude/CLAUDE.md:ro",
    # Enforced settings and hooks (push control), not modifiable by Claude
    '-v', "$(Join-Path $RepoDir 'config\managed'):/etc/claude-code:ro",
    '-v', "${ProjectDir}:${ContainerDir}",
    '-w', $ContainerDir,
    '--cap-drop', 'ALL',
    '--pids-limit', '4096'
)

if ($noSudo) {
    $dockerArgs += @('--security-opt', 'no-new-privileges', '-e', 'CLAUDE_DOCKER_NO_SUDO=1')
} else {
    # Only what sudo and apt need
    foreach ($cap in 'CHOWN', 'DAC_OVERRIDE', 'FOWNER', 'FSETID', 'SETUID', 'SETGID', 'KILL', 'AUDIT_WRITE', 'NET_BIND_SERVICE') {
        $dockerArgs += @('--cap-add', $cap)
    }
}

# Pseudo-terminal only when running in a terminal
$dockerArgs += '-i'
if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) {
    $dockerArgs += '-t'
}

$envFile = Join-Path $RepoDir '.env'
if (Test-Path $envFile) {
    $dockerArgs += @('--env-file', $envFile)
}

# Host Docker (--docker or CLAUDE_DOCKER_HOST_DOCKER=1): Docker Desktop
# socket mounted, host network, dev added to the socket's group.
if (-not $hostDocker -and (Test-Path $envFile)) {
    $line = Select-String -Path $envFile -Pattern '^CLAUDE_DOCKER_HOST_DOCKER=(.*)$' | Select-Object -Last 1
    if ($line) { $v = $line.Matches[0].Groups[1].Value.Trim(); $hostDocker = $v -ne '' -and $v -ne '0' }
}
if ($hostDocker) {
    $sockGid = & {
        $ErrorActionPreference = 'SilentlyContinue'
        docker run --rm --entrypoint stat -v /var/run/docker.sock:/var/run/docker.sock $Image -c '%F:%g' /var/run/docker.sock 2>$null
    }
    if ($sockGid -match '^socket:(\d+)$') {
        $dockerArgs += @('-v', '/var/run/docker.sock:/var/run/docker.sock',
            '--group-add', $Matches[1], '--network', 'host', '-e', 'CLAUDE_DOCKER_HOST_DOCKER=1')
    } else {
        Write-Warning 'claude-docker: --docker: Docker socket not found, starting without it'
        $dockerArgs += @('-e', 'CLAUDE_DOCKER_HOST_DOCKER=')
    }
}

# Host folders to mount (mounts file of this repo): one entry per line,
# source[:destination][:ro]. Default destination: /mnt/<name>.
$mountsFile = if ($env:CLAUDE_DOCKER_MOUNTS_FILE) { $env:CLAUDE_DOCKER_MOUNTS_FILE } else { Join-Path $RepoDir 'mounts' }
$mounted = @()
if (Test-Path $mountsFile) {
    foreach ($raw in Get-Content $mountsFile) {
        if ($raw -match '^\s*#') { continue }
        $line = ($raw -replace '\s#.*$', '').Trim()
        if (-not $line) { continue }
        $mode = ''
        if ($line -match ':ro$') { $mode = ':ro'; $line = $line.Substring(0, $line.Length - 3) }
        elseif ($line -match ':rw$') { $line = $line.Substring(0, $line.Length - 3) }
        # C:\path, ~\path or path relative to this repo, then optional :/destination
        if ($line -notmatch '^([A-Za-z]:[^:]*|[^:]+)(?::(.*))?$') { continue }
        $src = $Matches[1]; $dst = $Matches[2]
        if ($src -like '~*') { $src = $HOME + $src.Substring(1) }
        if (-not [System.IO.Path]::IsPathRooted($src)) { $src = Join-Path $RepoDir $src }
        if (-not (Test-Path $src)) { Write-Warning "claude-docker: mounts: $src not found (ignored)"; continue }
        $src = (Resolve-Path $src).ProviderPath.TrimEnd('\')
        if (-not $dst) {
            $leaf = Split-Path -Leaf $src
            if (-not $leaf -or $leaf -match ':$') { Write-Warning "claude-docker: mounts: $src needs an explicit destination (ignored)"; continue }
            $dst = "/mnt/$leaf"
        }
        $dst = $dst.TrimEnd('/')
        if (-not $dst.StartsWith('/') -or $dst.Contains(':')) {
            Write-Warning "claude-docker: mounts: invalid destination '$dst' for $src, absolute path expected (ignored)"; continue
        }
        if ($mounted -contains $dst -or $mounted -contains "${dst}:ro") {
            Write-Warning "claude-docker: mounts: $dst already used, $src ignored (give it a destination: ${src}:/mnt/other-name)"; continue
        }
        $dockerArgs += @('-v', "${src}:${dst}${mode}")
        $mounted += "${dst}${mode}"
    }
}
$dockerArgs += @('-e', "CLAUDE_DOCKER_MOUNTS=$($mounted -join ',')")

# NVIDIA GPU (--gpu or CLAUDE_DOCKER_GPU): Docker Desktop with WSL2 and a
# recent NVIDIA driver on Windows. all (or 1): all GPUs; 0,1: only those.
if (-not $gpu -and (Test-Path $envFile)) {
    $line = Select-String -Path $envFile -Pattern '^CLAUDE_DOCKER_GPU=(.*)$' | Select-Object -Last 1
    if ($line) { $gpu = $line.Matches[0].Groups[1].Value.Trim() }
}
$gpuMode = ''
if ($gpu -and $gpu -ne '0') {
    $gpus = if ($gpu -in '1', 'all', 'nvidia') { 'all' } elseif ($gpu -match '^\d+(,\d+)*$') { "`"device=$gpu`"" } else { '' }
    if (-not $gpus) {
        Write-Warning "claude-docker: CLAUDE_DOCKER_GPU: value '$gpu' not supported on Windows (expected all or 0,1), starting without GPU"
    } else {
        & { $ErrorActionPreference = 'SilentlyContinue'; docker run --rm --gpus $gpus --entrypoint true $Image 2>$null | Out-Null }
        if ($LASTEXITCODE -eq 0) {
            $dockerArgs += @('--gpus', $gpus, '-e', 'NVIDIA_DRIVER_CAPABILITIES=all')
            $gpuMode = 'nvidia'
        } else {
            Write-Warning 'claude-docker: --gpu: NVIDIA GPU not reachable (Docker Desktop with WSL2 and an up-to-date NVIDIA driver?), starting without GPU'
        }
    }
}
$dockerArgs += @('-e', "CLAUDE_DOCKER_GPU=$gpuMode")

docker @dockerArgs $Image bash /etc/claude-code/start.sh @claudeArgs
exit $LASTEXITCODE
