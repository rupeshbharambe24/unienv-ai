# UniEnv AI bootstrap for Windows (PowerShell).
#
#   irm https://raw.githubusercontent.com/rupeshbharambe24/unienv-ai/main/install.ps1 | iex
#   .\install.ps1                     install default batteries and wire everything
#   .\install.ps1 --dev               copy this checkout (no administrator privileges needed)
#   .\install.ps1 --no-system         skip winget/Scoop packages
#   .\install.ps1 --batteries office,pdf
#
# Everything after the bootstrap flags is passed to `unienv install`.
# Without a checkout, the latest release is downloaded and checked against its
# SHA256SUMS. Set UNIENV_REF to a release tag (v0.3.1) to pin one, or to a branch
# such as main to install unverified code from that branch.

$ErrorActionPreference = "Stop"

$Repo = if ($PSScriptRoot) { $PSScriptRoot } else { "" }
$Ref = if ($env:UNIENV_REF) { $env:UNIENV_REF } else { "" }
$GitHubRepo = "rupeshbharambe24/unienv-ai"
$UniEnvHome = if ($env:UNIENV_HOME) { $env:UNIENV_HOME } else { Join-Path $HOME ".unienv" }
$env:UNIENV_HOME = $UniEnvHome
$env:PYTHONUTF8 = "1"

$Dev = $false
$ForwardArgs = @()
foreach ($a in $args) {
    switch ($a) {
        "--dev" { $Dev = $true }
        { $_ -in "-h", "--help" } {
            Write-Host "Usage: .\install.ps1 [--dev] [--no-system] [--batteries <list>]"
            exit 0
        }
        default { $ForwardArgs += $a }
    }
}

function Say($msg) {
    Write-Host "==> " -ForegroundColor Cyan -NoNewline
    Write-Host $msg
}

# Returns the lowercase SHA-256 that a SHA256SUMS file lists for $AssetName, or $null.
# Accepts both "<sha>  name" and the binary-mode "<sha> *name" forms.
function Get-ExpectedSha256([string]$SumsText, [string]$AssetName) {
    foreach ($line in ($SumsText -split "`r?`n")) {
        $parts = $line.Trim() -split "\s+", 2
        if ($parts.Count -eq 2 -and ($parts[1] -eq $AssetName -or $parts[1] -eq "*$AssetName")) {
            return $parts[0].ToLowerInvariant()
        }
    }
    return $null
}

# Downloads release $Tag into $Dest, verifies it against the release's SHA256SUMS,
# and returns the folder holding the extracted source.
function Get-VerifiedRelease([string]$Tag, [string]$Dest) {
    $AssetName = "unienv-ai-$Tag.tar.gz"
    $Base = "https://github.com/$GitHubRepo/releases/download/$Tag"
    $SumsPath = Join-Path $Dest "SHA256SUMS"
    $Archive = Join-Path $Dest $AssetName
    try {
        Invoke-WebRequest -UseBasicParsing -Uri "$Base/SHA256SUMS" -OutFile $SumsPath
    } catch {
        throw "Could not download SHA256SUMS for release $Tag. Set UNIENV_REF=main to install from main without release verification."
    }
    $Expected = Get-ExpectedSha256 (Get-Content -Raw -LiteralPath $SumsPath) $AssetName
    if (-not $Expected) { throw "SHA256SUMS for $Tag did not contain $AssetName" }
    try {
        Invoke-WebRequest -UseBasicParsing -Uri "$Base/$AssetName" -OutFile $Archive
    } catch {
        throw "Could not download release asset $AssetName for $Tag."
    }
    $Actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $Archive).Hash.ToLowerInvariant()
    if ($Actual -ne $Expected) {
        throw "SHA-256 mismatch for ${AssetName}: expected $Expected, got $Actual"
    }
    # Windows' own tar.exe (bsdtar, Windows 10 1803+); a GNU tar from Git can't take C:\ paths.
    $TarExe = Join-Path $env:SystemRoot "System32\tar.exe"
    if (-not (Test-Path -LiteralPath $TarExe)) { throw "tar.exe was not found in $env:SystemRoot\System32 (needs Windows 10 1803 or later)." }
    $Tree = Join-Path $Dest "src-tree"
    New-Item -ItemType Directory -Force -Path $Tree | Out-Null
    & $TarExe -xzf $Archive -C $Tree --strip-components=1
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $AssetName" }
    return $Tree
}

# 0. Download UniEnv if not run from a local checkout
$TmpSrc = $null
try {
    if (-not $Repo -or -not (Test-Path (Join-Path $Repo "src\unienv.py"))) {
        if ($Dev) {
            # throw, not exit: under `irm | iex` exit would close the user's PowerShell window
            throw "--dev needs a git checkout: git clone https://github.com/$GitHubRepo"
        }
        if (-not $Ref) {
            try {
                $Ref = (Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$GitHubRepo/releases/latest").tag_name
            } catch {
                $Ref = $null
            }
            if (-not $Ref) {
                throw "Could not resolve the latest UniEnv release tag. Set UNIENV_REF=main to install from main without release verification."
            }
        }
        Say "Downloading UniEnv AI ($Ref)"
        $TmpSrc = Join-Path ([System.IO.Path]::GetTempPath()) ("unienv-" + [System.Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Force -Path $TmpSrc | Out-Null
        if ($Ref -match "^v[0-9]") {
            $Repo = Get-VerifiedRelease $Ref $TmpSrc
        } else {
            $ZipPath = Join-Path $TmpSrc "unienv.zip"
            Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$GitHubRepo/archive/$Ref.zip" -OutFile $ZipPath
            Expand-Archive -Path $ZipPath -DestinationPath $TmpSrc -Force
            $Extracted = Get-ChildItem -Directory -Path $TmpSrc -Filter "unienv-ai-*" | Select-Object -First 1
            $Repo = $Extracted.FullName
        }
    }

    # 1. Locate or install uv
    $UvCmd = Get-Command uv -ErrorAction SilentlyContinue
    $Uv = if ($UvCmd) { $UvCmd.Source } else { $null }
    if (-not $Uv) {
        foreach ($c in @(
            (Join-Path $HOME ".local\bin\uv.exe"),
            (Join-Path $HOME ".cargo\bin\uv.exe"),
            (Join-Path $HOME "scoop\shims\uv.exe")
        )) {
            if (Test-Path $c) { $Uv = $c; break }
        }
    }
    if (-not $Uv) {
        Say "Installing uv (https://docs.astral.sh/uv/)"
        irm https://astral.sh/uv/install.ps1 | iex
        $Uv = Join-Path $HOME ".local\bin\uv.exe"
    }

    # 2. Install uv-managed Python 3.12
    Say "Python 3.12 (uv-managed)"
    & $Uv python install 3.12 --quiet
    if ($LASTEXITCODE -ne 0) { throw "uv python install failed" }
    $Py = (& $Uv python find 3.12 --managed-python).Trim()
    if ($LASTEXITCODE -ne 0) { throw "uv python find failed" }

    # 3. Populate share directory
    New-Item -ItemType Directory -Force -Path $UniEnvHome | Out-Null
    $ShareDir = Join-Path $UniEnvHome "share"
    # Never recurse through an old development link or a nested junction.
    if (Test-Path -LiteralPath $ShareDir) {
        $Existing = Get-Item -LiteralPath $ShareDir -Force
        if ($Existing.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "share is a link; remove the link manually before reinstalling. Its target was not changed."
        }
        $Links = Get-ChildItem -LiteralPath $ShareDir -Recurse -Force |
            Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }
        if ($Links) { throw "share contains links; remove them manually before reinstalling." }
        if ([IO.Path]::GetFullPath($ShareDir) -eq [IO.Path]::GetFullPath($Repo)) {
            throw "Cannot replace the source checkout."
        }
        Remove-Item -LiteralPath $ShareDir -Recurse -Force
    }
    # Copies work on stock Windows without Developer Mode or symlink privileges.
    New-Item -ItemType Directory -Force -Path $ShareDir | Out-Null
    foreach ($part in @("src", "recipes", "templates", "shims")) {
        Copy-Item -Recurse -Force (Join-Path $Repo $part) (Join-Path $ShareDir $part)
    }

    # 4. Ensure ~/.unienv/bin is on the user PATH (preserving %VAR% entries and REG_EXPAND_SZ)
    $BinDir = Join-Path $UniEnvHome "bin"
    $EnvKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
    try {
        $UserPath = $EnvKey.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $PathKind = try { $EnvKey.GetValueKind("Path") } catch { [Microsoft.Win32.RegistryValueKind]::ExpandString }
        if (-not $UserPath) { $UserPath = "" }
        if (($UserPath -split ";") -notcontains $BinDir) {
            $NewUserPath = if ($UserPath) { "$BinDir;$UserPath" } else { $BinDir }
            @{ entry = $BinDir } | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $UniEnvHome "windows-path.json")
            $EnvKey.SetValue("Path", $NewUserPath, $PathKind)
            try {
                if (-not ("UniEnv.NativeMethods" -as [type])) {
                    Add-Type -Namespace UniEnv -Name NativeMethods -MemberDefinition @"
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeout(
    IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
    uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
"@
                }
                $result = [UIntPtr]::Zero
                [void][UniEnv.NativeMethods]::SendMessageTimeout(
                    [IntPtr]0xFFFF, 0x001A, [UIntPtr]::Zero, "Environment", 0x0002, 5000, [ref]$result)
            } catch {
                # Non-fatal: new shells will still pick up the updated PATH on next login
            }
        }
    } finally {
        $EnvKey.Close()
    }
    $env:Path = "$(Split-Path $Uv -Parent);$BinDir;$env:Path"

    # 5. Hand over to the CLI
    & $Py (Join-Path $ShareDir "src\unienv.py") install @ForwardArgs
    if ($LASTEXITCODE -ne 0) { throw "UniEnv install failed ($LASTEXITCODE)" }
} finally {
    if ($TmpSrc -and (Test-Path $TmpSrc)) {
        Remove-Item -Recurse -Force $TmpSrc -ErrorAction SilentlyContinue
    }
}
