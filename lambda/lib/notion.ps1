function Get-NotionHeaders {
  param(
    [string]$Secret = $NOTION_SECRET
  )
  return @{
    Authorization    = "Bearer $Secret"
    "Notion-Version" = "2022-06-28"
  }
}

function Get-LatestNotionEditTime {
  param(
    [hashtable]$Headers,
    [string]$DbId
  )
  if (!$Headers) {
    $Headers = Get-NotionHeaders
  }

  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Uri         = "https://api.notion.com/v1/databases/$DbId/query"
    Headers     = $Headers
    Body        = @{
      page_size = 1
      sorts     = @(@{ timestamp = "last_edited_time"; direction = "descending" })
    } | ConvertTo-Json -Depth 6
  }
  $res = Invoke-RestMethod @params
  if ($res.results.Count -gt 0) { return $res.results[0].last_edited_time }
  return $null
}

function Get-NotionChildrenAll {
  param(
    [string]$BlockId,
    [hashtable]$Headers
  )

  if (!$Headers) {
    $Headers = Get-NotionHeaders
  }

  $all = @()
  $cursor = $null
  do {
    $uri = "https://api.notion.com/v1/blocks/$BlockId/children?page_size=100"
    if ($cursor) { $uri += "&start_cursor=$cursor" }
    $params = @{
      Method  = "Get"
      Headers = $Headers
      Uri     = $uri
    }
    $res = Invoke-RestMethod @params
    if ($res.results) { $all += $res.results }
    $cursor = $res.next_cursor
  } while ($res.has_more -and $cursor)
  return $all
}

function Get-NotionPlainText {
  param(
    [array]$Blocks
  
  )
  $texts = foreach ($b in ($Blocks | Where-Object { $_ })) {
    $t = $b.type
    if ($t -and $b.$t -and $b.$t.rich_text) {
      foreach ($rt in $b.$t.rich_text) { $rt.plain_text }
    }
  }
  return (($texts -join " ").Trim())
}
