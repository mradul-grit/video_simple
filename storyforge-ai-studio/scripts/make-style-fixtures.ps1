# Builds the Synthetic_Reference fixtures for the style accuracy test (Requirement 23).
#   scripts\make-style-fixtures.ps1                      # all fixtures into D:\storyforge\style_fixtures
#   scripts\make-style-fixtures.ps1 -Only transition_mix,hard_cuts_only
#   scripts\make-style-fixtures.ps1 -FaceSource D:\path\own_clip.mp4   # a real face instead of the drawn one
# Writes <Out>\<name>\ref.mp4 and <Out>\<name>\known.json. See scripts\README_style_fixtures.md.
param(
    [string]$Out = 'D:\storyforge\style_fixtures',
    [string[]]$Only = @(),
    [string]$FaceSource = ''
)
$py = Join-Path $PSScriptRoot '..\backend\.venv\Scripts\python.exe'
$script = Join-Path $PSScriptRoot 'make_style_fixtures.py'
$argv = @($script, '--out', $Out)
foreach ($n in $Only) { $argv += @('--only', $n) }
if ($FaceSource) { $argv += @('--face-source', $FaceSource) }
& $py @argv
exit $LASTEXITCODE
