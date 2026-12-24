# Tests the release download and SHA-256 check in install.ps1 without installing anything.
# Runs on Windows PowerShell 5.1 and PowerShell 7:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/install_ps1_test.ps1
# Needs network access to GitHub for the real-release case.
$Script = Join-Path $PSScriptRoot "..\install.ps1"
$ErrorActionPreference = "Stop"
$errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$null, [ref]$errs)
if ($errs.Count) { $errs | ForEach-Object { Write-Host "PARSE ERROR: $_" }; exit 1 }
Write-Host "parse ok ($($PSVersionTable.PSVersion))"
$ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false) |
  Where-Object { $_.Name -in "Get-ExpectedSha256", "Get-VerifiedRelease" } |
  ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
$GitHubRepo = "rupeshbharambe24/unienv-ai"
function New-Tmp { $d = Join-Path ([IO.Path]::GetTempPath()) ("uetest-" + [guid]::NewGuid().ToString("N")); New-Item -ItemType Directory $d | Out-Null; $d }

# 1. parsing cases
$a = "a" * 64; $b = "B" * 64
$sums = "$a  unienv-ai-v1.tar.gz`r`n$b *unienv.mcpb`n"
if ((Get-ExpectedSha256 $sums "unienv-ai-v1.tar.gz") -ne $a) { throw "plain form" }
if ((Get-ExpectedSha256 $sums "unienv.mcpb") -ne $b.ToLower()) { throw "binary form" }
if ($null -ne (Get-ExpectedSha256 $sums "unienv-ai-v1.tar")) { throw "prefix match" }
if ($null -ne (Get-ExpectedSha256 $sums "missing")) { throw "missing" }
Write-Host "PASS sums parsing"

# 2. the real latest release: its SHA256SUMS must match its tarball
$d = New-Tmp
$apiHeaders = @{}
if ($env:GITHUB_TOKEN) { $apiHeaders["Authorization"] = "Bearer $env:GITHUB_TOKEN" }  # CI: avoid shared-IP rate limits
$tag = (Invoke-RestMethod -UseBasicParsing -Headers $apiHeaders -Uri "https://api.github.com/repos/$GitHubRepo/releases/latest").tag_name
$tree = Get-VerifiedRelease $tag $d
if (-not (Test-Path (Join-Path $tree "src\unienv.py"))) { throw "no src/unienv.py in $tree" }
$wantVersion = 'VERSION = "' + $tag.TrimStart("v") + '"'
if (-not (Get-Content (Join-Path $tree "src\unienv.py") -Raw).Contains($wantVersion)) { throw "extracted tree is not $tag" }
Write-Host "PASS $tag verified and extracted"
Remove-Item -Recurse -Force $d

# 3. tampered archive (mock Invoke-WebRequest; functions shadow cmdlets)
function Invoke-WebRequest { param([switch]$UseBasicParsing, $Uri, $OutFile)
  if ($Uri -like "*SHA256SUMS") { Set-Content -LiteralPath $OutFile -Value ("0" * 64 + "  unienv-ai-v9.9.9.tar.gz") }
  else { Set-Content -LiteralPath $OutFile -Value "evil" } }
$d = New-Tmp
try { Get-VerifiedRelease "v9.9.9" $d | Out-Null; throw "tampered archive accepted" }
catch { if ($_.ToString() -notmatch "SHA-256 mismatch for unienv-ai-v9.9.9.tar.gz") { throw "unexpected: $_" } }
if (Test-Path (Join-Path $d "src-tree")) { throw "extracted despite mismatch" }
Write-Host "PASS tampered archive refused"

# 4. asset missing from SHA256SUMS
function Invoke-WebRequest { param([switch]$UseBasicParsing, $Uri, $OutFile)
  Set-Content -LiteralPath $OutFile -Value ("0" * 64 + "  other.tar.gz") }
try { Get-VerifiedRelease "v9.9.9" $d | Out-Null; throw "accepted" }
catch { if ($_.ToString() -notmatch "did not contain unienv-ai-v9.9.9.tar.gz") { throw "unexpected: $_" } }
Write-Host "PASS asset missing from SHA256SUMS refused"

# 5. download failure
function Invoke-WebRequest { throw "404" }
try { Get-VerifiedRelease "v9.9.9" $d | Out-Null; throw "accepted" }
catch { if ($_.ToString() -notmatch "Could not download SHA256SUMS for release v9.9.9") { throw "unexpected: $_" } }
Write-Host "PASS download failure reported"
Remove-Item -Recurse -Force $d
