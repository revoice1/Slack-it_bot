function Send-Slack {
  param(
    [string]$Channel,
    [string]$Text,
    [string]$ThreadTs,
    [string]$Token = $SLACK_BOT_TOKEN,
    [string]$Uri = "https://slack.com/api/chat.postMessage"
  )
  $body = @{ channel = $Channel; text = $Text }
  if ($ThreadTs) { $body.thread_ts = $ThreadTs }
  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Headers     = @{ Authorization = "Bearer $Token" }
    Uri         = $Uri
    Body        = ($body | ConvertTo-Json -Compress)
  }
  return Invoke-RestMethod @params
}

function Update-Slack {
  param(
    [string]$Channel,
    [string]$Ts,
    [string]$Text,
    [string]$Token = $SLACK_BOT_TOKEN
  )
  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Headers     = @{ Authorization = "Bearer $Token" }
    Uri         = "https://slack.com/api/chat.update"
    Body        = @{ 
      channel = $Channel
      ts      = $Ts
      text    = $Text 
    } | ConvertTo-Json -Compress
  }
  return Invoke-RestMethod @params
}

function Test-SlackSignature {
  param(
    [string]$SigningSecret,
    [string]$Timestamp,
    [string]$RawBody,
    [string]$Signature
  )
  $computed = "v0=" + ([System.Security.Cryptography.HMACSHA256]::new(
      [System.Text.Encoding]::UTF8.GetBytes($SigningSecret)
    ).ComputeHash(
      [System.Text.Encoding]::UTF8.GetBytes("v0:$($Timestamp):$RawBody")
    ) | ForEach-Object { $_.ToString("x2") } | Join-String -Separator "")

  return $computed -eq $Signature
}