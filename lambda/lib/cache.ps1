function Read-BundledCache([string]$CachePath) {
  if (-not (Test-Path $CachePath)) { return $null }
  try { return (Get-Content $CachePath -Raw | ConvertFrom-Json) } catch { return $null }
}

function Maybe-NotifyStaleCache(
  [string]$LatestEdit,
  $Cache,
  [string]$EscalationChannel,
  [string]$SlackToken
) {
  if (-not $EscalationChannel) { return }
  if (-not $LatestEdit -or -not $Cache -or -not $Cache.latest_last_edited_time) { return }

  if ([DateTime]$LatestEdit -le [DateTime]$Cache.latest_last_edited_time) { return }

  # best-effort spam guard: /tmp persists only while warm
  $flagPath = "./cache/notion_cache_stale_flag.json"
  $nowUtc = (Get-Date).ToUniversalTime()

  if (Test-Path $flagPath) {
    try {
      $flag = Get-Content $flagPath -Raw | ConvertFrom-Json
      if ($flag.last_notified_at) {
        $last = [DateTime]$flag.last_notified_at
        if (($nowUtc - $last).TotalMinutes -lt 30) { return }
      }
    } catch { }
  }

  $msg = ":warning: *Notion SOP cache is out of date*`n" +
         "Cache generated: $($Cache.generated_at)`n" +
         "Cached latest edit: $($Cache.latest_last_edited_time)`n" +
         "Notion latest edit: $LatestEdit`n" +
         "Bot is serving cached SOPs until redeployed with a refreshed cache."

  Send-Slack "https://slack.com/api/chat.postMessage" @{ channel = $EscalationChannel; text = $msg } $SlackToken | Out-Null

  @{ last_notified_at = $nowUtc.ToString("o") } |
    ConvertTo-Json | Set-Content -Encoding UTF8 $flagPath
}