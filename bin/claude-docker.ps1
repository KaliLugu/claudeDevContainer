# Lance Claude Code dans le conteneur, avec le dossier courant comme projet.
# Équivalent PowerShell (Windows + Docker Desktop) de bin/claude-docker.
# Usage : claude-docker.ps1 [--rebuild] [--no-sudo] [--docker] [--gpu[=all|0,1]] [arguments passés à claude...]
$ErrorActionPreference = 'Stop'

$RepoDir      = Split-Path -Parent $PSScriptRoot
$Image        = if ($env:CLAUDE_DOCKER_IMAGE) { $env:CLAUDE_DOCKER_IMAGE } else { 'claude-code' }
$ConfigVolume = if ($env:CLAUDE_DOCKER_CONFIG_VOLUME) { $env:CLAUDE_DOCKER_CONFIG_VOLUME } else { 'claude-config' }
$ToolsVolume  = if ($env:CLAUDE_DOCKER_TOOLS_VOLUME) { $env:CLAUDE_DOCKER_TOOLS_VOLUME } else { 'claude-tools' }
$ProjectDir   = (Get-Location).ProviderPath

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

# Construit l'image si absente, si le dockerfile a changé ou si --rebuild.
# Sous Windows, Docker Desktop gère les droits des montages : UID/GID par
# défaut (1000) du dockerfile.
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

# C:\Users\moi\projet -> /c/Users/moi/projet : chemin stable par projet dans le
# conteneur, pour que l'historique Claude reste distinct par projet.
if ($ProjectDir -notmatch '^([A-Za-z]):\\') {
    Write-Error "Dossier non supporté (lecteur local attendu) : $ProjectDir"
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
    # Règles globales versionnées dans ce repo (lecture seule)
    '-v', "$(Join-Path $RepoDir 'config\CLAUDE.md'):/home/dev/.claude/CLAUDE.md:ro",
    # Réglages imposés et hooks (contrôle des push), non modifiables par Claude
    '-v', "$(Join-Path $RepoDir 'config\managed'):/etc/claude-code:ro",
    '-v', "${ProjectDir}:${ContainerDir}",
    '-w', $ContainerDir,
    '--cap-drop', 'ALL',
    '--pids-limit', '4096'
)

if ($noSudo) {
    $dockerArgs += @('--security-opt', 'no-new-privileges', '-e', 'CLAUDE_DOCKER_NO_SUDO=1')
} else {
    # Seulement ce qu'il faut à sudo et apt
    foreach ($cap in 'CHOWN', 'DAC_OVERRIDE', 'FOWNER', 'FSETID', 'SETUID', 'SETGID', 'KILL', 'AUDIT_WRITE', 'NET_BIND_SERVICE') {
        $dockerArgs += @('--cap-add', $cap)
    }
}

# Pseudo-terminal seulement si on est dans un terminal
$dockerArgs += '-i'
if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) {
    $dockerArgs += '-t'
}

$envFile = Join-Path $RepoDir '.env'
if (Test-Path $envFile) {
    $dockerArgs += @('--env-file', $envFile)
}

# Docker de l'hôte (--docker ou CLAUDE_DOCKER_HOST_DOCKER=1) : socket de
# Docker Desktop monté, réseau de l'hôte, dev ajouté au groupe du socket.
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
        Write-Warning 'claude-docker: --docker : socket Docker introuvable, lancement sans'
        $dockerArgs += @('-e', 'CLAUDE_DOCKER_HOST_DOCKER=')
    }
}

# Dossiers de l'hôte à monter (fichier mounts de ce repo) : une entrée par
# ligne, source[:destination][:ro]. Destination par défaut : /mnt/<nom>.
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
        # C:\chemin, ~\chemin ou chemin relatif à ce repo, puis :/destination éventuelle
        if ($line -notmatch '^([A-Za-z]:[^:]*|[^:]+)(?::(.*))?$') { continue }
        $src = $Matches[1]; $dst = $Matches[2]
        if ($src -like '~*') { $src = $HOME + $src.Substring(1) }
        if (-not [System.IO.Path]::IsPathRooted($src)) { $src = Join-Path $RepoDir $src }
        if (-not (Test-Path $src)) { Write-Warning "claude-docker: mounts : $src introuvable (ignoré)"; continue }
        $src = (Resolve-Path $src).ProviderPath.TrimEnd('\')
        if (-not $dst) {
            $leaf = Split-Path -Leaf $src
            if (-not $leaf -or $leaf -match ':$') { Write-Warning "claude-docker: mounts : $src demande une destination explicite (ignoré)"; continue }
            $dst = "/mnt/$leaf"
        }
        $dst = $dst.TrimEnd('/')
        if (-not $dst.StartsWith('/') -or $dst.Contains(':')) {
            Write-Warning "claude-docker: mounts : destination invalide '$dst' pour $src, chemin absolu attendu (ignoré)"; continue
        }
        if ($mounted -contains $dst -or $mounted -contains "${dst}:ro") {
            Write-Warning "claude-docker: mounts : $dst déjà utilisé, $src ignoré (donne-lui une destination : ${src}:/mnt/autre-nom)"; continue
        }
        $dockerArgs += @('-v', "${src}:${dst}${mode}")
        $mounted += "${dst}${mode}"
    }
}
$dockerArgs += @('-e', "CLAUDE_DOCKER_MOUNTS=$($mounted -join ',')")

# GPU NVIDIA (--gpu ou CLAUDE_DOCKER_GPU) : Docker Desktop avec WSL2 et un
# pilote NVIDIA récent sous Windows. all (ou 1) : tous les GPU ; 0,1 : ceux-là.
if (-not $gpu -and (Test-Path $envFile)) {
    $line = Select-String -Path $envFile -Pattern '^CLAUDE_DOCKER_GPU=(.*)$' | Select-Object -Last 1
    if ($line) { $gpu = $line.Matches[0].Groups[1].Value.Trim() }
}
$gpuMode = ''
if ($gpu -and $gpu -ne '0') {
    $gpus = if ($gpu -in '1', 'all', 'nvidia') { 'all' } elseif ($gpu -match '^\d+(,\d+)*$') { "`"device=$gpu`"" } else { '' }
    if (-not $gpus) {
        Write-Warning "claude-docker: CLAUDE_DOCKER_GPU : valeur '$gpu' non prise en charge sous Windows (attendu all ou 0,1), lancement sans GPU"
    } else {
        & { $ErrorActionPreference = 'SilentlyContinue'; docker run --rm --gpus $gpus --entrypoint true $Image 2>$null | Out-Null }
        if ($LASTEXITCODE -eq 0) {
            $dockerArgs += @('--gpus', $gpus, '-e', 'NVIDIA_DRIVER_CAPABILITIES=all')
            $gpuMode = 'nvidia'
        } else {
            Write-Warning 'claude-docker: --gpu : GPU NVIDIA inaccessible (Docker Desktop avec WSL2 et pilote NVIDIA à jour ?), lancement sans GPU'
        }
    }
}
$dockerArgs += @('-e', "CLAUDE_DOCKER_GPU=$gpuMode")

docker @dockerArgs $Image bash /etc/claude-code/start.sh @claudeArgs
exit $LASTEXITCODE
