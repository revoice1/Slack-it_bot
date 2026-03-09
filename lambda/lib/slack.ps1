function Send-Slack([string]$Uri, [hashtable]$Body, [string]$Token) {
  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Headers     = @{ Authorization = "Bearer $Token" }
    Uri         = $Uri
    Body        = ($Body | ConvertTo-Json -Compress)
  }
  return Invoke-RestMethod @params
}

function Update-Slack([string]$Channel, [string]$Ts, [string]$Text, [string]$Token) {
  return Send-Slack "https://slack.com/api/chat.update" @{
    channel = $Channel
    ts      = $Ts
    text    = $Text
  } $Token
}