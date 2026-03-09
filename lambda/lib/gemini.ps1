function Invoke-Gemini([string]$GeminiBase, [string]$ApiKey, [string]$Model, [string]$Fallback, [string]$Prompt) {
  $geminiBody = @{ contents = @(@{ parts = @(@{ text = $Prompt }) }) } | ConvertTo-Json -Depth 10
  $params = @{
    Method      = "Post"
    ContentType = "application/json"
    Body        = $geminiBody
  }
  try {
    $res = Invoke-RestMethod @params -Uri "$GeminiBase/$($Model):generateContent?key=$ApiKey"
    return $res.candidates[0].content.parts[0].text.Trim()
  }
  catch {
    $err = $_.Exception.Message
    if ($err -match "429|503") {
      Write-Host "WARN: $Model failed ($err) — falling back to $Fallback"
      $res = Invoke-RestMethod @params -Uri "$GeminiBase/$($Fallback):generateContent?key=$ApiKey"
      return $res.candidates[0].content.parts[0].text.Trim()
    }
    throw
  }
}