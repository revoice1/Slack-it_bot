function Read-BundledCache {
  param([string]$CachePath)
  if (-not (Test-Path $CachePath)) { return $null }
  try { return (Get-Content $CachePath -Raw | ConvertFrom-Json) } catch { return $null }
}

function Maybe-NotifyStaleCache {
  param(
    [string]$LatestEdit,
    $Cache,
    [string]$EscalationChannel
  )
  if (-not $EscalationChannel) { return }
  if (-not $LatestEdit -or -not $Cache -or -not $Cache.latest_last_edited_time) { return }
  if ([DateTime]$LatestEdit -le [DateTime]$Cache.latest_last_edited_time) { return }

  # spam guard: /tmp flag persists only while container is warm
  $flagPath = "./cache/notion_cache_stale_flag.json"
  $nowUtc = (Get-Date).ToUniversalTime()

  if (Test-Path $flagPath) {
    try {
      $flag = Get-Content $flagPath -Raw | ConvertFrom-Json
      if ($flag.last_notified_at -and ($nowUtc - [DateTime]$flag.last_notified_at).TotalMinutes -lt 30) { return }
    }
    catch { }
  }

  Send-Slack -Channel $EscalationChannel -Text (
    ":warning: *Notion SOP cache is out of date*`n" +
    "Cache generated: $($Cache.generated_at)`n" +
    "Cached latest edit: $($Cache.latest_last_edited_time)`n" +
    "Notion latest edit: $LatestEdit`n" +
    "Bot is serving cached SOPs until redeployed with a refreshed cache."
  ) | Out-Null

  @{ last_notified_at = $nowUtc.ToString("o") } |
    ConvertTo-Json | Set-Content -Encoding UTF8 $flagPath
}