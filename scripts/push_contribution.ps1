[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Message,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string[]]$Paths
)

$ErrorActionPreference = "Stop"

function Invoke-Git {
    param([string[]]$GitArgs)

    & git @GitArgs
    if ($LASTEXITCODE -ne 0) {
        throw "git $($GitArgs -join ' ') failed with exit code $LASTEXITCODE."
    }
}

$repoRoot = (& git rev-parse --show-toplevel 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($repoRoot)) {
    throw "Run this script from inside the project Git repository."
}
Set-Location $repoRoot.Trim()

$branch = (& git branch --show-current).Trim()
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($branch)) {
    throw "Could not determine the current branch; create or switch to a contributor branch first."
}
if ($branch -eq "main" -or $branch -eq "master") {
    throw "Refusing to commit or push directly on '$branch'. Use your contribution branch."
}

$gitName = (& git config user.name)
$gitEmail = (& git config user.email)
if ([string]::IsNullOrWhiteSpace($gitName) -or [string]::IsNullOrWhiteSpace($gitEmail)) {
    throw "Set your own Git identity first with git config user.name and git config user.email."
}

& git diff --cached --quiet
if ($LASTEXITCODE -eq 1) {
    throw "The index already has staged changes. Commit or unstage them before using this helper."
}
if ($LASTEXITCODE -ne 0) {
    throw "Could not inspect the Git index."
}

Invoke-Git -GitArgs (@("add", "--") + $Paths)

& git diff --cached --quiet
if ($LASTEXITCODE -eq 0) {
    throw "None of the supplied paths has a change to commit."
}
if ($LASTEXITCODE -ne 1) {
    throw "Could not inspect staged changes."
}

Write-Host "Committing as $($gitName.Trim()) on branch '$branch'."
Invoke-Git -GitArgs @("diff", "--cached", "--stat")
Invoke-Git -GitArgs @("commit", "-m", $Message)
Invoke-Git -GitArgs @("push", "--set-upstream", "origin", $branch)
