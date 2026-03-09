# slack-it_bot.ps1 - IT Triage Bot (project-based, bundled cache)
#Requires -Modules @{ModuleName='AWS.Tools.Common';ModuleVersion='5.0.169'}

# dot-source libs
. "./lib/slack.ps1"
. "./lib/gemini.ps1"
. "./lib/notion.ps1"
. "./lib/cache.ps1"
. "./lib/prompts.ps1"

# -------- ENV --------
$SLACK_BOT_TOKEN = $env:SLACK_BOT_TOKEN
$SIGNING_SECRET = $env:SLACK_SIGNING_SECRET
$GOOGLE_AI_STUDIO_KEY = $env:GOOGLE_AI_STUDIO_KEY
$NOTION_SECRET = $env:NOTION_SECRET
$NOTION_DB_ID = $env:NOTION_DB_ID
$ESCALATION_CHANNEL = $env:ESCALATION_CHANNEL_ID
$HELP_CHANNEL_ID = $env:HELP_CHANNEL_ID

# -------- MODELS --------
$MODEL_FAST = "gemini-3.1-flash-lite-preview"   # triage + vibe + SOP chooser
$MODEL_SMART = "gemini-3.1-flash-lite-preview"         # answer synthesis
$MODEL_FAST_FB = "gemini-3.1-flash-lite-preview"
$MODEL_SMART_FB = "gemini-3.1-flash-lite-preview" 

# -------- PARSE + VERIFY --------
$raw = if ($LambdaInput.isBase64Encoded) {
  [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($LambdaInput.body))
}
else {
  $LambdaInput.body
}
$body = $raw | ConvertFrom-Json

if ($LambdaInput.headers."X-Slack-Retry-Num") { Write-Host "Slack retry ignored"; return @{ statusCode = 200; body = "OK" } }

# Validate incoming slack message signature
$sigParams = @{
  SigningSecret = $SIGNING_SECRET
  Timestamp     = $LambdaInput.headers."X-Slack-Request-Timestamp"
  RawBody       = $raw
  Signature     = $LambdaInput.headers."X-Slack-Signature"
}
$sigOk = Test-SlackSignature @sigParams

# If the signature doesn't match expected, return unauthorized
if (-not $sigOk) { return @{ statusCode = 401; body = "Unauthorized" } }

# If it's a slack URL verification return with the challenge
if ($body.type -eq "url_verification") { return @{ statusCode = 200; body = $body.challenge } }
# If there's no event in the body just return OK
if (-not $body.event -or $body.event.bot_id) { return @{ statusCode = 200; body = "OK" } }
# If it's something else than expected, we just return OK
if ($body.event.type -notin @("message", "app_mention")) { return @{ statusCode = 200; body = "OK" } }

# Parsed data vars
[bool]$isMention = $body.event.type -eq "app_mention"
[bool]$isReply = $body.event.thread_ts -and $body.event.thread_ts -ne $body.event.ts
$text = ($body.event.text -replace '<@[^>]+>', '').Trim() # Stripped incoming message
$channel = $body.event.channel
$user = $body.event.user
$ts = $body.event.ts
$threadTs = $isReply ? $body.event.thread_ts : $ts # Get the appropriate timestamp thread or channel message

# If there is no message text, return OK
if (-not $text) { return @{ statusCode = 200; body = "OK" } }
# If it's a channel message but not the main support channel, return OK
if (-not $isMention -and -not ($HELP_CHANNEL_ID -and $channel -eq $HELP_CHANNEL_ID) -and -not $isReply) { return @{ statusCode = 200; body = "OK" } }

Write-Host "Processing: user=$user channel=$channel reply=$isReply text=$text"

# -------- LOAD BUNDLED CACHE --------
$cachePath = "./cache/notion_cache.json"
$CACHE = Read-BundledCache $cachePath
if (-not $CACHE) { Write-Host "WARN: No bundled cache found at $cachePath" }


$ackTs = $null
# If this is a thread reply, let's vibe check
if ($isReply) {
  $vibeCheckParams = @{
    Model    = $MODEL_FAST
    Fallback = $MODEL_FAST_FB
    Prompt   = Expand-Prompt $PROMPT_VIBE
  }
  $vibeCheck = (Invoke-Gemini @vibeCheckParams).ToLower()

  Write-Host "Vibe check -> $vibeCheck"

  # Respond according to vibes
  if ($vibeCheck -eq "frustrated") {
    # Let IT know about frustrated user
    if ($ESCALATION_CHANNEL) {
      $permalink = (Send-Slack -Uri "https://slack.com/api/chat.getPermalink?channel=$channel&message_ts=$threadTs").permalink
        
      $vibeEscalationParams = @{
        Channel = $ESCALATION_CHANNEL
        Text    = ":rotating_light: *Follow-up Escalation*`nUser: <@$user> replied that the bot's answer didn't help.`nThread: $permalink`nMessage: $text"
      }
      Send-Slack @vibeEscalationParams | Out-Null

    }
    $vibeResponseBody = "Sorry to hear that <@$user> — I've looped in the IT team and someone will follow up with you shortly. :bell:"

  }
  elseif ($vibeCheck -eq "thanks") {
    $vibeResponseBody = "Happy to help!"

  }
  else {
    # No response for neutral, we'll wait

  }

  if ($vibeResponseBody) {
    $vibeResponseParams = @{
      Channel  = $channel
      ThreadTs = $threadTs
      Text     = $vibeResponseBody
    }      
    Send-Slack @vibeResponseParams | Out-Null

  }
  # Always let slack know it's OK
  return @{ statusCode = 200; body = "OK" }

}

# If it's a new message, let's reply quick to let them know we're on it
$ackParams = @{
  Channel  = $channel
  ThreadTs = $threadTs
  Text     = "On it — I'm checking our SOPs now. :mag:"
}
$ackTs = (Send-Slack @ackParams ).ts

# Let's triage the new message, see what category we are in
$triageCheckParams = @{
  Model    = $MODEL_FAST
  Fallback = $MODEL_FAST_FB
  Prompt   = Expand-Prompt $PROMPT_TRIAGE
}
$triageRaw = Invoke-Gemini @triageCheckParams
<#
  Triage response should look like:
  {"Category": "<category>","Priority": "<priority>"}
  #>
$triageParsed = $triageRaw | ConvertFrom-Json

$category = $triageParsed.category ? $triageParsed.category : "Starfleet Operations"
$priority = $triageParsed.priority ? $triageParsed.priority : "Medium"
$priorityEmoji = switch ($priority) {
  "High" { ":red_circle:" }
  "Medium" { ":large_yellow_circle:" }
  "Low" { ":large_green_circle:" }
  default { ":white_circle:" }
}
Write-Host "Triage -> $category | $priority"

# If the notion cache in the lambda package it out of date, notify IT to publish a new one
$latestEdit = Get-LatestNotionEditTime -DbId $NOTION_DB_ID
Maybe-NotifyStaleCache -LatestEdit $latestEdit -Cache $CACHE -EscalationChannel $ESCALATION_CHANNEL

# Let's see which SOP is a best match
$sopFound = $false
$sopContent = $null
$sopLink = $null

$candidates = @()
if ($CACHE.pages) {
  $candidates = @($CACHE.pages | Where-Object { $_.category -eq $category })
}

if ($candidates.Count -gt 0) {
  $candidateBlock = $candidates | Format-List | Out-String # Stringify the category cache

  $choiceParams = @{
    Model    = $MODEL_FAST
    Fallback = $MODEL_FAST_FB
    Prompt   = Expand-Prompt $PROMPT_CHOOSER
  }
  $choiceRaw = Invoke-Gemini @choiceParams

  $choice = $null
  <#
    Choice response should look like
    {
      "match": "NONE" or the exact id value copied verbatim from one of the candidates below,
      "confidence": 0-100,
      "reason": "<one short sentence>",
      "answer_basis": "<if match != NONE: 3-6 bullet points using • summarizing the fix. If NONE: empty string>"
    }
    #>
  $choice = $choiceRaw | ConvertFrom-Json

  Write-Host "Chooser -> match=$($choice.match) conf=$($choice.confidence) reason=$($choice.reason)"

  $validIds = $candidates.id
  # If a choice has been made, there is a matching ID, the confidence is greater than 55, and the ID is valid...
  if (
    $choice -and 
    $choice.match -and 
    $choice.match -ne "NONE" -and
    [int]$choice.confidence -ge 55 -and 
    $validIds -contains $choice.match
  ) {
    # We run with the picked ID or log that bad things happened.
    $picked = $candidates | Where-Object { $_.id -eq $choice.match } | Select-Object -First 1
    if ($picked) {
      $sopFound = $true
      $sopLink = $picked.url
      $sopContent = ($choice.answer_basis -and $choice.answer_basis.Trim()) ? $choice.answer_basis.Trim() : $picked.excerpt
    }
  }
  elseif ($choice -and $choice.match -ne "NONE" -and $validIds -notcontains $choice.match) {
    Write-Host "WARN: Chooser hallucinated ID '$($choice.match)' — not in candidates, treating as no match"
  }
}


Write-Host "SOP -> $($sopFound ? $sopLink : 'none found')"

# Let's get the actual response message now
$answerParams = @{
  Model    = $MODEL_SMART
  Fallback = $MODEL_SMART_FB
  Prompt   = $sopFound ? (Expand-Prompt $PROMPT_ANSWER_SOP) : (Expand-Prompt $PROMPT_ANSWER_NOSOP)
}
$answer = Invoke-Gemini @answerParams

$header = "$priorityEmoji *$category* | Priority: *$priority*"
$replyText = $sopFound ? "$header`n`n$answer`n`n*Source:* $sopLink" : "$header`n`n$answer"

$answerResponseParams = @{
  Channel  = $channel
  Ts = $ackTs
  Text     = $replyText
}    
Update-Slack @answerResponseParams | Out-Null

# If no SOP let's let the escalation channel now
if ($ESCALATION_CHANNEL -and -not $sopFound) {
  $permalink = (Send-Slack -Uri "https://slack.com/api/chat.getPermalink?channel=$channel&message_ts=$ts").permalink

  $noSOPEscalationParams = @{
    Channel = $ESCALATION_CHANNEL
    Text    = ":notebook: *SOP Gap Detected*`nNo documentation found for this request.`nCategory: $category`nSuggested doc to write: _'$category — $text'_`nUser: <@$user> | Thread: $permalink"
  }
  Send-Slack @noSOPEscalationParams | Out-Null
    
}

return @{ statusCode = 200; body = "OK" }

# If we hit an error along the way, let the user and IT know it's broken
trap {
  Write-Host "ERROR: $($_.Exception.Message)"
  $errText = "Sorry <@$user>, I hit an error processing your request. Please contact IT directly."
  try {
    $errorUpdateParams = @{
      Channel  = $channel
      Ts = $ackTs
      Text     = $errText
    }
    if ($ackTs) { 
      Update-Slack @errorUpdateParams | Out-Null 
    }
    else {
      Send-Slack @errorUpdateParams | Out-Null
    }
    if ($ESCALATION_CHANNEL) {
      $permalink = (Send-Slack -Uri "https://slack.com/api/chat.getPermalink?channel=$channel&message_ts=$ts").permalink
      $errorEscalationParams = @{
        Channel = $ESCALATION_CHANNEL
        Text    = ":rotating_light: *The bot is broken!* - $($_.Exception.Message) `nUser: <@$user> | Thread: $permalink"
      }
      Send-Slack @errorEscalationParams | Out-Null
    }
  }
  catch { Write-Host "ERROR posting error message: $($_.Exception.Message)" }
  return @{ statusCode = 200; body = "OK" }
}