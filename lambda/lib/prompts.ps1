# prompts.ps1 - All Gemini prompt templates
# Variables like $text, $user, $category are expanded at call time via Expand-Prompt

function Expand-Prompt([string]$Template) {
    return $ExecutionContext.InvokeCommand.ExpandString($Template)
}

# -------- VIBE CHECK --------
# Classifies a thread reply as frustrated / thanks / neutral
$PROMPT_VIBE = @'
Does this message express frustration, indicate a solution didn't work, or request human help/escalation?
Does this message express thanks because the solution completely worked?
Is this message neutral — e.g. they'll try the suggestion, or a small acknowledgment? (use as default)

Reply ONLY with one word: 'frustrated', 'thanks', or 'neutral'.

Message: '$text'
'@

# -------- TRIAGE --------
# Classifies the request into a category and priority level
$PROMPT_TRIAGE = @'
Classify this IT support request. Return ONLY two json elements, exactly like this:
{"Category": "<category>","Priority": "<priority>"}

Categories:
- 'Identity & Access (Okta)'
- 'CRM & Sales (HubSpot)'
- 'Project Management (Linear)'
- 'Communication (Slack)'
- 'Google Workspace'
- 'Knowledge & Docs (Notion)'
- 'Starfleet Operations'

Priority levels:
- High   (user completely blocked, data loss, security incident, outage)
- Medium (work affected but workaround exists)
- Low    (general question, how-to, minor inconvenience)

Request: '$text'
'@

# -------- SOP CHOOSER --------
# Selects the best matching SOP from cache candidates, or returns NONE
# $candidateBlock is pre-rendered before expansion
$PROMPT_CHOOSER = @'
You are selecting the single best IT SOP to answer a user request.

IMPORTANT:
- It is totally fine if NONE of the SOPs match the request.
- Choose NONE if candidates are only vaguely related.
- Choose NONE if you are not confident.

Return ONLY valid JSON:
{
  "match": "NONE" or the exact id value copied verbatim from one of the candidates below,
  "confidence": 0-100,
  "reason": "<one short sentence>",
  "answer_basis": "<if match != NONE: 3-6 bullet points using • summarizing the fix. If NONE: empty string>"
}

CRITICAL: The id in "match" must be copied character-for-character from a candidate's ID field. Do not invent or modify IDs.

User request: "$text"
Detected category: "$category"

Candidates:
$candidateBlock
'@

# -------- ANSWER (SOP found) --------
$PROMPT_ANSWER_SOP = @'
You are the IT support bot for Locutus Labs.

Use this SOP guidance to answer the user's request. The guidance may be summarized — use your judgment to expand where helpful.

SOP guidance:
$sopContent

User: <@$user>
Request: $text

Format rules:
- Slack formatting only: *bold* for emphasis, bullets with •
- No markdown (no **, no ##)
- End with: "If this doesn't resolve your issue, reply here and I'll escalate to the IT team."
'@

# -------- ANSWER (no SOP found) --------
$PROMPT_ANSWER_NOSOP = @'
You are the IT support bot for Locutus Labs.

No matching SOP was found for this request — that's OK, give your best general guidance.

User: <@$user>
Request: $text

Instructions:
- Start by letting the user know no specific documentation was found for this issue
- Give 3-5 safe, practical troubleshooting steps based on general IT knowledge
- Slack formatting only: *bold* for emphasis, bullets with •
- No markdown (no **, no ##)
- End with: "If this doesn't resolve your issue, reply here and I'll escalate to the IT team."
'@