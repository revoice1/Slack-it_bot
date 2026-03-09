# publish.ps1

$RequiredModules = @("AWS.Tools.Common", "AWS.Tools.Lambda", "AWSLambdaPSCore")
foreach ($module in $RequiredModules) {
  if (!(Get-Module -ListAvailable $module)) {
    Write-Host "Installing $module..." -ForegroundColor Yellow
    Install-Module -Name $module -Scope CurrentUser -Force
  }
}

$ProjectDir = ".\slack-it_bot\lambda\"

# Ensure env vars for cache build
if (-not $env:NOTION_SECRET) { throw "NOTION_SECRET env var not set." }
if (-not $env:NOTION_DB_ID) { throw "NOTION_DB_ID env var not set." }

# Build bundled Notion cache before publish
& "$ProjectDir\tools\build-cache.ps1" -NotionSecret $env:NOTION_SECRET -DbId $env:NOTION_DB_ID

# Publish project (ships lib/ + cache/)
Publish-AWSPowerShellLambda `
  -ProjectDirectory $ProjectDir `
  -Name "slack-it_bot" `
  -Region "us-east-2"