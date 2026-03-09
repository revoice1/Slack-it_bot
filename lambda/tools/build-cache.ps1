param(
  [Parameter(Mandatory=$true)][string]$NotionSecret,
  [Parameter(Mandatory=$true)][string]$DbId,
  [string]$OutPath = "$PSScriptRoot\..\cache\notion_cache.json"
)

. "$PSScriptRoot\..\lib\Notion.ps1"

$headers = Get-NotionHeaders $NotionSecret

# paginate database query
$pages = @()
$cursor = $null
do {
  $body = @{ page_size = 100 }
  if ($cursor) { $body.start_cursor = $cursor }

  $res = Invoke-RestMethod -Method Post -ContentType "application/json" `
    -Uri "https://api.notion.com/v1/databases/$DbId/query" `
    -Headers $headers `
    -Body ($body | ConvertTo-Json -Depth 8)

  $pages += $res.results
  $cursor = $res.next_cursor
} while ($res.has_more -and $cursor)

$cachePages = @()
$latest = $null

foreach ($p in $pages) {
  $pEdited = $p.last_edited_time
  if (-not $latest -or ([DateTime]$pEdited -gt [DateTime]$latest)) { $latest = $pEdited }

  $title = (($p.properties."SOP Title".title | ForEach-Object { $_.plain_text }) -join " ").Trim()
  if (-not $title) { $title = "Untitled SOP" }

  $category = $null
  try { $category = $p.properties.Category.select.name } catch { $category = "" }

  $blocks = Get-NotionChildrenAll -BlockId $p.id -Headers $headers
  $plain  = Get-NotionPlainText $blocks
  $excerpt = if ($plain.Length -gt 1800) { $plain.Substring(0,1800) + " ..." } else { $plain }

  $cachePages += @{
    id = $p.id
    title = $title
    category = $category
    url = $p.url
    last_edited_time = $pEdited
    excerpt = $excerpt
  }
}

$cacheObj = @{
  cache_version = 1
  generated_at  = (Get-Date).ToUniversalTime().ToString("o")
  latest_last_edited_time = $latest
  page_count = $cachePages.Count
  pages = $cachePages
}

New-Item -ItemType Directory -Force (Split-Path $OutPath) | Out-Null
$cacheObj | ConvertTo-Json -Depth 12 | Set-Content -Encoding UTF8 $OutPath
Write-Host "Wrote cache: $OutPath (pages=$($cachePages.Count), latest=$latest)"