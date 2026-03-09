function Get-NotionHeaders([string]$Secret) {
  return @{ Authorization = "Bearer $Secret"; "Notion-Version" = "2022-06-28" }
}

function Get-LatestNotionEditTime([hashtable]$Headers, [string]$DbId) {
  $body = @{
    page_size = 1
    sorts     = @(@{ timestamp = "last_edited_time"; direction = "descending" })
  } | ConvertTo-Json -Depth 6

  $res = Invoke-RestMethod -Method Post -ContentType "application/json" `
    -Uri "https://api.notion.com/v1/databases/$DbId/query" `
    -Headers $Headers `
    -Body $body

  if ($res.results.Count -gt 0) { return $res.results[0].last_edited_time }
  return $null
}

function Get-NotionChildrenAll([string]$BlockId, [hashtable]$Headers) {
  $all = @()
  $cursor = $null
  do {
    $uri = "https://api.notion.com/v1/blocks/$BlockId/children?page_size=100"
    if ($cursor) { $uri += "&start_cursor=$cursor" }
    $res = Invoke-RestMethod -Method Get -Headers $Headers -Uri $uri
    if ($res.results) { $all += $res.results }
    $cursor = $res.next_cursor
  } while ($res.has_more -and $cursor)
  return $all
}

function Get-NotionPlainText([array]$Blocks) {
  $texts = foreach ($b in ($Blocks | Where-Object { $_ })) {
    $t = $b.type
    if ($t -and $b.$t -and $b.$t.rich_text) {
      foreach ($rt in $b.$t.rich_text) { $rt.plain_text }
    }
  }
  return (($texts -join " ").Trim())
}

function Query-NotionByCategory([hashtable]$Headers, [string]$DbId, [string]$Category) {
  # Category is a SELECT in your DB
  $payload = @{
    page_size = 100
    filter = @{
      property = "Category"
      select   = @{ equals = $Category }
    }
  } | ConvertTo-Json -Depth 10

  $res = Invoke-RestMethod -Method Post -ContentType "application/json" `
    -Uri "https://api.notion.com/v1/databases/$DbId/query" `
    -Headers $Headers `
    -Body $payload

  return @() + $res.results
}