function Invoke-Gemini {
  param(
    [string]$GeminiBase = "https://generativelanguage.googleapis.com/v1beta/models",
    [string]$ApiKey = $GOOGLE_AI_STUDIO_KEY,
    [string]$Model,
    [string]$Fallback,
    [string]$Prompt
  )
  $body = @{ contents = @(@{ parts = @(@{ text = $Prompt }) }) } | ConvertTo-Json -Depth 10
  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Body        = $body
  }
  try {
    $res = Invoke-RestMethod @params -Uri "$GeminiBase/$($Model):generateContent?key=$ApiKey"
    return $res.candidates[0].content.parts[0].text.Trim()
  }
  catch {
    try {
      $err = $_.Exception.Message
      Write-Host "WARN: $Model failed ($err) — falling back to $Fallback"
      $res = Invoke-RestMethod @params -Uri "$GeminiBase/$($Fallback):generateContent?key=$ApiKey"
      return $res.candidates[0].content.parts[0].text.Trim()
    }
    catch {
      throw $_
    }
  }
}