# Checks one pull request against the branch and commit rules in
# .trae/rules/gitlab-workflow.md.
#
# Run the same command locally and in CI:
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\check-git-flow.ps1 -PullRequest 9
#
# Exit codes: 0 = the pull request complies, 1 = at least one violation, 2 = the pull request could not be read.
param(
    [Parameter(Mandatory = $true)][int]$PullRequest,
    [string]$Repo = 'Yoki-Chow/monotask'
)

$ErrorActionPreference = 'Stop'

# The single owner of "which commit types a branch prefix allows".
$typesByPrefix = @{
    'feat'     = @('feat')
    'fix'      = @('fix')
    'hotfix'   = @('fix')
    'refactor' = @('refactor')
    'chore'    = @('chore', 'docs', 'ci', 'build', 'test')
}
$branchPattern = '^(?<prefix>feat|fix|refactor|chore|hotfix)/(?<id>[0-9]+)-(?<desc>[a-z0-9]+(-[a-z0-9]+)*)$'
$headerPattern = '^(?<type>feat|fix|refactor|chore|hotfix|docs|ci|build|test|perf|style)(\([a-z0-9_\-]+\))?!?: \S.*$'
$maxHeaderLength = 72

$ghCommand = Get-Command gh -ErrorAction SilentlyContinue
$ghPath = $null
if ($ghCommand) {
    $ghPath = $ghCommand.Source
} else {
    $wingetLink = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\gh.exe'
    if (Test-Path $wingetLink) { $ghPath = $wingetLink }
}
if (-not $ghPath) {
    Write-Output "PR #$PullRequest cannot be read: gh is not installed or not on PATH."
    exit 2
}

$raw = & $ghPath pr view $PullRequest --repo $Repo --json title,headRefName,commits
if ($LASTEXITCODE -ne 0) {
    Write-Output "PR #$PullRequest cannot be read: gh pr view failed. Run 'gh auth login' first."
    exit 2
}
$pr = ($raw | Out-String) | ConvertFrom-Json

$branch = [string]$pr.headRefName
$title = [string]$pr.title
$problems = @()

$prefix = $null
$issueId = $null
if ($branch -match $branchPattern) {
    $prefix = $Matches['prefix']
    $issueId = $Matches['id']
} else {
    $problems += "branch '$branch' does not match <prefix>/<issue-id>-<short-description> in lowercase kebab-case, for example fix/12-collect-panel-collapse. Fix: rename it with 'git branch -m <prefix>/<issue-id>-<short-description>' and push the new name."
}

$titleText = $title -replace '^\s*Draft:\s*', ''
$titleType = $null
if ($titleText -match $headerPattern) {
    $titleType = $Matches['type']
} else {
    $problems += "PR title '$title' is not <type>(<scope>): <subject>. Fix: 'gh pr edit $PullRequest --title ""<type>(<scope>): <subject>""'."
}
if ($titleText.Length -gt $maxHeaderLength) {
    $problems += "PR title is $($titleText.Length) characters, the limit is $maxHeaderLength. Fix: shorten the subject and move the detail into the description."
}
if ($prefix -and $titleType -and ($typesByPrefix[$prefix] -notcontains $titleType)) {
    $allowed = $typesByPrefix[$prefix] -join ', '
    $problems += "branch prefix is '$prefix' but the PR title type is '$titleType'. Fix: use one of $allowed in the title, or, when the whole pull request is a $titleType, rename the branch to '$titleType/$issueId-<short-description>'. One branch carries one kind of change."
}

$commitCount = 0
foreach ($commit in @($pr.commits)) {
    $headline = [string]$commit.messageHeadline
    if ($headline -match '^Merge ') { continue }
    $commitCount++
    $shortId = ([string]$commit.oid).Substring(0, 7)
    if ($headline -notmatch $headerPattern) {
        $problems += "commit $shortId '$headline' is not <type>(<scope>): <subject>. Fix: reword it with 'git rebase -i --reword'."
    } elseif ($headline.Length -gt $maxHeaderLength) {
        $problems += "commit $shortId has a $($headline.Length) character headline, the limit is $maxHeaderLength. Fix: shorten it with 'git rebase -i --reword'."
    }
}

if ($problems.Count -gt 0) {
    foreach ($problem in $problems) {
        Write-Output "PR #${PullRequest}: $problem"
    }
    Write-Output "git-flow: FAIL, $($problems.Count) problem(s)."
    exit 1
}
Write-Output "git-flow: OK. PR #${PullRequest}, branch '$branch', title type '$titleType', $commitCount commit(s) checked."
exit 0
