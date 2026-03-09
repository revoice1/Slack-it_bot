# slack-it_bot.ps1 - IT Triage Bot (project-based, bundled cache)
#Requires -Modules @{ModuleName='AWS.Tools.Common';ModuleVersion='5.0.169'}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Host "t=0 start"

# dot-source libs
. "./lib/slack.ps1"
. "./lib/gemini.ps1"
. "./lib/notion.ps1"
. "./lib/cache.ps1"
. "./lib/prompts.ps1"

# -------- ENV --------
$SLACK_BOT_TOKEN    = $env:SLACK_BOT_TOKEN
$SIGNING_SECRET     = $env:SLACK_SIGNING_SECRET
$GOOGLE_KEY         = $env:GOOGLE_AI_STUDIO_KEY
$NOTION_SECRET      = $env:NOTION_SECRET
$NOTION_DB_ID       = $env:NOTION_DB_ID
$ESCALATION_CHANNEL = $env:ESCALATION_CHANNEL_ID
$HELP_CHANNEL_ID    = $env:HELP_CHANNEL_ID

# -------- MODELS --------
$GEMINI_BASE    = "https://generativelanguage.googleapis.com/v1beta/models"
$MODEL_FAST     = "gemini-3.1-flash-lite-preview"   # triage + vibe + SOP chooser
$MODEL_SMART    = "gemini-3-flash-preview"           # answer synthesis
$MODEL_FAST_FB  = "gemini-flash-lite-latest"
$MODEL_SMART_FB = "gemini-flash-latest"

# -------- LOAD BUNDLED CACHE --------
$cachePath = "./cache/notion_cache.json"
$CACHE     = Read-BundledCache $cachePath
if (-not $CACHE) { Write-Host "WARN: No bundled cache found at $cachePath" }

# -------- PARSE + VERIFY --------
$raw  = if ($LambdaInput.isBase64Encoded) {
    [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($LambdaInput.body))
} else {
    $LambdaInput.body
}
$body = $raw | ConvertFrom-Json

if ($LambdaInput.headers."X-Slack-Retry-Num") { Write-Host "Slack retry ignored"; return @{ statusCode = 200; body = "OK" } }

$timestamp = $LambdaInput.headers."X-Slack-Request-Timestamp"
$computed  = "v0=" + ([System.Security.Cryptography.HMACSHA256]::new(
    [System.Text.Encoding]::UTF8.GetBytes($SIGNING_SECRET)
).ComputeHash(
    [System.Text.Encoding]::UTF8.GetBytes("v0:$($timestamp):$raw")
) | ForEach-Object { $_.ToString("x2") } | Join-String -Separator "")

if ($computed -ne $LambdaInput.headers."X-Slack-Signature") { return @{ statusCode = 401; body = "Unauthorized" } }

if ($body.type -eq "url_verification") { return @{ statusCode = 200; body = $body.challenge } }
if (-not $body.event -or $body.event.bot_id) { return @{ statusCode = 200; body = "OK" } }
if ($body.event.type -notin @("message", "app_mention")) { return @{ statusCode = 200; body = "OK" } }

$isMention = $body.event.type -eq "app_mention"
$isReply   = $body.event.thread_ts -and $body.event.thread_ts -ne $body.event.ts
$text      = ($body.event.text -replace '<@[^>]+>', '').Trim()
$channel   = $body.event.channel
$user      = $body.event.user
$ts        = $body.event.ts
$threadTs  = $isReply ? $body.event.thread_ts : $ts

if (-not $text) { return @{ statusCode = 200; body = "OK" } }
if (-not $isMention -and -not ($HELP_CHANNEL_ID -and $channel -eq $HELP_CHANNEL_ID) -and -not $isReply) { return @{ statusCode = 200; body = "OK" } }

Write-Host "Processing: user=$user channel=$channel reply=$isReply text=$text"

$ackTs = $null

try {

    # -------- STEP 6: Thread reply — frustration check --------
    if ($isReply) {
        $vibeCheck = (Invoke-Gemini $GEMINI_BASE $GOOGLE_KEY $MODEL_FAST $MODEL_FAST_FB (Expand-Prompt $PROMPT_VIBE)).ToLower()
        Write-Host "Vibe check -> $vibeCheck"

        if ($vibeCheck -eq "frustrated") {
            if ($ESCALATION_CHANNEL) {
                $permalink = (Send-Slack "https://slack.com/api/chat.getPermalink?channel=$channel&message_ts=$threadTs" @{} $SLACK_BOT_TOKEN).permalink
                Send-Slack "https://slack.com/api/chat.postMessage" @{
                    channel = $ESCALATION_CHANNEL
                    text    = ":rotating_light: *Follow-up Escalation*`nUser: <@$user> replied that the bot's answer didn't help.`nThread: $permalink`nMessage: $text"
                } $SLACK_BOT_TOKEN | Out-Null
            }
            Send-Slack "https://slack.com/api/chat.postMessage" @{
                channel   = $channel
                thread_ts = $threadTs
                text      = "Sorry to hear that <@$user> — I've looped in the IT team and someone will follow up with you shortly. :bell:"
            } $SLACK_BOT_TOKEN | Out-Null
            return @{ statusCode = 200; body = "OK" }
        } elseif ($vibeCheck -eq "thanks") {
            Send-Slack "https://slack.com/api/chat.postMessage" @{
                channel   = $channel
                thread_ts = $threadTs
                text      = "Happy to help!"
            } $SLACK_BOT_TOKEN | Out-Null
            return @{ statusCode = 200; body = "OK" }
        } else {
            return @{ statusCode = 200; body = "OK" }
        }
    }

    # -------- ACK (non-replies) --------
    Write-Host ("t={0}ms before ack" -f $sw.ElapsedMilliseconds)
    $ackTs = (Send-Slack "https://slack.com/api/chat.postMessage" @{
        channel   = $channel
        thread_ts = $threadTs
        text      = "On it — I'm checking our SOPs now. :mag:"
    } $SLACK_BOT_TOKEN).ts
    Write-Host ("t={0}ms after ack" -f $sw.ElapsedMilliseconds)

    # -------- STEP 3a: Triage --------
    $triageRaw = Invoke-Gemini $GEMINI_BASE $GOOGLE_KEY $MODEL_FAST $MODEL_FAST_FB (Expand-Prompt $PROMPT_TRIAGE)

    $category      = ($triageRaw -match "Category:\s*(.+)") ? $matches[1].Trim() : "Starfleet Operations"
    $priority      = ($triageRaw -match "Priority:\s*(High|Medium|Low)") ? $matches[1].Trim() : "Medium"
    $priorityEmoji = switch ($priority) {
        "High"   { ":red_circle:" }
        "Medium" { ":large_yellow_circle:" }
        "Low"    { ":large_green_circle:" }
        default  { ":white_circle:" }
    }
    Write-Host "Triage -> $category | $priority"

    # -------- CACHE STALENESS CHECK (cheap) --------
    $nHeaders = Get-NotionHeaders $NOTION_SECRET
    $latestEdit = Get-LatestNotionEditTime -Headers $nHeaders -DbId $NOTION_DB_ID
    Maybe-NotifyStaleCache -LatestEdit $latestEdit -Cache $CACHE -EscalationChannel $ESCALATION_CHANNEL -SlackToken $SLACK_BOT_TOKEN

    # -------- STEP 3b: Select best SOP from CACHE --------
    $sopFound   = $false
    $sopContent = $null
    $sopLink    = $null

    $candidates = @()
    if ($CACHE -and $CACHE.pages) {
        $candidates = @($CACHE.pages | Where-Object { $_.category -eq $category })
    }

    if ($candidates.Count -gt 0) {
        $top = $candidates | Sort-Object last_edited_time -Descending | Select-Object -First 8

        $candidateBlock = ($top | ForEach-Object {
            "ID: $($_.id)`nTitle: $($_.title)`nURL: $($_.url)`nExcerpt: $($_.excerpt)`n---"
        }) -join "`n"
        $choiceRaw = Invoke-Gemini $GEMINI_BASE $GOOGLE_KEY $MODEL_FAST $MODEL_FAST_FB (Expand-Prompt $PROMPT_CHOOSER)

        $choice = $null
        try { $choice = $choiceRaw | ConvertFrom-Json } catch {}

        if ($choice) { Write-Host "Chooser -> match=$($choice.match) conf=$($choice.confidence) reason=$($choice.reason)" }

        if ($choice -and $choice.match -and $choice.match -ne "NONE" -and [int]$choice.confidence -ge 55) {
            $picked = $top | Where-Object { $_.id -eq $choice.match } | Select-Object -First 1
            if ($picked) {
                $sopFound   = $true
                $sopLink    = $picked.url
                $sopContent = ($choice.answer_basis -and $choice.answer_basis.Trim()) ? $choice.answer_basis.Trim() : $picked.excerpt
            }
        }
    }

    Write-Host "SOP -> $($sopFound ? $sopLink : 'none found')"

    # -------- STEP 3c: Generate final answer --------
    $answerPrompt = $sopFound ? (Expand-Prompt $PROMPT_ANSWER_SOP) : (Expand-Prompt $PROMPT_ANSWER_NOSOP)

    $answer    = Invoke-Gemini $GEMINI_BASE $GOOGLE_KEY $MODEL_SMART $MODEL_SMART_FB $answerPrompt
    $header    = "$priorityEmoji *$category* | Priority: *$priority*"
    $replyText = $sopFound ? "$header`n`n$answer`n`n*Source:* $sopLink" : "$header`n`n$answer"

    Update-Slack $channel $ackTs $replyText $SLACK_BOT_TOKEN | Out-Null

    # -------- STEP 5: Escalation when no SOP OR high priority --------
    if ($ESCALATION_CHANNEL -and ((-not $sopFound) -or $priority -eq "High")) {
        $permalink = (Send-Slack "https://slack.com/api/chat.getPermalink?channel=$channel&message_ts=$ts" @{} $SLACK_BOT_TOKEN).permalink
        $sopStatus = $sopFound ? ":white_check_mark: SOP found" : ":warning: No SOP found"

        Send-Slack "https://slack.com/api/chat.postMessage" @{
            channel = $ESCALATION_CHANNEL
            text    = ":rotating_light: *IT Escalation*`nUser: <@$user>`nCategory: $category | Priority: $priorityEmoji $priority | $sopStatus`nMessage: $text`nThread: $permalink"
        } $SLACK_BOT_TOKEN | Out-Null

        if (-not $sopFound) {
            Send-Slack "https://slack.com/api/chat.postMessage" @{
                channel = $ESCALATION_CHANNEL
                text    = ":notebook: *SOP Gap Detected*`nNo documentation found for this request.`nCategory: $category`nSuggested doc to write: _'$category — $text'_`nUser: <@$user> | Thread: $permalink"
            } $SLACK_BOT_TOKEN | Out-Null
        }
    }

    return @{ statusCode = 200; body = "OK" }

} catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    $errText = "Sorry <@$user>, I hit an error processing your request. Please contact IT directly."
    try {
        if ($ackTs) { Update-Slack $channel $ackTs $errText $SLACK_BOT_TOKEN | Out-Null }
        else {
            Send-Slack "https://slack.com/api/chat.postMessage" @{
                channel   = $channel
                thread_ts = $threadTs
                text      = $errText
            } $SLACK_BOT_TOKEN | Out-Null
        }
    } catch { Write-Host "ERROR posting error message: $($_.Exception.Message)" }
    return @{ statusCode = 200; body = "OK" }
}